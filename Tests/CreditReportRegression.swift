import Foundation

enum CreditReportRegression {
    @MainActor
    static func run() throws {
        precondition(WorkspacePage.overview.title == "权益总览")
        precondition(WorkspacePage.mileage.title == "里程测算")
        precondition(WorkspacePage.creditReport.title == "个人征信")
        precondition(WorkspacePage.overview != WorkspacePage.benefits)
        precondition(WorkspacePage.mileage != WorkspacePage.mileageCompare)
        checkBankSummaries()
        checkQueryWindows()
        checkHelpers()
        try checkStore()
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
        let exportedDecoded = try JSONDecoder().decode(CreditReport.self, from: exportedData)
        precondition(exportedDecoded == sample)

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
