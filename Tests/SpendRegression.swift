import Foundation

@MainActor
func checkSpendRegression() throws {
    try checkWeeklyCutoff()
    try checkCcb2027Rules()
    try checkOther2027RuleSources()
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


@MainActor
private func checkCcb2027Rules() throws {
    let dec = SpendMonth(year: 2026, month: 12)
    let jan = SpendMonth(year: 2027, month: 1)
    let feb = SpendMonth(year: 2027, month: 2)
    let mar = SpendMonth(year: 2027, month: 3)
    let mainCard = Card(name: "示例尊享白金", bank: "建设银行")
    let suppCard = Card(name: "示例尊享白金附属卡", bank: "建设银行")
    let cards = [mainCard, suppCard]
    var ledger = SpendLedger()
    func goal(_ id: String, in m: SpendMonth) -> SpendGoal {
        SpendCatalog(library: Library(cards: cards, spending: ledger), month: m).goals.first { $0.id == id }!
    }
    func allIDs(in m: SpendMonth) -> Set<String> {
        Set(SpendCatalog(library: Library(cards: cards, spending: ledger), month: m).availableGoals.map(\.id))
    }
    func add(_ day: Int, _ cents: Int64, _ ch: SpendChannel, supp: Bool = false, month: Int = 1) {
        ledger.entries.append(SpendEntry(cardID: supp ? suppCard.id : mainCard.id, amount: cents,
                                         currency: .cny, date: (month == 3 ? mar : jan).date(day: day), channel: ch))
    }

    precondition(allIDs(in: dec).contains("ccb-supplement"))
    precondition(goal("ccb-coupon", in: dec).reward.contains("京东专区券"))
    precondition(!allIDs(in: jan).contains("ccb-supplement"))
    precondition(goal("ccb-daily", in: jan).status == .confirmed)
    precondition(goal("ccb-weekly", in: jan).status == .confirmed)
    precondition(goal("ccb-coupon", in: jan).status == .confirmed)
    precondition(goal("ccb-daily", in: feb).status == .provisional)

    let dailyJan = goal("ccb-daily", in: jan)
    let weeklyJan = goal("ccb-weekly", in: jan)
    let monthlyJan = goal("ccb-coupon", in: jan)
    precondition(dailyJan.enrollmentKeys == weeklyJan.enrollmentKeys)
    precondition(dailyJan.enrollmentKeys == monthlyJan.enrollmentKeys)
    ledger.setEnrolled(true, for: monthlyJan.enrollmentKeys)
    precondition(goal("ccb-daily", in: jan).enrolled && goal("ccb-weekly", in: jan).enrolled && goal("ccb-coupon", in: jan).enrolled)
    precondition(goal("ccb-pack", in: jan).enrollmentKeys != dailyJan.enrollmentKeys)

    // Non-seven channels count toward shiguang after Jan 2027, but never toward the 5x pack.
    add(5, 1_600, .unionPay)              // 1/5 Tue: main card via UnionPay
    add(5, 5_000, .cardPresent, supp: true) // supplementary physical card same day merges, daily cap once
    add(5, 9_900, .unknown)               // unconfirmed channel excluded from automatic stats
    precondition(goal("ccb-daily", in: jan).progress.value("purchases") == 1)
    precondition(goal("ccb-weekly", in: jan).progress.value("weeks") == 0)
    precondition(goal("ccb-coupon", in: jan).progress.value() == 6_600)
    precondition(goal("ccb-pack", in: jan).progress.value() == 0)
    // Week 1 (1/4-1/10): add a third purchase >=16 on another day so week total >= 200 and count >= 3.
    add(7, 20_000, .applePay)
    precondition(goal("ccb-weekly", in: jan).progress.value("weeks") == 1)
    precondition(goal("ccb-coupon", in: jan).progress.value("purchases") == 3)
    precondition(goal("ccb-coupon", in: jan).progress.value() == 26_600)

    // 1/1-1/3 are outside January's four weekly periods but count toward monthly.
    add(1, 3_000, .wechat)
    add(3, 30_000, .wechat)
    precondition(goal("ccb-weekly", in: jan).progress.value("weeks") == 1)
    precondition(goal("ccb-coupon", in: jan).progress.value() == 59_600)

    // 1/16 is both Saturday and 16th: counts once as bonus day; monthly tiers require both 3 purchases and 5,000 yuan.
    precondition(goal("ccb-daily", in: jan).meters.last?.target == 7)
    add(16, 500_000, .unionPay)
    precondition(goal("ccb-daily", in: jan).progress.value("bonusDays") == 1)
    precondition(goal("ccb-coupon", in: jan).unlockedTiers == ["10,000 龙积分"])

    // Exact 5,000 / 3-purchase boundary checks on a clean ledger.
    var edgeLedger = SpendLedger()
    func edgeMonthly() -> SpendGoal {
        SpendCatalog(library: Library(cards: cards, spending: edgeLedger), month: jan).goals.first { $0.id == "ccb-coupon" }!
    }
    edgeLedger.entries.append(SpendEntry(cardID: mainCard.id, amount: 500_000, currency: .cny, date: jan.date(day: 4), channel: .wechat))
    precondition(edgeMonthly().unlockedTiers.isEmpty)
    edgeLedger.entries.append(SpendEntry(cardID: mainCard.id, amount: 100_000, currency: .cny, date: jan.date(day: 8), channel: .wechat))
    precondition(edgeMonthly().unlockedTiers.isEmpty) // only 2 purchases though >= 5,000 yuan
    edgeLedger.entries.append(SpendEntry(cardID: mainCard.id, amount: 1, currency: .cny, date: jan.date(day: 9), channel: .wechat))
    precondition(edgeMonthly().progress.value("purchases") == 3 && edgeMonthly().unlockedTiers == ["10,000 龙积分"])

    // March 2027: Mondays are 3/1, 3/8, 3/15, 3/22, 3/29; 3/29-4/4 ends outside March so March has 4 activity weeks.
    let weeklyMar = goal("ccb-weekly", in: mar)
    precondition(weeklyMar.progress.fields[0].id == "weeks")
    precondition(weeklyMar.meters.first?.target == 4)
    add(29, 100_000, .wechat, month: 3)
    add(30, 100_000, .wechat, month: 3)
    add(31, 100_000, .wechat, month: 3)
    precondition(goal("ccb-weekly", in: mar).progress.value("weeks") == 0)
    add(22, 100_000, .wechat, month: 3)
    add(23, 100_000, .wechat, month: 3)
    add(24, 100_000, .wechat, month: 3)
    precondition(goal("ccb-weekly", in: mar).progress.value("weeks") == 1)
}


@MainActor
private func checkOther2027RuleSources() throws {
    let dec = SpendMonth(year: 2026, month: 12)
    let jan = SpendMonth(year: 2027, month: 1)
    let cards = [
        Card(name: "示例农行银联", bank: "农业银行", network: "unionpay"),
        Card(name: "示例臻萃白金", bank: "广发银行"),
        Card(name: "示例平安精英白金", bank: "平安银行"),
        Card(name: "Pulse 示例", bank: "滙豐銀行"),
        Card(name: "示例中信卡", bank: "中信银行"),
        Card(name: "示例兴业卡", bank: "兴业银行"),
    ]
    let library = Library(cards: cards)
    func goal(_ id: String, in m: SpendMonth) -> SpendGoal {
        let g = SpendCatalog(library: library, month: m).goals.first { $0.id == id }
        precondition(g != nil, "Missing goal \(id) in \(m)")
        return g!
    }
    precondition(goal("abc-online", in: jan).source?.absoluteString.contains("xsxfjflj20261224.htm") == true)
    precondition(goal("abc-online", in: dec).source?.absoluteString.contains("kjzf20251230.htm") == true)
    precondition(goal("abc-pack", in: jan).source?.absoluteString.contains("dqdwbjfyb20261228.htm") == true)
    precondition(goal("cgb-tea", in: jan).source?.absoluteString.contains("Info/27235518") == true)
    precondition(!goal("pa-pack", in: jan).rule.contains("2026/12/30"))
    precondition(goal("pa-pack", in: jan).rule.contains("30 天"))
    precondition(goal("hsbc-pulse", in: jan).reward.contains("2027 新期待核"))
    precondition(goal("hsbc-pulse", in: dec).reward.contains("2026 下半年"))
    precondition(goal("cib-six-draw", in: jan).status == .check)
    precondition(goal("cib-six-draw", in: dec).status == .confirmed)
}
