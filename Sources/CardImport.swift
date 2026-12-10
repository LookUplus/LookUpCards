import Foundation
import Security

enum CardImport {
    struct Card: Sendable {
        let itemID: String
        let title: String
        let bank: String
        let name: String
        let kind: CardKind
        let network: String?
        let expiry: String?
        let annualFee: String?
        let creditLimit: String?
        let number: String?

        var lastFour: String? { number.map { String($0.suffix(4)) } }
    }

    struct Result: Sendable {
        let cards: [Card]
        let failedCount: Int
    }

    enum ImportError: LocalizedError, Identifiable {
        case cliMissing
        case desktopConnection
        case appDataPermission
        case accountUnavailable
        case authorization
        case cancelled
        case timedOut
        case command
        case invalidResponse

        var id: Self { self }

        var offerPrivacySettings: Bool {
            self == .appDataPermission
                || (self == .desktopConnection && ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27)
        }

        var errorDescription: String? {
            switch self {
            case .cliMissing: "找不到 1Password CLI。请先安装官方 CLI（op）。"
            case .desktopConnection: "1Password CLI 未能连接到桌面端。请先打开并解锁 1Password，再重试。"
            case .appDataPermission: "1Password CLI 无法读取桌面端共享的数据。请检查 macOS 的文件与文件夹权限。"
            case .accountUnavailable: "1Password CLI 未找到当前可用的账户。请在桌面端确认已登录并解锁。"
            case .authorization: "这次读取未获授权。重试时请在 1Password 弹窗中批准。"
            case .cancelled: "已取消 1Password 授权。可以随时重试。"
            case .timedOut: "等待 1Password 响应超时。请查看是否有待处理的授权弹窗，再重试。"
            case .command: "1Password 未能读取卡片条目。请检查桌面端账号与保险库权限，然后重试。"
            case .invalidResponse: "1Password 返回的卡片数据无法读取。请检查 CLI 版本后重试。"
            }
        }
    }

