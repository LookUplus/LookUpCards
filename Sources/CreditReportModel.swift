import Combine
import Foundation

let creditAccountTypes = ["信用卡", "信用卡·外币", "消费贷款", "住房贷款", "其他"]
let creditCurrencies = ["人民币", "美元", "欧元", "英镑", "日元", "香港元", "澳门元", "其他"]
let creditAccountStatuses = ["正常", "未激活", "已销户", "已结清"]
let creditQueryReasons = ["信用卡审批", "贷款审批", "贷后管理", "担保资格审查", "本人查询"]

struct CreditAccount: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var bank: String
    var institution: String
    var accountType: String
    var currency: String
    var lastFour: String
    var openedAt: String
    var closedAt: String
    var creditLimit: Double?
    var balance: Double?
    var status: String
    var lastReportMonth: String
    var overdueCount: Int
    var note: String

    init(id: String = UUID().uuidString, bank: String, institution: String = "",
         accountType: String = "信用卡", currency: String = "人民币", lastFour: String = "",
         openedAt: String = "", closedAt: String = "", creditLimit: Double? = nil,
         balance: Double? = nil, status: String = "正常", lastReportMonth: String = "",
         overdueCount: Int = 0, note: String = "") {
        self.id = id
        self.bank = bank
        self.institution = institution.isEmpty ? bank : institution
        self.accountType = accountType
        self.currency = currency
        self.lastFour = lastFour
        self.openedAt = openedAt
        self.closedAt = closedAt
        self.creditLimit = creditLimit
        self.balance = balance
        self.status = status
        self.lastReportMonth = lastReportMonth
        self.overdueCount = overdueCount
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        bank = try c.decodeIfPresent(String.self, forKey: .bank) ?? ""
        institution = try c.decodeIfPresent(String.self, forKey: .institution) ?? bank
        accountType = try c.decodeIfPresent(String.self, forKey: .accountType) ?? "信用卡"
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "人民币"
        lastFour = try c.decodeIfPresent(String.self, forKey: .lastFour) ?? ""
        openedAt = try c.decodeIfPresent(String.self, forKey: .openedAt) ?? ""
        closedAt = try c.decodeIfPresent(String.self, forKey: .closedAt) ?? ""
        creditLimit = try c.decodeIfPresent(Double.self, forKey: .creditLimit)
        balance = try c.decodeIfPresent(Double.self, forKey: .balance)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "正常"
        lastReportMonth = try c.decodeIfPresent(String.self, forKey: .lastReportMonth) ?? ""
        overdueCount = try c.decodeIfPresent(Int.self, forKey: .overdueCount) ?? 0
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    var isCreditCard: Bool { accountType.hasPrefix("信用卡") }
    var isActive: Bool { status != "已销户" && status != "已结清" }
    var isLoan: Bool { !isCreditCard }
}

struct CreditQuery: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var date: String
    var institution: String
    var reason: String
    var isSelf: Bool

    init(id: String = UUID().uuidString, date: String, institution: String,
         reason: String, isSelf: Bool? = nil) {
        self.id = id
        self.date = date
        self.institution = institution
        self.reason = reason
        self.isSelf = isSelf ?? (institution == "本人" || reason.hasPrefix("本人查询"))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        institution = try c.decodeIfPresent(String.self, forKey: .institution) ?? ""
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        isSelf = try c.decodeIfPresent(Bool.self, forKey: .isSelf)
            ?? (institution == "本人" || reason.hasPrefix("本人查询"))
    }

    var dedupeKey: String { "\(date)|\(institution)|\(reason)|\(isSelf)" }
}

struct CreditReport: Codable, Equatable, Sendable {
    var id: String
    var schemaVersion: Int
    var reportDate: String
    var sourceLabel: String
    var overdueSummary: String
    var publicRecordNote: String
    var notes: String
    var accounts: [CreditAccount]
    var queries: [CreditQuery]

