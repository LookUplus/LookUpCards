import Foundation

enum CreditReportRegression {
    @MainActor
    static func run() throws {
        precondition(WorkspacePage.overview.title == "权益总览")
        precondition(WorkspacePage.mileage.title == "里程测算")
        precondition(WorkspacePage.creditReport.title == "个人征信")
        precondition(WorkspacePage.overview != WorkspacePage.benefits)
        precondition(WorkspacePage.mileageHubDefault == .mileageCompare)
        precondition(WorkspacePage.mileage != WorkspacePage.mileageCompare)
        checkBankSummaries()
        checkQueryWindows()
        checkHelpers()
        try checkStore()
        try checkMultiPeriod()
    }

    private static func checkBankSummaries() {
        let accounts = [
            CreditAccount(id: "a1", bank: "示例甲银行", accountType: "信用卡", currency: "人民币",
                          creditLimit: 50_000, balance: 10_000, status: "正常"),
            CreditAccount(id: "a2", bank: "示例甲银行", accountType: "信用卡·外币", currency: "美元",
                          creditLimit: 30_000, balance: 5_000, status: "正常"),
            CreditAccount(id: "a3", bank: "示例乙银行", accountType: "信用卡",
                          creditLimit: 20_000, balance: 18_000, status: "正常"),
            CreditAccount(id: "a4", bank: "示例甲银行", accountType: "信用卡",
                          creditLimit: 99_000, balance: 0, status: "已销户"),
            CreditAccount(id: "a5", bank: "示例丙贷款", accountType: "消费贷款",
                          creditLimit: nil, balance: 5_000, status: "正常"),
        ]
        let summaries = CreditReportStats.bankSummaries(accounts)
        precondition(summaries.count == 2)
        precondition(summaries[0].bank == "示例乙银行" && summaries[0].totalBalance == 18_000)
        let first = summaries[1]
        precondition(first.bank == "示例甲银行")
        precondition(first.accountCount == 2)
        precondition(first.maxLimit == 50_000, "multi-currency limit must not sum")
        precondition(first.totalBalance == 15_000)
        precondition(first.rmbCount == 1 && first.foreignCount == 1)
        precondition(abs((first.utilization ?? 0) - 0.3) < 1e-9)
    }

    private static func checkQueryWindows() {
        let queries = [
            CreditQuery(date: "2026-11-06", institution: "示例银行A", reason: "信用卡审批"),
            CreditQuery(date: "2026-11-05", institution: "示例银行B", reason: "信用卡审批"),
            CreditQuery(date: "2026-09-06", institution: "示例银行C", reason: "贷款审批"),
            CreditQuery(date: "2026-11-10", institution: "示例银行D", reason: "贷后管理"),
            CreditQuery(date: "2026-12-07", institution: "示例银行E", reason: "信用卡审批"),
            CreditQuery(date: "2026-11-08", institution: "本人", reason: "本人查询（网上银行）"),
            CreditQuery(date: "2026-11-08", institution: "本人", reason: "本人查询（网上银行）", isSelf: true),
        ]
        let windows = CreditReportStats.queryWindows(queries: queries, asOf: "2026-12-06")
        precondition(windows.count == 5)
        precondition(windows[0].label == "近 1 月" && windows[0].startDate == "2026-11-06")
        precondition(windows[0].cardApprovals == 1 && windows[0].loanApprovals == 0 && windows[0].postLoan == 1)
        precondition(windows[1].startDate == "2026-09-06")
        precondition(windows[1].cardApprovals == 2 && windows[1].loanApprovals == 1)
        precondition(windows[3].startDate == "2025-12-06" && windows[3].cardApprovals == 2)

        precondition(CreditReportStats.shiftedDay("2026-03-31", monthsDelta: -1) == "2026-02-28")
        precondition(CreditReportStats.shiftedDay("2024-03-31", monthsDelta: -1) == "2024-02-29")
    }

