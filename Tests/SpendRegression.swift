import Foundation

@MainActor
func checkSpendRegression() throws {
    let december = SpendMonth(year: 2026, month: 12)
    let january = SpendMonth(year: 2027, month: 1)
    let historical = SpendMonth(year: 2026, month: 11)
    let card = Card(name: "示例卡", bank: "农业银行")
    let pulse = Card(name: "Pulse 示例卡", bank: "滙豐銀行")
    var purchase = SpendEntry(cardID: card.id, amount: 2_500, currency: .cny,
                              date: december.date(day: 31), channel: .wechat, paymentStatus: .planned)
    let older = SpendEntry(cardID: card.id, amount: 700, currency: .cny,
                           date: historical.date(day: 1), channel: .wechat)
    var ledger = SpendLedger(entries: [older, purchase])
    func goal(_ id: String, in month: SpendMonth) -> SpendGoal {
        let catalog = SpendCatalog(library: Library(cards: [card, pulse], spending: ledger), month: month)
        return catalog.goals.first { $0.id == id }!
    }

    precondition(ledger.monthsForLedger(including: december).first == historical)
    precondition(goal("abc-online", in: december).progress.value() == 0)
    purchase.date = purchase.suggestedPaymentDate(on: january.date(day: 2, hour: 22))
    purchase.paymentStatus = .paid
    ledger.entries[1] = purchase
    precondition(SpendMonth(purchase.date) == january)
    precondition(SpendMonth.entryDates.contains(older.date) && SpendMonth.entryDates.contains(purchase.date))
    precondition(goal("abc-online", in: december).progress.value() == 0)
    precondition(goal("abc-online", in: january).progress.value() == 2_500)

    let february = SpendMonth(year: 2027, month: 2)
    ledger.enrolled = ["abc-online/2027.02", "abc-draw/2027.02"]
    precondition(goal("abc-online", in: january).enrolled)
    precondition(!goal("abc-online", in: december).enrolled)
    precondition(!goal("abc-draw", in: january).enrolled)
    precondition(goal("abc-draw", in: february).enrolled)
    let annual = goal("abc-online", in: january)
    ledger.setEnrolled(false, for: annual.enrollmentKeys)
    precondition(!goal("abc-online", in: february).enrolled)
    ledger.setEnrolled(true, for: annual.enrollmentKeys)
    precondition(goal("abc-online", in: february).enrolled)
    precondition(ledger.enrolled == ["abc-online/2027.01", "abc-draw/2027.02"])

    ledger.enrolled.insert("hsbc-pulse/2027.02")
    precondition(goal("hsbc-pulse", in: january).enrolled)
    precondition(!goal("hsbc-pulse", in: SpendMonth(year: 2027, month: 7)).enrolled)
    ledger.setEnrolled(false, for: goal("hsbc-pulse", in: january).enrollmentKeys)
    precondition(!goal("hsbc-pulse", in: february).enrolled)
}
