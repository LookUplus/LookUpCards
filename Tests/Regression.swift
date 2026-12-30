import Foundation

@main
struct Regression {
    @MainActor
    static func main() async throws {
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try checkLibrary(at: scratch.appendingPathComponent("test-library.json"))
        try checkAlternativeTargets()
        checkFilteredShare()
        checkReceiptDates()
        try checkSpendRegression()
        try checkReminderRegression()
        try await checkAutomaticReminders(in: scratch)
        try checkMileageRegression()
        try await checkNAS(in: scratch)
        try await BillImportRegression.run(in: scratch)
        MileageCompareRegression.run()
        try CreditReportRegression.run()
        print("通过：搜索与关联卡片、手机复核表单、消费进度、提醒同步、回本测算、NAS 同步和恢复、账单导入解析与撤销、里程对比计算与标准库、个人征信模型与本地存储。")
    }

    static func checkReceiptDates() {
        let monthEnd = "2026-12-31"
        let rows = ["付款成功", "订单时间 2026-12-29", "支付时间", "2026年12月31日 23:59:23", "退款申请时间 2027-01-01"]
        let receipt = PaymentReceipt.parse(rows)
        precondition(receipt.date.map(PaymentReceipt.dateValue) == monthEnd)
        let inline = PaymentReceipt.parse(["交易日期：2026/12/31", "订单日期：2026/12/30"])
        precondition(inline.date.map(PaymentReceipt.dateValue) == monthEnd)
        precondition(PaymentReceipt.parse(rows + ["交易时间 2027-01-01"]).date == nil)
        let unknown = PaymentReceipt.parse(["支付成功", "订单时间", "2026-12-31", "退款日期 2027-01-01"])
        precondition(unknown.date == nil)
        precondition(PaymentReceipt.parse(["付款成功", "2026-12-31 23:59"]).date.map(PaymentReceipt.dateValue) == monthEnd)
        precondition(PaymentReceipt.parse(["交易时间：2026-02-31"]).date == nil)

        let page = ReceiptPage(root: "/inbox/test", cards: [Card(name: "示例卡", bank: "示例银行")])
        func form(_ receipt: PaymentReceipt?, values: [String: String] = [:]) -> String {
            page.form(action: "/test", id: UUID(), receipt: receipt, values: values)
        }
        precondition(form(receipt).contains("type=date value=\"2026-12-31\""))
        precondition(form(unknown).contains("type=date value=\"\"") && form(unknown).contains("、支付日期"))
        precondition(form(unknown, values: ["date": "2027-01-02"]).contains("type=date value=\"2027-01-02\""))
        precondition(form(nil).contains("type=date value=\"\(PaymentReceipt.dateValue(.now))\""))
    }

    @MainActor
    static func checkAlternativeTargets() throws {
        let month = SpendMonth(year: 2027, month: 1)
        let card = Card(name: "精英白金测试卡", bank: "平安银行")
        var library = Library(cards: [card])
        let template = SpendCatalog(library: library, month: month).goals.first { $0.id == "pa-elite" }!
        var rule = template.editableRule
        precondition(rule.minimumPurchase == 38_800 && rule.anyTargetSuffices == true && rule.minimumForCountOnly == true)
        func check(_ amounts: [Int64], ready: Bool, count: Int64) {
            let benefit = Benefit(cardID: card.id, title: "示例自定义", spendingRule: rule)
            library.benefits = [benefit]
            library.spending = SpendLedger(entries: amounts.map {
                SpendEntry(cardID: card.id, amount: $0, currency: .cny, date: month.date(day: 1), channel: .wechat)
            })
            let saved = SpendCatalog(library: library, month: month).goals.first { $0.benefitID == benefit.id }!
            precondition(saved.ready == ready && saved.progress.value("purchases") == count)
        }
        check(Array(repeating: 38_799, count: 5), ready: false, count: 0)
        check(Array(repeating: 38_800, count: 5), ready: true, count: 5)
        check(Array(repeating: 30_000, count: 10), ready: true, count: 0)
        rule = try JSONDecoder().decode(BenefitSpendingRule.self, from: JSONEncoder().encode(rule))
        rule.anyTargetSuffices = nil
        rule.minimumForCountOnly = nil
        check(Array(repeating: 30_000, count: 10), ready: false, count: 0)
        check(Array(repeating: 60_000, count: 5), ready: true, count: 5)
    }

