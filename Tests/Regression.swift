import Foundation

@main
struct Regression {
    @MainActor
    static func main() throws {
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try checkLibrary(at: scratch.appendingPathComponent("test-library.json"))
        try checkSpendRegression()
        try checkReminderRegression()
        try checkMileageRegression()
        print("通过：搜索与关联卡片、手机复核表单、消费进度、提醒同步、回本测算。")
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
