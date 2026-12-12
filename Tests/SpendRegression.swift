import Foundation

@MainActor
func checkSpendRegression() throws {
    try checkWeeklyCutoff()
    let december = SpendMonth(year: 2026, month: 12)
    let january = SpendMonth(year: 2027, month: 1)
    let historical = SpendMonth(year: 2026, month: 11)
    let card = Card(name: "示例卡", bank: "农业银行", network: "unionpay")
    let pulse = Card(name: "Pulse 示例卡", bank: "滙豐銀行")
    let abcVisa = Card(name: "示例全球支付白金", bank: "农业银行", network: "visa")
    let cib = Card(name: "悠逸商旅白金示例", bank: "兴业银行", network: "unionpay")
    let hotel = Card(name: "示例华住会联名", bank: "招商银行")
    let portfolio = [card, pulse, abcVisa, cib, hotel]
    var purchase = SpendEntry(cardID: card.id, amount: 2_500, currency: .cny,
                              date: december.date(day: 31), channel: .wechat, paymentStatus: .planned)
    let older = SpendEntry(cardID: card.id, amount: 700, currency: .cny,
                           date: historical.date(day: 1), channel: .wechat)
    var ledger = SpendLedger(entries: [older, purchase])
    func goal(_ id: String, in month: SpendMonth) -> SpendGoal {
        let catalog = SpendCatalog(library: Library(cards: portfolio, spending: ledger), month: month)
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

    ledger = SpendLedger()
    func add(_ card: Card, _ amount: Int64, channel: SpendChannel = .alipay, scene: SpendScene = .ordinary) {
        ledger.entries.append(SpendEntry(cardID: card.id, amount: amount, currency: .cny,
                                         date: december.date(day: 4), channel: channel, scene: scene))
    }
    add(abcVisa, 2_000_000)
    add(card, 2_000_000, channel: .wechat)
    precondition(goal("abc-pack", in: december).progress.value() == 2_000_000)
    precondition(!goal("abc-pack", in: december).ready)
    ledger.enrolled.insert("abc-pack/2026.12")
    precondition(goal("abc-pack", in: december).ready)
    ledger.enrolled.insert("abc-invite-wechat/2026.12")
    precondition(goal("abc-pack", in: december).progress.value() == 0)
    let wx = goal("abc-invite-wechat", in: december)
    ledger.setCheckpoint(SpendCheckpoint(through: december.date(day: 5), values: ["amount": 1_000_000]), for: wx.progress.key)
    precondition(goal("abc-invite-wechat", in: january).ready)
    for id in ["abc-invite-wechat", "abc-invite-alipay"] { ledger.setHidden(true, goalID: id) }
    func available(_ period: SpendMonth) -> SpendCatalog {
        SpendCatalog(library: Library(cards: portfolio, spending: ledger), month: period)
    }
    let stored = try JSONEncoder().encode(ledger)
    let restored = try JSONDecoder().decode(SpendLedger.self, from: stored)
    precondition(restored.hiddenGoalIDs == ledger.hiddenGoalIDs && restored.manualProgress == ledger.manualProgress)
    precondition(!available(december).goals.contains { $0.id.hasPrefix("abc-invite-") })
    precondition(!available(january).goals.contains { $0.id == "abc-invite-wechat" })
    precondition(available(december).availableGoals.contains { $0.id == "abc-invite-alipay" })
    precondition(goal("abc-pack", in: december).ready)
    for id in ["abc-invite-wechat", "abc-invite-alipay"] { ledger.setHidden(false, goalID: id) }
    precondition(ledger.hiddenGoalIDs == nil && goal("abc-invite-wechat", in: january).ready)
    precondition(goal("abc-invite-alipay", in: december).progress.interval.start == historical.date(day: 23))
    precondition(!goal("hsbc-pulse", in: december).enroll)
    let choice = goal("hsbc-choice", in: january)
    ledger.setCheckpoint(SpendCheckpoint(through: january.date(day: 31), values: ["amount": 10_000_000]), for: choice.progress.key)
    ledger.setEnrolled(true, for: choice.enrollmentKeys)
    precondition(goal("hsbc-choice", in: february).ready)
    precondition(!goal("hsbc-dining", in: february).ready)
    add(hotel, 900_000)
    add(hotel, 100_000, scene: .huazhuOverseas)
    precondition(goal("cmb-huazhu", in: december).unlockedTiers.isEmpty)
    ledger.enrolled.insert("cmb-huazhu/2026.12")
    precondition(goal("cmb-huazhu", in: december).unlockedTiers.count == 3)
    add(hotel, 400_000, scene: .overseas)
    precondition(goal("cmb-huazhu", in: december).unlockedTiers.count == 4)
    for _ in 0..<5 { add(cib, 100_000) }
    precondition(goal("cib-six-draw", in: december).unlockedTiers.isEmpty)
    add(cib, 100_000)
    precondition(goal("cib-six-draw", in: december).ready)
    precondition(goal("cib-six-draw", in: december).unlockedTiers.count == 2)
    let mileageID = "cib-annual-miles-\(cib.id.uuidString.lowercased())"
    let miles = goal(mileageID, in: december)
    let mixed = SpendCheckpoint(through: december.date(day: 5), values: ["balance": 2_000, "redeemed": 8_500, "xiamen": 1_000])
    ledger.setCheckpoint(mixed, for: miles.progress.key)
    precondition(goal(mileageID, in: december).meters[0].value == 100_000)
    precondition(goal(mileageID, in: december).meters[1].value == 98_000)
    precondition(goal(mileageID, in: january).meters[1].value == 0)
}

@MainActor
private func checkWeeklyCutoff() throws {
    let december = SpendMonth(year: 2026, month: 12)
    let january = SpendMonth(year: 2027, month: 1)
    let card = Card(name: "示例卡", bank: "建设银行")
    var ledger = SpendLedger()
    func weekly(_ period: SpendMonth) -> SpendGoalProgress {
        SpendCatalog(library: Library(cards: [card], spending: ledger), month: period)
            .goals.first { $0.id == "ccb-weekly" }!.progress
    }
    func add(_ date: Date, _ cents: Int64) {
        ledger.entries.append(SpendEntry(cardID: card.id, amount: cents, currency: .cny,
                                        date: date, channel: .wechat))
    }
    let key = weekly(december).key
    let cutoff = december.date(day: 16)  // Wednesday, in the second activity week.
    let zero = SpendCheckpoint(through: cutoff, values: ["weeks": 0])
    ledger.setCheckpoint(zero, for: key)
    add(december.date(day: 15), 10_000)
    add(december.date(day: 14), 9_000)
    precondition(weekly(december).value("weeks") == 0)
    add(december.date(day: 17, hour: 18), 1_000)
    precondition(weekly(december).value("weeks") == 1)
    let field = weekly(december).fields[0]
    precondition(!field.weekQualified(through: cutoff))
    precondition(field.weekQualified(through: december.date(day: 17)))

    let previousOnly = SpendCheckpoint(through: cutoff, values: ["weeks": 1], includesCutoffWeek: false)
    ledger.setCheckpoint(previousOnly, for: key)
    precondition(weekly(december).value("weeks") == 2)
    let includesCurrent = SpendCheckpoint(through: cutoff, values: ["weeks": 1], includesCutoffWeek: true)
    ledger.setCheckpoint(includesCurrent, for: key)
    precondition(weekly(december).value("weeks") == 1)

    let oldData = try JSONSerialization.data(withJSONObject: [
        "through": cutoff.timeIntervalSinceReferenceDate, "values": ["weeks": 1]
    ])
    let legacy = try JSONDecoder().decode(SpendCheckpoint.self, from: oldData)
    precondition(legacy.includesCutoffWeek == nil)
    ledger.setCheckpoint(legacy, for: key)
    precondition(weekly(december).value("weeks") == 1)
    let encoded = try JSONEncoder().encode(previousOnly)
    let decoded = try JSONDecoder().decode(SpendCheckpoint.self, from: encoded)
    precondition(decoded == previousOnly)

    add(december.date(day: 31), 8_000)
    add(january.date(day: 1), 8_000)
    add(january.date(day: 3), 4_000)
    let finalWeek = SpendCheckpoint(through: december.date(day: 31), values: ["weeks": 2], includesCutoffWeek: false)
    ledger.setCheckpoint(finalWeek, for: key)
    precondition(weekly(december).value("weeks") == 3)
    precondition(weekly(january).value("weeks") == 0)
    ledger.setCheckpoint(nil, for: key)
    precondition(weekly(december).value("weeks") == 2)
}