    init(id: String = UUID().uuidString, schemaVersion: Int = 1, reportDate: String = "", sourceLabel: String = "",
         overdueSummary: String = "", publicRecordNote: String = "", notes: String = "",
         accounts: [CreditAccount] = [], queries: [CreditQuery] = []) {
        self.id = id
        self.schemaVersion = schemaVersion
        self.reportDate = reportDate
        self.sourceLabel = sourceLabel
        self.overdueSummary = overdueSummary
        self.publicRecordNote = publicRecordNote
        self.notes = notes
        self.accounts = accounts
        self.queries = queries
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        reportDate = try c.decodeIfPresent(String.self, forKey: .reportDate) ?? ""
        sourceLabel = try c.decodeIfPresent(String.self, forKey: .sourceLabel) ?? ""
        overdueSummary = try c.decodeIfPresent(String.self, forKey: .overdueSummary) ?? ""
        publicRecordNote = try c.decodeIfPresent(String.self, forKey: .publicRecordNote) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        accounts = try c.decodeIfPresent([CreditAccount].self, forKey: .accounts) ?? []
        queries = try c.decodeIfPresent([CreditQuery].self, forKey: .queries) ?? []
    }

    var isEmpty: Bool {
        accounts.isEmpty && queries.isEmpty && reportDate.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

struct CreditBankSummary: Identifiable, Equatable, Sendable {
    let bank: String
    let accountCount: Int
    let maxLimit: Double
    let totalBalance: Double
    let rmbCount: Int
    let foreignCount: Int

    var id: String { bank }
    var utilization: Double? { maxLimit > 0 ? totalBalance / maxLimit : nil }
}

struct CreditQueryWindow: Equatable, Sendable {
    let label: String
    let startDate: String
    let cardApprovals: Int
    let loanApprovals: Int
    let postLoan: Int
    let otherCount: Int

    var totalApprovals: Int { cardApprovals + loanApprovals }
    var totalInstitution: Int { totalApprovals + postLoan + otherCount }
}

enum CreditReportStats {
    static func isoDayString(_ date: Date, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func isValidDayString(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count == 10, t.filter({ $0 == "-" }).count == 2 else { return false }
        let parts = t.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              y >= 1900, y <= 2200, m >= 1, m <= 12, d >= 1, d <= 31 else { return false }
        return true
    }

    static func shiftedDay(_ isoDay: String, monthsDelta: Int, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!) -> String {
        let parts = isoDay.prefix(10).split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
            return isoDay
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        var comp = DateComponents(year: y, month: m, day: 1)
        guard let firstOfMonth = cal.date(from: comp),
              let shiftedMonth = cal.date(byAdding: .month, value: monthsDelta, to: firstOfMonth) else {
            return isoDay
        }
        comp = cal.dateComponents([.year, .month], from: shiftedMonth)
        let range = cal.range(of: .day, in: .month, for: shiftedMonth)
        let maxDay = range?.count ?? 28
        comp.day = min(d, maxDay)
        guard let result = cal.date(from: comp) else { return isoDay }
        return isoDayString(result, timeZone: timeZone)
    }

    static func bankSummaries(_ accounts: [CreditAccount]) -> [CreditBankSummary] {
        let activeCards = accounts.filter { $0.isCreditCard && $0.isActive }
        let grouped = Dictionary(grouping: activeCards, by: \.bank)
        return grouped.map { bank, rows in
            let limits = rows.compactMap(\.creditLimit)
            let maxLimit = limits.max() ?? 0
            let totalBalance = rows.reduce(0.0) { $0 + ($1.balance ?? 0) }
            let rmb = rows.filter { $0.currency == "人民币" }.count
            return CreditBankSummary(bank: bank, accountCount: rows.count, maxLimit: maxLimit,
                                     totalBalance: totalBalance, rmbCount: rmb,
                                     foreignCount: rows.count - rmb)
        }
        .sorted { lhs, rhs in
            if abs(lhs.totalBalance - rhs.totalBalance) > 0.001 { return lhs.totalBalance > rhs.totalBalance }
            return lhs.maxLimit > rhs.maxLimit
        }
    }

    static func queryWindows(queries: [CreditQuery], asOf: String) -> [CreditQueryWindow] {
        let base = asOf.trimmingCharacters(in: .whitespaces)
        guard base.count >= 10 else { return [] }
        let day = String(base.prefix(10))
        let specs: [(String, Int)] = [("近 1 月", -1), ("近 3 月", -3), ("近 6 月", -6), ("近 12 月", -12), ("近 2 年", -24)]
        return specs.map { label, delta in
            let start = shiftedDay(day, monthsDelta: delta)
            var card = 0, loan = 0, post = 0, other = 0
            for q in queries where !q.isSelf {
                guard q.date.count >= 10 else { continue }
                let qd = String(q.date.prefix(10))
                guard qd >= start && qd <= day else { continue }
                switch q.reason {
                case "信用卡审批": card += 1
                case "贷款审批": loan += 1
                case "贷后管理": post += 1
                default: other += 1
                }
            }
            return CreditQueryWindow(label: label, startDate: start, cardApprovals: card,
                                     loanApprovals: loan, postLoan: post, otherCount: other)
        }
    }

    static func institutionShortLabel(_ inst: String) -> String {
        var s = inst.trimmingCharacters(in: .whitespaces)
        let prefixes = [
            ("中国建设银行", "建设银行"), ("中国工商银行", "工商银行"), ("中国农业银行", "农业银行"),
            ("中国银行", "中国银行"), ("中国邮政储蓄银行", "邮储银行"), ("中国民生银行", "民生银行"),
        ]
        for (from, to) in prefixes where s.hasPrefix(from) {
            s = to + String(s.dropFirst(from.count))
            break
        }
        for token in ["股份有限公司", "有限责任公司", "有限公司", "信用卡中心"] {
            s = s.replacingOccurrences(of: token, with: "")
        }
        return s.isEmpty ? inst : s
    }

    static func deduplicatedAppend(_ existing: [CreditQuery], incoming: [CreditQuery]) -> (merged: [CreditQuery], added: Int, skipped: Int) {
        var seen = Set(existing.map(\.dedupeKey))
        var merged = existing
        var added = 0, skipped = 0
        for item in incoming {
            if seen.contains(item.dedupeKey) {
                skipped += 1
            } else {
                seen.insert(item.dedupeKey)
                merged.append(item)
                added += 1
            }
        }
        return (merged, added, skipped)
    }

    static func parseBatchQueries(_ text: String) -> (parsed: [CreditQuery], skipped: Int) {
        var parsed: [CreditQuery] = []
        var skipped = 0
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        for rawLine in lines {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            line = line.replacingOccurrences(of: "，", with: " ").replacingOccurrences(of: "、", with: " ")
            let tokens = line.split(separator: " ").map(String.init).filter { !$0.isEmpty }
            guard let first = tokens.first else { continue }
            let cleaned = first.replacingOccurrences(of: "年", with: "-")
                .replacingOccurrences(of: "月", with: "-")
                .replacingOccurrences(of: "日", with: "")
                .replacingOccurrences(of: "/", with: "-")
            let parts = cleaned.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, parts[0] >= 1900, parts[0] <= 2200, parts[1] >= 1, parts[1] <= 12, parts[2] >= 1, parts[2] <= 31 else {
                skipped += 1
                continue
            }
            let day = String(format: "%04d-%02d-%02d", parts[0], parts[1], parts[2])
            if tokens.count == 1 {
                skipped += 1
            } else if tokens.count == 2 {
                let reason = tokens[1]
                let isSelf = reason.hasPrefix("本人查询")
                parsed.append(CreditQuery(date: day, institution: isSelf ? "本人" : reason, reason: reason, isSelf: isSelf))
            } else {
                let reason = tokens.last!
                let inst = tokens[1..<(tokens.count - 1)].joined()
                let isSelf = inst == "本人" || reason.hasPrefix("本人查询")
                parsed.append(CreditQuery(date: day, institution: inst, reason: reason, isSelf: isSelf))
            }
        }
        return (parsed, skipped)
    }

    private static func accountIdentity(_ account: CreditAccount) -> String {
        "\(account.accountType)|\(account.currency)|\(account.openedAt)|\(account.institution)"
    }

    static func diff(older: CreditReport, newer: CreditReport) -> CreditReportDiff {
        let oldMap = Dictionary(older.accounts.map { (accountIdentity($0), $0) }, uniquingKeysWith: { a, _ in a })
        let newMap = Dictionary(newer.accounts.map { (accountIdentity($0), $0) }, uniquingKeysWith: { a, _ in a })
        var opened: [CreditAccount] = []
        var closed: [CreditAccount] = []
        var disappeared = 0
        for (key, oldAcc) in oldMap {
            if let newAcc = newMap[key] {
                if oldAcc.isActive && !newAcc.isActive { closed.append(newAcc) }
            } else {
                disappeared += 1
            }
        }
        for (key, newAcc) in newMap where oldMap[key] == nil {
            opened.append(newAcc)
        }
        opened.sort { $0.openedAt > $1.openedAt }
        closed.sort { $0.closedAt > $1.closedAt }
        let oldFrom = older.reportDate
        let newTo = newer.reportDate
        let addedQ = newer.queries.filter { q in
            !q.isSelf && String(q.date.prefix(10)) > String(oldFrom.prefix(10)) && String(q.date.prefix(10)) <= String(newTo.prefix(10))
        }.count
        let oldSums = bankSummaries(older.accounts)
        let newSums = bankSummaries(newer.accounts)
        let oldLim = oldSums.reduce(0.0) { $0 + $1.maxLimit }
        let newLim = newSums.reduce(0.0) { $0 + $1.maxLimit }
        let oldBal = oldSums.reduce(0.0) { $0 + $1.totalBalance }
        let newBal = newSums.reduce(0.0) { $0 + $1.totalBalance }
        return CreditReportDiff(
            olderDate: older.reportDate, newerDate: newer.reportDate,
            newlyOpened: opened, newlyClosed: closed, disappearedCount: disappeared,
            institutionQueriesAdded: addedQ, maxLimitDelta: newLim - oldLim, balanceDelta: newBal - oldBal
        )
    }

    static func sampleReport() -> CreditReport {
        var report = CreditReport(
            reportDate: "2026-12-01",
            sourceLabel: "示例简版个人信用报告（合成数据，仅用于功能演示）",
            overdueSummary: "示例：信用卡与贷款均无逾期记录。",
            publicRecordNote: "示例：近 5 年无公共信息记录。",
            notes: "这是公开演示用的虚构数据，可在「报告概况 → 编辑概况」修改或清空后录入你自己的报告。"
        )
        report.accounts = [
            CreditAccount(id: "sample-1", bank: "示例银行甲", institution: "示例银行甲信用卡中心", accountType: "信用卡",
                          currency: "人民币", openedAt: "2022-05-10", creditLimit: 50_000, balance: 8_000,
                          status: "正常", lastReportMonth: "2026-11"),
            CreditAccount(id: "sample-2", bank: "示例银行甲", institution: "示例银行甲信用卡中心", accountType: "信用卡·外币",
                          currency: "美元", openedAt: "2023-02-01", creditLimit: 50_000, balance: 0,
                          status: "正常", lastReportMonth: "2026-11"),
            CreditAccount(id: "sample-3", bank: "示例银行乙", institution: "示例银行乙信用卡中心", accountType: "信用卡",
                          currency: "人民币", openedAt: "2025-06-18", creditLimit: 30_000, balance: 12_000,
                          status: "正常", lastReportMonth: "2026-11"),
            CreditAccount(id: "sample-4", bank: "示例银行丙", institution: "示例银行丙", accountType: "消费贷款",
                          openedAt: "2023-01-01", closedAt: "2025-08", status: "已结清",
                          note: "历史消费贷款，已结清"),
            CreditAccount(id: "sample-5", bank: "示例银行丁", institution: "示例银行丁信用卡中心", accountType: "信用卡",
                          openedAt: "2020-01-10", closedAt: "2025-10", status: "已销户"),
        ]
        report.queries = [
            CreditQuery(id: "sq-1", date: "2026-11-20", institution: "示例银行乙信用卡中心", reason: "信用卡审批"),
            CreditQuery(id: "sq-2", date: "2026-10-12", institution: "示例银行甲信用卡中心", reason: "贷后管理"),
            CreditQuery(id: "sq-3", date: "2026-09-01", institution: "示例银行乙", reason: "信用卡审批"),
            CreditQuery(id: "sq-4", date: "2026-06-10", institution: "本人", reason: "本人查询（网上银行）"),
        ]
        return report
    }
}


struct CreditReportArchive: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var selectedReportID: String?
    var reports: [CreditReport]

    init(schemaVersion: Int = 2, selectedReportID: String? = nil, reports: [CreditReport] = []) {
        self.schemaVersion = 2
        self.selectedReportID = selectedReportID
        self.reports = reports
        normalizeSelection()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = 2
        selectedReportID = try c.decodeIfPresent(String.self, forKey: .selectedReportID)
        reports = try c.decode([CreditReport].self, forKey: .reports)
        normalizeSelection()
    }

    mutating func normalizeSelection() {
        let sorted = sortedReports
        if let sel = selectedReportID, sorted.contains(where: { $0.id == sel }) {
            selectedReportID = sel
        } else {
            selectedReportID = sorted.last?.id
        }
    }

    var sortedReports: [CreditReport] {
        reports.sorted { lhs, rhs in
            if lhs.reportDate != rhs.reportDate { return lhs.reportDate < rhs.reportDate }
            return lhs.id < rhs.id
        }
    }

    var current: CreditReport? {
        guard !reports.isEmpty else { return nil }
        if let sel = selectedReportID, let found = reports.first(where: { $0.id == sel }) { return found }
        return sortedReports.last
    }

    static func fromSingle(_ report: CreditReport) -> CreditReportArchive {
        CreditReportArchive(selectedReportID: report.id, reports: [report])
    }
}

struct CreditReportDiff: Equatable, Sendable {
    let olderDate: String
    let newerDate: String
    let newlyOpened: [CreditAccount]
    let newlyClosed: [CreditAccount]
    let disappearedCount: Int
    let institutionQueriesAdded: Int
    let maxLimitDelta: Double
    let balanceDelta: Double

    var isEmptyChange: Bool { newlyOpened.isEmpty && newlyClosed.isEmpty && institutionQueriesAdded == 0 }
}

@MainActor
final class CreditReportStore: ObservableObject {
    let fileURL: URL
    let backupDirectory: URL
    @Published private(set) var archive: CreditReportArchive
    @Published var errorMessage: String?

    var report: CreditReport {
        archive.current ?? CreditReport()
    }

    init(directory: URL, previewMode: Bool = false) {
        let folder = directory
        self.fileURL = folder.appendingPathComponent(previewMode ? "credit-report-demo.json" : "credit-report.json", isDirectory: false)
        self.backupDirectory = folder.appendingPathComponent("Credit Backups", isDirectory: true)
        var loaded = CreditReportArchive()
        if let data = try? Data(contentsOf: self.fileURL), !data.isEmpty {
            if let decodedArchive = try? JSONDecoder().decode(CreditReportArchive.self, from: data) {
                loaded = decodedArchive
            } else if let legacy = try? JSONDecoder().decode(CreditReport.self, from: data) {
                loaded = CreditReportArchive.fromSingle(legacy)
            } else {
                self.errorMessage = "本机征信文件读取失败，原文件保持不动；可先备份再重新保存。"
            }
        }
        loaded.normalizeSelection()
        self.archive = loaded
    }

    func selectReport(id: String) {
        guard archive.reports.contains(where: { $0.id == id }) else { return }
        archive.selectedReportID = id
        archive.normalizeSelection()
    }

    func save(_ next: CreditReport) throws {
        var updated = archive
        if let idx = updated.reports.firstIndex(where: { $0.id == next.id }) {
            updated.reports[idx] = next
        } else {
            updated.reports.append(next)
        }
        updated.selectedReportID = next.id
        updated.normalizeSelection()
        try saveArchive(updated)
    }

    func deleteReport(id: String) throws {
        var updated = archive
        updated.reports.removeAll { $0.id == id }
        updated.normalizeSelection()
        try saveArchive(updated)
    }

    @discardableResult
    func upsertImportedReports(_ incoming: [CreditReport]) throws -> (added: Int, replaced: Int, skipped: Int) {
        var added = 0, replaced = 0, skipped = 0
        var updated = archive
        for var item in incoming {
            let day = String(item.reportDate.prefix(10))
            guard !day.isEmpty else { skipped += 1; continue }
            item.reportDate = item.reportDate.count > 10 ? day : item.reportDate
            if let idx = updated.reports.firstIndex(where: { String($0.reportDate.prefix(10)) == day }) {
                var probe = item
                probe.id = updated.reports[idx].id
                if updated.reports[idx] == probe {
                    skipped += 1
                } else {
                    updated.reports[idx] = probe
                    replaced += 1
                }
            } else {
                updated.reports.append(item)
                added += 1
            }
        }
        updated.selectedReportID = incoming.map(\.reportDate).max().flatMap { latestDay in
            updated.reports.last(where: { String($0.reportDate.prefix(10)) == String(latestDay.prefix(10)) })?.id
        } ?? updated.selectedReportID
        updated.normalizeSelection()
        try saveArchive(updated)
        return (added, replaced, skipped)
    }

    func saveArchive(_ nextArchive: CreditReportArchive) throws {
        var normalized = nextArchive
        normalized.schemaVersion = 2
        normalized.normalizeSelection()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(normalized)
        try persistData(data, makingBackupOfExisting: true)
        archive = normalized
        errorMessage = nil
    }

    func export(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(archive)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: url.path)
    }

    @discardableResult
    func importFile(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let importedArchive = try? JSONDecoder().decode(CreditReportArchive.self, from: data) {
            try saveArchive(importedArchive)
            return "已从完整备份恢复 \(importedArchive.reports.count) 期征信报告（原数据已自动备份到 Credit Backups）。"
        }
        let single = try JSONDecoder().decode(CreditReport.self, from: data)
        let result = try upsertImportedReports([single])
        return "单期备份已合并：新增 \(result.added) 期、覆盖更新 \(result.replaced) 期、跳过重复 \(result.skipped) 期（原有其他历史期已保留）。"
    }

    func loadSample() throws {
        try save(CreditReportStats.sampleReport())
    }

    private func persistData(_ data: Data, makingBackupOfExisting: Bool) throws {
        let fm = FileManager.default
        let folder = fileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: folder.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: NSNumber(value: 0o700)])
        }
        if makingBackupOfExisting, fm.fileExists(atPath: fileURL.path), let oldData = try? Data(contentsOf: fileURL) {
            try fm.createDirectory(at: backupDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: NSNumber(value: 0o700)])
            try fm.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: backupDirectory.path)
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let backupURL = backupDirectory.appendingPathComponent("credit-report-\(stamp)-\(UUID().uuidString.prefix(8)).json")
            try writeSecure(oldData, to: backupURL)
            pruneBackups(keep: 10)
        }
        do {
            try writeSecure(data, to: fileURL)
            let written = try Data(contentsOf: fileURL)
            _ = try JSONDecoder().decode(CreditReportArchive.self, from: written)
            try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: fileURL.path)
        } catch {
            throw error
        }
    }

    private func writeSecure(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: url.path)
    }

    private func pruneBackups(keep: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil) else { return }
        let backups = files.filter { $0.lastPathComponent.hasPrefix("credit-report-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard backups.count > keep else { return }
        for old in backups.prefix(backups.count - keep) {
            try? fm.removeItem(at: old)
        }
    }

    func backupCount() -> Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil) else { return 0 }
        return files.filter { $0.lastPathComponent.hasPrefix("credit-report-") && $0.pathExtension == "json" }.count
    }
}
