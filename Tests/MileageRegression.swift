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
}
