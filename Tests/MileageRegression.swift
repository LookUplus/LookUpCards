import Foundation

@MainActor
func checkMileageRegression() throws {
    var plan = MileagePlan(title: "合成测算", annualFee: .init(method: .spend, cash: 80, spend: 3_000))
    plan.redemption.isEnabled = false

    let oldArchive = try JSONEncoder().encode(plan)
    let restored = try JSONDecoder().decode(MileagePlan.self, from: oldArchive)
    precondition(restored == plan && !restored.companion.enabled, "Old archives use one fee")

    plan.companion = .init(enabled: true, fee: .init(method: .spend, cash: 120, spend: 3_000),
                           separateQualifyingSpend: 3_000)
    let firstThreshold = plan.estimate(at: 3_000)
    precondition(firstThreshold.companionSpend == 3_000 && firstThreshold.primarySpend == 0)
    precondition(firstThreshold.annualFee == 80 && firstThreshold.points == 0)
    precondition(plan.estimate(at: 5_999.99).annualFee == 80, "Two independent waivers require separate spend")
    let both = plan.estimate(at: 6_000)
    precondition(both.annualFee == 0 && both.points == 3_000)
    precondition(MileageAnalysis(plan: plan, maximum: 8_000).firstBreakEven == 6_000)
    plan.companion.sharesQualifyingSpend = true
    precondition(plan.estimate(at: 3_000).points == 3_000)
    precondition(MileageAnalysis(plan: plan, maximum: 8_000).firstBreakEven == 3_000)

    plan.annualFee = .init(method: .points, cash: 80, points: 500, copay: 5)
    plan.companion.fee = .init(method: .points, cash: 120, points: 200)
    plan.redemption = .init(pointsPerMile: 10)
    let partial = plan.estimate(at: 600)
    precondition(partial.feePoints == 500 && partial.baseMiles == 10)
    precondition(partial.primaryFee == 5 && partial.companionFee == 120)
    let complete = plan.estimate(at: 700)
    precondition(complete.feePoints == 700 && complete.baseMiles == 0 && complete.annualFee == 5)
    let saved = try JSONDecoder().decode(MileagePlan.self, from: JSONEncoder().encode(plan))
    precondition(saved == plan, "Both fee rules survive saving and reopening")

    var hotel = MileageHotelReward(enabled: true, monthlyTotal: 1_000, monthlyDesignated: 200,
        baseMonthlyPoints: 7, tiers: [.init(spend: 100, points: 5), .init(spend: 200, points: 9)])
    let legacyHotel = try JSONDecoder().decode(MileageHotelReward.self, from: JSONEncoder().encode(hotel))
    precondition(legacyHotel.points(at: 11_999) == 0 && legacyHotel.points(at: 12_000) == 16)
    hotel.designatedEarnsIndependently = true
    hotel.overseas = .init(minimum: 300, expectedSpend: 350, points: 4)
    precondition(hotel.points(at: 1_199) == 0 && hotel.points(at: 1_200) == 5)
    precondition(hotel.points(at: 2_400) == 9 && hotel.points(at: 11_999) == 9)
    precondition(hotel.points(at: 12_000) == 20, "Only the highest designated tier adds to the other two rewards")
    precondition(Set(hotel.boundaries) == [1_200, 2_400, 12_000])
    hotel.overseas.expectedSpend = 299
    precondition(hotel.points(at: 12_000) == 16, "Total spend alone cannot unlock the overseas reward")
    var limited = MileagePlan(title: "短期合成方案",
        annualFee: .init(method: .spend, cash: 30, spend: 800, qualifyingMonthCount: 8))
    limited.redemption.isEnabled = false
    precondition(limited.estimate(at: 1_199).annualFee == 30 && limited.estimate(at: 1_200).annualFee == 0)
    precondition(MileageAnalysis(plan: limited, maximum: 1_500).firstBreakEven == 1_200)
    limited.annualFee.qualifyingMonthCount = nil
    precondition(limited.estimate(at: 800).annualFee == 0, "An older fee covers a full year")
    limited.perks = [.init(kind: .lounge, name: "指定网点", uses: 6, valuePerUse: 10,
                            qualifyingSpend: 200, usageLimit: 4, copay: 3, includedInEstimate: false)]
    precondition(limited.perks[0].title == "指定网点")
    precondition(limited.estimate(at: 1_000).perksValue == 0 && limited.estimate(at: 1_000).perksCost == 0)
    limited.perks[0].includedInEstimate = nil
    precondition(limited.estimate(at: 1_000).perksValue == 40 && limited.estimate(at: 1_000).perksCost == 12)
    limited.perks[0].monthlySpendMinimum = 100
    limited.perks[0].monthlyPurchases = .init(count: 3, minimum: 20, expectedCount: 2)
    precondition(limited.estimate(at: 1_199).perksValue == 0)
    limited.perks[0].monthlyPurchases.expectedCount = 3
    precondition(limited.estimate(at: 719).perksValue == 0 && limited.estimate(at: 720).perksValue == 40,
                 "The count route requires enough qualifying purchases and enough spend to cover them")

    limited.earning = .init(basePointsPerYuan: 1, bonusTiers: [.init(through: 0, pointsPerYuan: 2)],
                            bonusMonthlyLimit: 60)
    precondition(limited.points(at: 120) == 360, "Missing birthday rule keeps all twelve ordinary months")
    limited.earning.birthdayRate = 4
    precondition(limited.points(at: 120) == 380, "Birthday replaces one month of ordinary bonuses")
    precondition(limited.points(at: 240) == 740 && limited.boundaries(through: 500).contains(180),
                 "The birthday month uses the same monthly reward ceiling")
    limited.hotel = hotel
    let roundTrip = try JSONDecoder().decode(MileagePlan.self, from: JSONEncoder().encode(limited))
    precondition(roundTrip == limited, "Edited compound rules survive saving and reopening")
}