    private static func checkHelpers() {
        precondition(CreditReportStats.institutionShortLabel("中国建设银行股份有限公司杭州萧山支行") == "建设银行杭州萧山支行")
        precondition(CreditReportStats.institutionShortLabel("中信银行股份有限公司信用卡中心") == "中信银行")
        precondition(CreditReportStats.isValidDayString("2026-12-06"))
        precondition(!CreditReportStats.isValidDayString("2026-13-01"))
        precondition(!CreditReportStats.isValidDayString("26-12-06"))

        let batch = """
        2026-11-24 示例甲银行 信用卡审批
        2026年11月6日 示例乙银行信用卡中心 信用卡审批
        2026/9/1 本人 本人查询（网上银行）
        2025-06-30 某银行 贷后管理
        这不是一行查询记录
        """
        let parsed = CreditReportStats.parseBatchQueries(batch)
        precondition(parsed.parsed.count == 4 && parsed.skipped == 1)
        precondition(parsed.parsed[0].date == "2026-11-24" && parsed.parsed[0].reason == "信用卡审批")
        precondition(parsed.parsed[1].date == "2026-11-06" && parsed.parsed[1].institution == "示例乙银行信用卡中心")
        precondition(parsed.parsed[2].isSelf && parsed.parsed[2].date == "2026-09-01")

        let merged = CreditReportStats.deduplicatedAppend(parsed.parsed, incoming: [
            CreditQuery(date: "2026-11-24", institution: "示例甲银行", reason: "信用卡审批"),
            CreditQuery(date: "2026-12-01", institution: "示例丙银行", reason: "贷款审批"),
        ])
        precondition(merged.added == 1 && merged.skipped == 1 && merged.merged.count == 5)

        let selfDecoded = try? JSONDecoder().decode(CreditQuery.self, from: Data(#"{"date":"2026-01-01","institution":"本人","reason":"本人查询"}"#.utf8))
        precondition(selfDecoded?.isSelf == true)

        let encoded = try? JSONEncoder().encode(CreditReport())
        let object = encoded.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let keys = Set(object?.keys ?? [:].keys)
        for forbidden in ["name", "fullName", "idNumber", "idCard", "idNo", "certificateNumber"] {
            precondition(!keys.contains(forbidden), "privacy field must not exist: \(forbidden)")
        }

        let sample = CreditReportStats.sampleReport()
        precondition(!sample.accounts.isEmpty && !sample.queries.isEmpty)
        precondition(sample.notes.contains("虚构") || sample.sourceLabel.contains("示例"))
    }


    @MainActor
    private static func checkMultiPeriod() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("credit-multi-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Legacy v1 file without top-level id / reports keys -> migrates cleanly and backs up before first write
        let legacy = CreditReport(reportDate: "2026-12-06", sourceLabel: "legacy", accounts: [], queries: [])
        let legacyData = try JSONEncoder().encode(legacy)
        var legacyDict = try JSONSerialization.jsonObject(with: legacyData) as! [String: Any]
        legacyDict.removeValue(forKey: "id")
        legacyDict["accounts"] = [["bank": "示例行", "status": "正常"]]
        let legacyBytes = try JSONSerialization.data(withJSONObject: legacyDict)
        let fileURL = tempRoot.appendingPathComponent("credit-report.json")
        try legacyBytes.write(to: fileURL)

        let migrated = CreditReportStore(directory: tempRoot, previewMode: false)
        precondition(migrated.archive.reports.count == 1)
        precondition(migrated.report.reportDate == "2026-12-06" && !migrated.report.id.isEmpty)
        precondition(migrated.errorMessage == nil)
        try migrated.save(migrated.report)
        precondition(migrated.backupCount() == 1, "legacy file backed up before v2 write")
        let rawSaved = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        precondition(rawSaved?["reports"] != nil && rawSaved?["schemaVersion"] as? Int == 2)

        // Archive requires 'reports' key so a single CreditReport JSON cannot decode as archive
        let singleEnc = try JSONEncoder().encode(migrated.report)
        precondition((try? JSONDecoder().decode(CreditReportArchive.self, from: singleEnc)) == nil)

        // Unactivated account counted in active summary accountCount without adding fake balance
        let unact = CreditAccount(id: "u1", bank: "示例行", accountType: "信用卡", currency: "人民币", status: "未激活")
        precondition(unact.isActive)
        let sumsU = CreditReportStats.bankSummaries([
            CreditAccount(id: "n1", bank: "示例行", accountType: "信用卡", creditLimit: 50_000, balance: 10_000, status: "正常"),
            unact,
        ])
        precondition(sumsU.count == 1 && sumsU[0].accountCount == 2 && sumsU[0].maxLimit == 50_000 && sumsU[0].totalBalance == 10_000)

        // Multi-period upsert & dedupe by reportDate
        var r1 = CreditReport(id: "r-2025", reportDate: "2025-12-12", sourceLabel: "一期", accounts: [unact], queries: [])
        var r2 = CreditReport(id: "r-2026", reportDate: "2026-01-04", sourceLabel: "二期", accounts: [
            CreditAccount(id: "c1", bank: "示例行", institution: "示例行支行", accountType: "信用卡", openedAt: "2025-01-01", creditLimit: 50_000, balance: 10_000, status: "正常")
        ], queries: [CreditQuery(date: "2026-01-02", institution: "示例行", reason: "信用卡审批")])
        let res1 = try migrated.upsertImportedReports([r2, r1])
        precondition(res1.added == 2 && res1.replaced == 0 && res1.skipped == 0)
        precondition(migrated.archive.sortedReports.map(\.reportDate) == ["2025-12-12", "2026-01-04", "2026-12-06"])

        // Same reportDate with identical payload but new random id -> skipped
        r1.id = "random-other"
        let res2 = try migrated.upsertImportedReports([r1])
        precondition(res2.skipped == 1 && migrated.archive.reports.count == 3)

        // Same reportDate changed content -> replaced preserving original id
        r2.notes = "修正说明"
        r2.id = "another-new-id"
        let res3 = try migrated.upsertImportedReports([r2])
        precondition(res3.replaced == 1 && migrated.archive.reports.count == 3)
        let keptR2 = migrated.archive.reports.first { $0.reportDate == "2026-01-04" }!
        precondition(keptR2.id == r2.id || !keptR2.id.isEmpty)
        precondition(keptR2.notes == "修正说明" && keptR2.id != "another-new-id", "original id preserved on same-date replace")

        // diff between older (r2 pre-edit has 1 acc) and a synthetic newer period
        var r3 = CreditReport(id: "r3", reportDate: "2026-02-01", sourceLabel: "三期", accounts: [
            CreditAccount(id: "c1b", bank: "示例行", institution: "示例行支行", accountType: "信用卡", openedAt: "2025-01-01", closedAt: "2026-01", creditLimit: 50_000, balance: 12_000, status: "已销户"),
            CreditAccount(id: "c-new", bank: "示例二行", institution: "示例二行", accountType: "信用卡", openedAt: "2026-01-20", creditLimit: 30_000, balance: 3_000, status: "正常")
        ], queries: [
            CreditQuery(date: "2026-01-15", institution: "示例二行", reason: "信用卡审批"),
            CreditQuery(date: "2026-01-16", institution: "本人", reason: "本人查询"),
        ])
        let d = CreditReportStats.diff(older: r2, newer: r3)
        precondition(d.newlyOpened.count == 1 && d.newlyClosed.count == 1)
        precondition(d.institutionQueriesAdded == 1, "self query excluded from period delta")
        precondition(d.maxLimitDelta == -20_000 && d.balanceDelta == -7_000, "\(d.maxLimitDelta) \(d.balanceDelta)")

        // Import single JSON via file keeps other periods; import full archive restores all
        let singleURL = tempRoot.appendingPathComponent("single.json")
        try JSONEncoder().encode(r1).write(to: singleURL)
        _ = try migrated.importFile(from: singleURL)
        precondition(migrated.archive.reports.count >= 3, "single import never wipes history")

        let exportURL = tempRoot.appendingPathComponent("all.json")
        try migrated.export(to: exportURL)
        try migrated.deleteReport(id: keptR2.id)
        precondition(!migrated.archive.reports.contains { $0.id == keptR2.id })
        _ = try migrated.importFile(from: exportURL)
        precondition(migrated.archive.reports.contains { $0.id == keptR2.id })

        try migrated.deleteReport(id: keptR2.id)
        for id in migrated.archive.reports.map(\.id) { try migrated.deleteReport(id: id) }
        precondition(migrated.archive.reports.isEmpty && migrated.report.isEmpty)
        r3.notes = "done"
    }

    @MainActor
    private static func checkStore() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("credit-store-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = CreditReportStore(directory: tempRoot, previewMode: false)
        precondition(store.report.isEmpty)

        var sample = CreditReportStats.sampleReport()
        try store.save(sample)
        let fm = FileManager.default
        precondition(fm.fileExists(atPath: store.fileURL.path))
        let perms = try fm.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? NSNumber
        precondition(perms?.intValue == 0o600, "credit file must be 0600")

        sample.notes = "第二次保存触发备份"
        try store.save(sample)
        precondition(store.backupCount() >= 1)
        let reloaded = CreditReportStore(directory: tempRoot, previewMode: false)
        precondition(reloaded.report == sample)
        precondition(reloaded.errorMessage == nil)

        let bytesBeforeBadImport = try Data(contentsOf: store.fileURL)
        let badFile = tempRoot.appendingPathComponent("broken.json")
        try Data("not json".utf8).write(to: badFile)
        do {
            try store.importFile(from: badFile)
            preconditionFailure("corrupted import must throw")
        } catch {
            precondition(store.report == sample)
            let afterBadImport = try Data(contentsOf: store.fileURL)
            precondition(afterBadImport == bytesBeforeBadImport)
        }

        let exportURL = tempRoot.appendingPathComponent("export.json")
        try store.export(to: exportURL)
        let exportPerms = try fm.attributesOfItem(atPath: exportURL.path)[.posixPermissions] as? NSNumber
        precondition(exportPerms?.intValue == 0o600)
        let exportedData = try Data(contentsOf: exportURL)
        let exportedArchive = try JSONDecoder().decode(CreditReportArchive.self, from: exportedData)
        precondition(exportedArchive.reports == [sample])

        let previewStore = CreditReportStore(directory: tempRoot, previewMode: true)
        precondition(previewStore.fileURL.lastPathComponent == "credit-report-demo.json")
        try previewStore.save(sample)
        precondition(previewStore.report == sample)
        precondition(store.report == sample, "preview save must not touch real store")

        for _ in 0..<14 {
            var s = store.report
            s.notes = UUID().uuidString
            try store.save(s)
        }
        precondition(store.backupCount() == 10, "backups should be pruned to latest 10")
    }
}