    @MainActor
    static func checkFilteredShare() {
        let month = SpendMonth(year: 2027, month: 1)
        let card = Card(name: "旅行卡", bank: "银行")
        let other = Card(name: "其他卡", bank: "银行")
        let paid = SpendEntry(cardID: card.id, amount: 1234, currency: .cny,
            date: month.date(day: 4), channel: .wechat, memo: "私人说明", recipient: "同行人")
        var planned = paid
        planned.id = UUID()
        planned.amount = 5600
        planned.currency = .hkd
        planned.paymentStatus = .planned
        var excluded = paid
        excluded.cardID = other.id
        excluded.recipient = "其他人"
        let filter = SpendMemoFilter(keyword: "同行人")
        let selection = SpendEntrySelection(entries: [paid, planned, excluded], memo: filter, status: .planned)
        precondition(selection.matching.count == 2 && selection.visible == [planned])
        let report = SpendShareReport(month: month, content: .ledger, entries: selection.visible, cards: [card, other])
        let detail = String(decoding: report.html(includeEntries: true), as: UTF8.self)
        precondition(detail.contains("待刷汇总") && detail.contains("HK$56") && detail.contains("旅行卡"))
        precondition(!detail.contains("已刷汇总") && !detail.contains("其他卡") && !detail.contains("私人说明"))
        precondition(!detail.contains("同行人") && !detail.contains("其他人"))
        let summary = String(decoding: report.html(includeEntries: false), as: UTF8.self)
        precondition(!summary.contains("旅行卡") && !summary.contains("流水明细"))
        let empty = SpendShareReport(month: month, content: .ledger, entries: [], cards: [card])
        precondition(String(decoding: empty.html(includeEntries: true), as: UTF8.self).contains("当前筛选下没有流水"))
    }

    @MainActor
    static func checkLibrary(at url: URL) throws {
        let store = CardLibrary(file: url)
        precondition(store.data.cards.isEmpty && store.data.benefits.isEmpty)
        precondition((store.data.mileageComparison?.plans.count ?? 0) == 0)
        precondition(store.searchIndex.results(for: "示例").cards.isEmpty)
        let card = Card(name: "示例白金卡", bank: "建设银行", network: "Visa", lastFour: "0123")
        let benefit = Benefit(cardID: card.id, title: "接送机预约", category: .travel)
        try store.commit(Library(cards: [card], benefits: [benefit]))
        precondition(store.data.benefits.first?.bank == card.bank)
        let matches = store.searchIndex.results(for: " 建行 ０１２３  ")
        precondition(matches.cards.map(\.id) == [card.id] && matches.benefits.map(\.id) == [benefit.id])
        precondition(store.searchIndex.results(for: "visa 预约").benefits.count == 1)
        precondition(store.searchIndex.results(for: "VISA 预约").cards.isEmpty)
        var edited = card
        edited.bank = "示例新银行"
        try store.commit(Library(cards: [edited], benefits: store.data.benefits))
        precondition(store.searchIndex.results(for: "建行").benefits.isEmpty)
        precondition(CardLibrary(file: url).data.benefits.first?.bank == edited.bank)
        precondition(CardMatching.bank(in: "华夏 Safari｜接送机") == "华夏银行")
        precondition(CardMatching.bank(in: "购买积分包").isEmpty)

        let page = ReceiptPage(root: "/inbox/test", cards: [card])
        let form = page.form(action: "/manual", id: UUID(), receipt: nil,
                             values: ["recipient": "同行人", "merchant": "商户 & 备注"])
        precondition(form.contains("name=recipient value=\"同行人\""))
        precondition(form.contains("name=merchant value=\"商户 &amp; 备注\""))
        let empty = ReceiptPage(root: "/inbox/test", cards: []).form(action: "/manual", id: UUID(), receipt: nil)
        precondition(!empty.contains("type=submit"))
    }
}