    static func load() async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            try load(using: cliURL())
        }.value
    }

    static func checkConnection() async throws -> Int {
        try await Task.detached(priority: .userInitiated) {
            try eligibleEntries(using: cliURL()).count
        }.value
    }

    private static func cliURL() throws -> URL {
        let paths = ["/opt/homebrew/bin/op", "/usr/local/bin/op", "/usr/local/1password/op", "/opt/local/bin/op"]
        guard let path = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw ImportError.cliMissing
        }
        return URL(fileURLWithPath: path)
    }

    static func load(using executable: URL) throws -> Result {
        let eligible = try eligibleEntries(using: executable)
        guard !eligible.isEmpty else { return Result(cards: [], failedCount: 0) }

        let identifiers = try JSONEncoder().encode(eligible.map { ItemReference(id: $0.id, vault: $0.vault) })
        let details = try run(executable, ["item", "get", "-", "--format=json", "--reveal", "--no-color"], input: identifiers)
        let returned = decodeDetails(details.output)
        if returned.isEmpty {
            throw details.ok ? ImportError.invalidResponse : details.failure
        }
        let requestedIDs = Set(eligible.map(\.id))
        var importedIDs: Set<String> = []
        let cards = returned.compactMap { entry -> Card? in
            guard requestedIDs.contains(entry.id), importedIDs.insert(entry.id).inserted else { return nil }
            return entry.card
        }
        return Result(cards: cards, failedCount: requestedIDs.subtracting(importedIDs).count)
    }

    private static func eligibleEntries(using executable: URL) throws -> [Entry] {
        let list = try run(executable, ["item", "list", "--categories", "Credit Card", "--format=json", "--no-color"])
        guard list.ok else { throw list.failure }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: list.output) else {
            throw ImportError.invalidResponse
        }
        return entries.filter { entry in
            !entry.id.isEmpty && entry.archived != true && entry.state?.uppercased() != "ARCHIVED"
        }
    }

    private struct Vault: Codable {
        let id: String
    }

    private struct ItemReference: Encodable {
        let id: String
        let vault: Vault?
    }

    private struct Entry: Decodable {
        let id: String
        let title: String
        let vault: Vault?
        let archived: Bool?
        let state: String?
    }

    private struct Detail: Decodable {
        let id: String
        let title: String
        let fields: [Field]

        enum CodingKeys: String, CodingKey { case id, title, fields }

        init(from decoder: Decoder) throws {
            let item = try decoder.container(keyedBy: CodingKeys.self)
            id = try item.decode(String.self, forKey: .id)
            title = try item.decode(String.self, forKey: .title)
            fields = try item.decodeIfPresent([Field].self, forKey: .fields) ?? []
        }

        var card: Card {
            let title = safeMetadata(title)
            let titleParts = title.split(separator: "·", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let issuer = field(.issuer).map(safeMetadata)
            let kind: CardKind = CardImport.isDebit(title) || fields.contains(where: \.indicatesDebit) ? .debit : .credit
            return Card(
                itemID: id,
                title: title,
                bank: titleParts.count == 2 ? titleParts[0] : (issuer ?? "其他银行"),
                name: titleParts.count == 2 ? titleParts[1] : title,
                kind: kind,
                network: network,
                expiry: field(.expiry).map(normalizeExpiry),
                annualFee: field(.annualFee).map(safeMetadata) ?? feeFromNotes(field(.notes)),
                creditLimit: kind == .credit ? field(.creditLimit).map(safeMetadata) : nil,
                number: field(.number).flatMap(CardKeychain.normalizedNumber)
            )
        }

        private var network: String? {
            fields.lazy.filter { $0.kind == .network }.compactMap(\.value).compactMap { value in
                if CardImport.isDebit(value) { return CardNetwork.match(value)?.name }
                return value.isEmpty ? nil : safeMetadata(value)
            }.first
        }

        private func field(_ kind: Field.Kind) -> String? {
            fields.lazy.filter { $0.kind == kind }.compactMap(\.value).first { !$0.isEmpty }
        }
    }

    private struct Field: Decodable {
        enum Kind { case issuer, network, expiry, annualFee, creditLimit, number, notes, accountType, other }

        let kind: Kind
        let value: String?

        enum CodingKeys: String, CodingKey { case id, label, value }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let id = try fields.decodeIfPresent(String.self, forKey: .id)?.lowercased() ?? ""
            let label = try fields.decodeIfPresent(String.self, forKey: .label)?.lowercased() ?? ""
            switch (id, label.trimmingCharacters(in: .whitespacesAndNewlines)) {
            case ("bank", _), (_, "银行"), (_, "发卡行"), (_, "issuing bank"), (_, "issuer"):
                kind = .issuer
            case ("type", _), (_, "card type"), (_, "card network"), (_, "卡组织"), (_, "发卡组织"), (_, "卡种"), (_, "卡片类型"):
                kind = .network
            case ("expiry", _), ("expiration", _), (_, "有效期"), (_, "到期日"), (_, "expiration date"), (_, "expiry date"):
                kind = .expiry
            case (_, "年费"), (_, "年費"), (_, "annual fee"), (_, "annualfee"), (_, "主卡年费"), (_, "年费规则"), (_, "年费政策"):
                kind = .annualFee
            case ("creditlimit", _), (_, "信用额度"), (_, "信用額度"), (_, "信用限额"), (_, "信用限額"),
                 (_, "授信额度"), (_, "授信額度"), (_, "固定额度"), (_, "固定額度"), (_, "credit limit"):
                kind = .creditLimit
            case ("ccnum", _), (_, "card number"), (_, "卡号"), (_, "卡號"):
                kind = .number
            case ("notesplain", _):
                kind = .notes
            case (_, "account type"), (_, "账户类型"), (_, "帳戶類型"), (_, "賬戶類型"):
                kind = .accountType
            default:
                kind = .other
            }
            if kind == .other {
                value = nil
            } else {
                let stringValue = try? fields.decode(String.self, forKey: .value)
                let integerValue = try? fields.decode(Int.self, forKey: .value)
                value = (stringValue ?? integerValue.map(String.init))?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        var indicatesDebit: Bool {
            (kind == .accountType || kind == .network) && value.map(CardImport.isDebit) == true
        }
    }

    private static func isDebit(_ text: String) -> Bool {
        let text = text.lowercased()
        let names = ["储蓄卡", "儲蓄卡", "借记卡", "借記卡", "扣账卡", "扣賬卡", "扣帳卡",
                     "社保卡", "社會保障卡", "社会保障卡", "savings card", "atm card"]
        if names.contains(where: text.contains) { return true }
        // Common network labels include “Visa Debit” and “Debit Mastercard”.
        // Restrict a standalone debit marker to network names or explicit card labels.
        if text == "debit" || text.contains("debit card") { return true }
        let words = text.split { !$0.isLetter }
        return words.contains("debit") && !words.contains("credit") && CardNetwork.match(text) != nil
    }

    private static func safeMetadata(_ text: String) -> String {
        // Do not let a PAN entered as part of an item's title or custom fee field escape the Keychain boundary.
        text.replacingOccurrences(of: #"(?<![0-9])[0-9](?:[\p{Zs}\p{Pd}]?[0-9]){11,18}(?![0-9])"#, with: "••••", options: .regularExpression)
    }

    private static func feeFromNotes(_ notes: String?) -> String? {
        guard let notes else { return nil }
        let expression = #"(?i)^\s*(?:主卡年[费費]|年[费費]|annual fee)\s*[:：]\s*"#
        for line in notes.split(whereSeparator: \.isNewline) {
            let value = String(line)
            guard let prefix = value.range(of: expression, options: .regularExpression) else { continue }
            let fee = safeMetadata(String(value[prefix.upperBound...]).trimmingCharacters(in: .whitespaces))
            if !fee.isEmpty { return fee }
        }
        return nil
    }

    private static func normalizeExpiry(_ value: String) -> String {
        let digits = Array(value.filter(\.isASCII).filter(\.isNumber))
        if digits.count == 6, let year = Int(String(digits.prefix(4))), (1900...2199).contains(year),
           let month = Int(String(digits.suffix(2))), (1...12).contains(month) {
            return String(format: "%02d/%02d", month, year % 100)
        }
        if digits.count == 6, let year = Int(String(digits.suffix(4))), (1900...2199).contains(year),
           let month = Int(String(digits.prefix(2))), (1...12).contains(month) {
            return String(format: "%02d/%02d", month, year % 100)
        }
        return safeMetadata(value)
    }

    private static func decodeDetails(_ data: Data) -> [Detail] {
        let decoder = JSONDecoder()
        if let entries = try? decoder.decode([Detail].self, from: data) { return entries }
        if let entry = try? decoder.decode(Detail.self, from: data) { return [entry] }

        // Bulk item get can emit successive pretty-printed objects with no enclosing array.
        var entries: [Detail] = []
        var start = data.startIndex
        var depth = 0
        var quoted = false
        var escaped = false
        for index in data.indices {
            let byte = data[index]
            if quoted {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 { quoted = false }
                continue
            }
            switch byte {
            case 0x22: quoted = true
            case 0x7B:
                if depth == 0 { start = index }
                depth += 1
            case 0x7D where depth > 0:
                depth -= 1
                if depth == 0, let item = try? decoder.decode(Detail.self, from: data[start...index]) {
                    entries.append(item)
                }
            default: break
            }
        }
        return entries
    }

    static func classifyFailure(_ message: String, onMacOS majorVersion: Int) -> ImportError {
        let text = message.lowercased()
        if ["user canceled", "user cancelled", "user has canceled", "user has cancelled",
            "authorization canceled", "authorization cancelled"].contains(where: text.contains) {
            return .cancelled
        }
        if text.contains("no accounts configured") {
            return majorVersion >= 27 ? .appDataPermission : .accountUnavailable
        }
        if ["operation not permitted", "permission denied"].contains(where: text.contains),
           ["group containers", "shared data", "settings.json", "app data"].contains(where: text.contains) {
            return .appDataPermission
        }
        if ["desktop app", "lostconnectiontoapp", "connection reset", "connectionreset"].contains(where: text.contains) {
            return .desktopConnection
        }
        if ["not currently signed in", "not signed in", "no account", "account not found"].contains(where: text.contains) {
            return .accountUnavailable
        }
        if ["not authorized", "authentication", "authorization", "locked"].contains(where: text.contains) {
            return .authorization
        }
        return .command
    }

    private struct CommandOutput {
        let ok: Bool
        let output: Data
        let diagnostics: Data

        var failure: ImportError {
            classifyFailure(String(decoding: diagnostics, as: UTF8.self),
                            onMacOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        }
    }

    private static func run(_ executable: URL, _ arguments: [String], input: Data? = nil) throws -> CommandOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // Finder-launched apps don't inherit shell exports. Select the desktop integration
        // for this child process only, without inheriting unattended credentials or debug flags.
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("OP_") }
        environment["OP_BIOMETRIC_UNLOCK_ENABLED"] = "true"
        process.environment = environment
        let stdout = Pipe()
        let stderr = Pipe()
        let stdin = input.map { _ in Pipe() }
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = stdin.map { $0 as Any } ?? FileHandle.nullDevice
        do { try process.run() } catch { throw ImportError.command }

        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(90), execute: timeout)
        defer { timeout.cancel() }

        // Drain both pipes while the child runs. Bulk item get can exceed the OS pipe buffer.
        let diagnostics = PipeReader(stderr.fileHandleForReading)
        DispatchQueue.global(qos: .utility).async { diagnostics.read() }
        if let input, let writer = stdin?.fileHandleForWriting {
            DispatchQueue.global(qos: .utility).async {
                try? writer.write(contentsOf: input)
                try? writer.close()
            }
        }
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errors = diagnostics.wait()
        if process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGTERM {
            throw ImportError.timedOut
        }
        return CommandOutput(ok: process.terminationStatus == 0, output: output, diagnostics: errors)
    }

    private final class PipeReader: @unchecked Sendable {
        private let handle: FileHandle
        private let finished = DispatchSemaphore(value: 0)
        private var data = Data()

        init(_ handle: FileHandle) { self.handle = handle }

        func read() {
            data = handle.readDataToEndOfFile()
            finished.signal()
        }

        func wait() -> Data {
            finished.wait()
            return data
        }
    }
}

