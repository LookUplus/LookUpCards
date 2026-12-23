import Foundation
import CryptoKit

/// The sync service lives under one FN Connect site. Never accept credentials, paths with tokens,
/// arbitrary network targets or alternate protocols as a sync address.
struct NASAddress: Equatable {
    let origin: URL
    var bridge: URL { origin.appending(path: "app/lookupcards/bridge.html") }
    var mobile: URL { origin.appending(path: "app/lookupcards/", directoryHint: .isDirectory) }
    var host: String { origin.host()! }

    init?(_ value: String) {
        var input = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if input.hasPrefix("https://") { input.removeFirst(8) }
        if input.hasSuffix("/") { input.removeLast() }
        if input.hasSuffix("/app/lookupcards") { input.removeLast("/app/lookupcards".count) }
        if input.hasSuffix(".fnos.net") { input.removeLast(9) }
        guard (1...63).contains(input.utf8.count), input.first != "-", input.last != "-",
              input.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
              let url = URL(string: "https://\(input).fnos.net/") else { return nil }
        origin = url
    }

    /// A launch hint only pre-fills the form. No connection is ever made from an argument.
    static func setupAddress(_ arguments: [String]) -> Self? {
        guard let index = arguments.firstIndex(of: "--setup-nas"), arguments.indices.contains(index + 1)
        else { return nil }
        return Self(arguments[index + 1])
    }

    func contains(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == "https" && url.host() == host && url.user() == nil && url.password() == nil
            && (url.port == nil || url.port == 443)
    }
}

enum NASFailure: Error {
    case login, denied, unavailable, changed, invalid, backup, incompatible, tooLarge

    var message: String {
        switch self {
        case .login: "请登录飞牛后继续同步。本机修改仍会保存。"
        case .denied: "此账号没有访问权限。请用安装应用时指定的账号登录。"
        case .unavailable: "暂时无法连接 NAS。修改保存在本机，恢复连接后自动重试。"
        case .changed: "另一台设备刚刚更新了档案。请重新同步，核对最新版本。"
        case .invalid: "档案数据未通过检查，已保留本机和 NAS 上的版本。"
        case .backup: "无法在本机保存备份，已暂停替换。请检查磁盘空间和文件权限。"
        case .incompatible: "未找到可用的同步服务，请检查 NAS 上的 LookUp Cards 是否已启动。"
        case .tooLarge: "数据超过同步服务的大小限制，已保留在本机。"
        }
    }
}

struct NASRemote: Decodable {
    let revision: Int
    let updatedAt: Int64
    let document: SyncDocument?

    func validate() throws {
        guard revision >= 0, (revision == 0) == (document == nil), updatedAt >= 0 else { throw NASFailure.invalid }
        try document?.validate()
    }
}

struct NASUpload: Encodable {
    let revision: Int
    let document: SyncDocument
}

@MainActor
protocol NASTransport: AnyObject {
    func read(after revision: Int?) async throws -> NASRemote?
    func write(_ upload: NASUpload) async throws -> NASRemote
    func recoverLogin() async throws
}

/// Acknowledgements refer to both the server version and the local copy it represents.
struct NASCheckpoint: Codable {
    let revision: Int
    let identity: Data
    // Reattaching a local card, preserving title overrides etc. can normalize fields.
    // Keep both representations to distinguish these from real competing changes.
    let remoteIdentity: Data

    init(_ document: SyncDocument, revision: Int, from remote: SyncDocument? = nil) throws {
        self.revision = revision
        identity = try document.syncIdentity()
        remoteIdentity = try remote?.syncIdentity() ?? identity
    }
}

extension SyncDocument {
    func syncIdentity() throws -> Data {
        Data(SHA256.hash(data: try canonicalData()))
    }
}

enum NASDecision: Equatable {
    case upload, receive, identical, conflict

    /// Only upload into an empty store on a new connection. If a previously populated NAS resets,
    /// let the user decide whether they want to repopulate it.
    static func decide(local: SyncDocument, remote: NASRemote, base: NASCheckpoint?) throws -> Self {
        try local.validate()
        try remote.validate()
        guard let incoming = remote.document else { return base == nil ? .upload : .conflict }
        let current = try local.syncIdentity()
        let remoteIdentity = try incoming.syncIdentity()
        if current == remoteIdentity { return .identical }
        guard let base else {
            return local.isEmpty ? .receive : .conflict
        }
        guard remote.revision >= base.revision else { return .conflict }
        if base.remoteIdentity == remoteIdentity { return base.identity == current ? .identical : .upload }
        if base.identity == current { return .receive }
        return .conflict
    }
}

/// Private recovery copies live outside both the app bundle and the repository.
struct NASArchive {
    let folder: URL

    enum Snapshot: Codable {
        case mac(Library)
        case nas(SyncDocument)
    }

    func save(_ snapshot: Snapshot) throws {
        do {
            let fs = FileManager.default
            try fs.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            let source: String
            switch snapshot {
            case .mac: source = "Mac"
            case .nas: source = "NAS"
            }
            let stamp = Int64(Date().timeIntervalSince1970 * 1000)
            let path = folder.appending(path: "cards-\(stamp)-\(source)-\(UUID().uuidString).json")
            try JSONEncoder().encode(snapshot).write(to: path, options: .atomic)
            try fs.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
            for old in files.dropFirst(10) { try? fs.removeItem(at: old) }
        } catch {
            throw NASFailure.backup
        }
    }

    var files: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter {
            $0.lastPathComponent.range(of: #"^cards-\d{13}-(Mac|NAS)-[0-9A-F-]{36}\.json$"#,
                                       options: .regularExpression) != nil
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