enum CardKeychain {
    enum StorageError: LocalizedError {
        case invalidNumber
        case unavailable(OSStatus)

        var errorDescription: String? {
            switch self {
            case .invalidNumber: "卡号应包含 12 至 19 位数字。可输入空格或连字符。"
            case let .unavailable(status): "无法访问 macOS 钥匙串（\(status)）。请确认登录钥匙串已解锁。"
            }
        }
    }

    static func normalizedNumber(_ number: String) -> String? {
        let digits = number.filter { !$0.isWhitespace && $0 != "-" }
        guard (12...19).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return digits
    }

    static func store(number: String, isFor cardID: String) throws {
        guard let normalized = normalizedNumber(number) else { throw StorageError.invalidNumber }
        let query = attributes(for: cardID)
        let attributes = [kSecValueData as String: Data(normalized.utf8)]
        let status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, attributes as CFDictionary))
        } else {
            try check(status)
        }
    }

    static func number(for cardID: String) throws -> String? {
        var query = attributes(for: cardID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, let number = String(data: data, encoding: .utf8) else {
            throw StorageError.unavailable(errSecDecode)
        }
        return number
    }

    static func removeNumber(for cardID: String) throws {
        let status = SecItemDelete(attributes(for: cardID) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func attributes(for cardID: String) -> [String: Any] {
        // An ad-hoc signed, local app can use the login keychain without a team entitlement.
        let bundle = Bundle.main.bundleIdentifier ?? "com.lookuplus.lookupcards"
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "\(bundle).card-number",
                kSecAttrAccount as String: cardID]
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw StorageError.unavailable(status) }
    }
}
