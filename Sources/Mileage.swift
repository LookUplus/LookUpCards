import Foundation

struct MileageComparison: Codable, Equatable {
    var annualSpend: Double = 120_000
    var maximumSpend: Double = 600_000
    var plans: [MileagePlan] = []
}

struct MileageAnnualFee: Codable, Equatable {
    enum Method: String, CaseIterable, Codable, Identifiable {
        case fixed = "刚性年费"
        case spend = "消费金额达标"
        case points = "积分抵扣"
        case purchases = "消费笔数达标"

        var id: Self { self }
    }

    var method = Method.fixed
    var cash: Double = 0
    var spend: Double = 0
    var points: Double = 0
    var copay: Double = 0
    var purchaseTarget = 0
    var expectedPurchases = 0

    var qualifyingMonthCount: Int?
    var qualifyingMonths: Int {
        get { qualifyingMonthCount ?? 12 }
        set { qualifyingMonthCount = newValue }
    }
    var annualizedSpendThreshold: Double { spend * 12 / Double(qualifyingMonths) }

    func charge(spend annualSpend: Double, points earned: Double) -> (cash: Double, points: Double) {
        switch method {
        case .fixed:
            (cash, 0)
        case .spend:
            (annualSpend >= annualizedSpendThreshold ? 0 : cash, 0)
        case .points:
            earned + 0.000_000_1 >= points ? (copay, points) : (cash, 0)
        case .purchases:
            (expectedPurchases >= purchaseTarget ? 0 : cash, 0)
        }
    }

    var problem: String? {
        guard MileageInput.amount.contains(cash) else { return "请填写有效的年费金额。" }
        switch method {
        case .spend where !MileageInput.amount.contains(spend) || spend <= 0 || !(1...12).contains(qualifyingMonths):
            return "请填写大于零的免年费消费金额，统计期为 1 至 12 个月。"
        case .points where !MileageInput.points.contains(points) || points <= 0 || !MileageInput.amount.contains(copay) || copay > cash:
            return "请填写抵扣所需积分，兑换时补付的金额不能超过原年费。"
        case .purchases where purchaseTarget <= 0 || expectedPurchases < 0:
            return "请核对年费达标笔数和预计消费笔数。"
        default:
            return nil
        }
    }
}

struct MileageCompanionFee: Codable, Equatable {
    var enabled = false
    var fee = MileageAnnualFee()
    var sharesQualifyingSpend = false
    var separateQualifyingSpend: Double = 0

    var allocatedBudget: Double {
        enabled && fee.method == .spend && !sharesQualifyingSpend ? separateQualifyingSpend : 0
    }

    var problem: String? {
        guard enabled else { return nil }
        if fee.method == .spend, !sharesQualifyingSpend, !MileageInput.amount.contains(separateQualifyingSpend) {
            return "请核对第二张卡的预计合格消费。"
        }
        return fee.problem.map { "第二张卡：" + $0 }
    }
}

struct MileageBonusTier: Identifiable, Codable, Equatable {
    var id = UUID()
    var through: Double = 0
    var pointsPerYuan: Double = 0
}

struct MileageEarning: Codable, Equatable {
    var basePointsPerYuan: Double = 1
    var bonusTiers: [MileageBonusTier] = []
    var bonusMonthlyLimit: Double = 0

    // Optional so older plans keep twelve ordinary months.
    var birthdayExtraPointsPerYuan: Double?

    var birthdayRate: Double {
        get { birthdayExtraPointsPerYuan ?? 0 }
        set { birthdayExtraPointsPerYuan = newValue > 0 ? newValue : nil }
    }

    func annualBonus(monthlySpend: Double) -> Double {
        let ordinary = monthlyBonus(for: monthlySpend)
        guard birthdayRate > 0 else { return 12 * ordinary }
        let birthday = monthlySpend * birthdayRate
        return 11 * ordinary + (bonusMonthlyLimit > 0 ? min(birthday, bonusMonthlyLimit) : birthday)
    }

    func monthlyBonus(for spend: Double) -> Double {
        var points: Double = 0
        var lower: Double = 0
        for tier in bonusTiers {
            let upper = tier.through == 0 ? spend : min(spend, tier.through)
            points += max(0, upper - lower) * tier.pointsPerYuan
            if tier.through == 0 || upper == spend { break }
            lower = upper
        }
        return bonusMonthlyLimit == 0 ? points : min(points, bonusMonthlyLimit)
    }

    var monthlyBoundaries: [Double] {
        var boundaries = bonusTiers.map(\.through).filter { $0 > 0 }
        if bonusMonthlyLimit > 0 {
            if birthdayRate > 0 { boundaries.append(bonusMonthlyLimit / birthdayRate) }
            var lower: Double = 0
            var points: Double = 0
            for tier in bonusTiers {
                let next = tier.through == 0 ? .infinity : points + (tier.through - lower) * tier.pointsPerYuan
                if next >= bonusMonthlyLimit && tier.pointsPerYuan > 0 {
                    boundaries.append(lower + (bonusMonthlyLimit - points) / tier.pointsPerYuan)
                    break
                }
                if tier.through == 0 { break }
                lower = tier.through
                points = next
            }
        }
        return boundaries
    }

    var problem: String? {
        guard MileageInput.rate.contains(basePointsPerYuan), MileageInput.rate.contains(birthdayRate), MileageInput.points.contains(bonusMonthlyLimit),
              bonusTiers.allSatisfy({ MileageInput.amount.contains($0.through) && MileageInput.rate.contains($0.pointsPerYuan) })
        else { return "请核对基础发分、奖励倍数和月度奖励上限。" }
        let finiteEnds = bonusTiers.map(\.through).filter { $0 > 0 }
        guard zip(finiteEnds, finiteEnds.dropFirst()).allSatisfy({ $0.0 < $0.1 }),
              bonusTiers.dropLast().allSatisfy({ $0.through > 0 })
        else { return "月消费分档必须从小到大排列，只有最后一档可以不限金额。" }
        return nil
    }
}

struct MileagePointsPackage: Codable, Equatable {
    enum Billing: String, CaseIterable, Codable, Identifiable {
        case monthly = "按月购买"
        case once = "一次付费"
        var id: Self { self }
    }

    var enabled = false
    var billing = Billing.monthly
    var price: Double = 0
    var months = 12
    var eligiblePercent: Double = 100
    var extraPointsPerYuan: Double = 0
    var monthlyLimit: Double = 0

    var annualCost: Double { enabled ? price * (billing == .monthly ? Double(months) : 1) : 0 }
    private var rate: Double { extraPointsPerYuan * eligiblePercent / 100 }

    func annualPoints(monthlySpend: Double) -> Double {
        guard enabled else { return 0 }
        let monthly = monthlySpend * rate
        return Double(months) * (monthlyLimit == 0 ? monthly : min(monthly, monthlyLimit))
    }

    var capMonthlySpend: Double? {
        enabled && monthlyLimit > 0 && rate > 0 ? monthlyLimit / rate : nil
    }

    var problem: String? {
        guard enabled else { return nil }
        guard MileageInput.amount.contains(price), (1...12).contains(months), (0...100).contains(eligiblePercent),
              MileageInput.rate.contains(extraPointsPerYuan), MileageInput.points.contains(monthlyLimit)
        else { return "请核对积分包的价格、生效月数、合格渠道占比和发分规则。" }
        return nil
    }
}

struct MileagePromotion: Codable, Equatable {
    var enabled = false
    var percent: Double = 0
    var eligibleShare: Double = 100
    var limit: Double = 0

    private var rate: Double { enabled ? percent * eligibleShare / 10_000 : 0 }
    var baseAtCap: Double? { rate > 0 && limit > 0 ? limit / rate : nil }
    func bonus(on miles: Double) -> Double { limit > 0 ? min(miles * rate, limit) : miles * rate }

    var isValid: Bool {
        !enabled || (MileageInput.rate.contains(percent) && (0...100).contains(eligibleShare) && MileageInput.points.contains(limit))
    }
}

struct MileageHotelTier: Identifiable, Codable, Equatable {
    var id = UUID()
    var spend: Double = 0
    var points: Double = 0
}

struct MileageOverseasReward: Codable, Equatable {
    var minimum: Double = 0
    var expectedSpend: Double = 0
    var points: Double = 0
}

struct MileageHotelReward: Codable, Equatable {
    var enabled = false
    var name = "酒店积分"
    var monthlyTotal: Double = 0
    var monthlyDesignated: Double = 0
    var activeMonths = 1
    var valuePerThousand: Double = 0
    var baseMonthlyPoints: Double = 0
    var tiers: [MileageHotelTier] = []

    var independentDesignatedReward: Bool?
    var overseasSettings: MileageOverseasReward?

    var designatedEarnsIndependently: Bool {
        get { independentDesignatedReward ?? false }
        set { independentDesignatedReward = newValue }
    }

    var overseas: MileageOverseasReward {
        get { overseasSettings ?? MileageOverseasReward() }
        set { overseasSettings = newValue }
    }

    func points(at annualSpend: Double) -> Double {
        guard enabled else { return 0 }
        let monthly = annualSpend / 12
        let qualifiesTotal = monthly >= monthlyTotal
        let designated = min(monthlyDesignated, monthly)
        var points = qualifiesTotal ? baseMonthlyPoints : 0
        if qualifiesTotal || designatedEarnsIndependently {
            points += tiers.filter { designated >= $0.spend }.max(by: { $0.spend < $1.spend })?.points ?? 0
        }
        if qualifiesTotal, overseas.minimum > 0, min(monthly, overseas.expectedSpend) >= overseas.minimum {
            points += overseas.points
        }
        return points * Double(activeMonths)
    }

    var boundaries: [Double] {
        guard enabled else { return [] }
        let tierMinimum = designatedEarnsIndependently ? 0 : monthlyTotal
        var monthly = [monthlyTotal] + tiers.filter { $0.spend <= monthlyDesignated }.map { max(tierMinimum, $0.spend) }
        if overseas.minimum > 0, overseas.expectedSpend >= overseas.minimum {
            monthly.append(max(monthlyTotal, overseas.minimum))
        }
        return monthly.map { $0 * 12 }
    }

    var problem: String? {
        guard enabled else { return nil }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              [monthlyTotal, monthlyDesignated, valuePerThousand, overseas.minimum, overseas.expectedSpend].allSatisfy(MileageInput.amount.contains),
              MileageInput.points.contains(overseas.points),
              (1...12).contains(activeMonths), MileageInput.points.contains(baseMonthlyPoints),
              tiers.allSatisfy({ $0.spend > 0 && MileageInput.amount.contains($0.spend) && MileageInput.points.contains($0.points) }),
              Set(tiers.map(\.spend)).count == tiers.count
        else { return "请核对酒店积分奖励的名称、门槛、估值和有效月数。各档的指定消费门槛须不同。" }
        return nil
    }
}

struct MileageRedemption: Codable, Equatable {
    enum ThresholdUnit: String, CaseIterable, Codable, Identifiable {
        case miles = "里程"
        case points = "积分"
        var id: Self { self }
    }

    var tiered = false
    var pointsPerMile: Double = 50
    var firstLimit: Double = 10_000
    var thresholdUnit = ThresholdUnit.miles
    var laterPointsPerMile: Double = 0
    var annualMileLimit: Double = 0
    var step: Int = 0
    var enabled: Bool?
    var platform: String?
    var promotionSettings: MileagePromotion?

    var promotion: MileagePromotion {
        get { promotionSettings ?? MileagePromotion() }
        set { promotionSettings = newValue }
    }

    var isEnabled: Bool {
        get { enabled ?? true }
        set { enabled = newValue }
    }

    private var firstPoints: Double {
        thresholdUnit == .points ? firstLimit : firstLimit * pointsPerMile
    }

    func potentialMiles(from points: Double) -> Double {
        guard isEnabled else { return 0 }
        let first = tiered ? min(points, firstPoints) : points
        let later = tiered && laterPointsPerMile > 0 ? max(0, points - first) / laterPointsPerMile : 0
        let miles = first / pointsPerMile + later
        return annualMileLimit > 0 ? min(miles, annualMileLimit) : miles
    }

    func usableMiles(_ miles: Double) -> Double {
        guard step > 0 else { return miles }
        let unit = Double(step)
        return floor((miles + 0.000_000_1) / unit) * unit
    }

    var pointsBoundaries: [Double] {
        guard isEnabled else { return [] }
        var values = tiered ? [firstPoints] : []
        if annualMileLimit > 0 {
            let firstMiles = tiered ? firstPoints / pointsPerMile : .infinity
            if annualMileLimit <= firstMiles {
                values.append(annualMileLimit * pointsPerMile)
            } else if laterPointsPerMile > 0 {
                values.append(firstPoints + (annualMileLimit - firstMiles) * laterPointsPerMile)
            }
        }
        if step == 0, let cap = promotion.baseAtCap {
            let firstMiles = firstPoints / pointsPerMile
            if !tiered || cap <= firstMiles {
                values.append(cap * pointsPerMile)
            } else if laterPointsPerMile > 0 {
                values.append(firstPoints + (cap - firstMiles) * laterPointsPerMile)
            }
        }
        return values
    }

    var problem: String? {
        guard isEnabled else { return nil }
        guard promotion.isValid else { return "请核对兑换加赠比例、参与比例和加赠上限。" }
        guard MileageInput.ratio.contains(pointsPerMile), MileageInput.points.contains(annualMileLimit),
              (0...1_000_000).contains(step)
        else { return "请填写大于零的兑换比例，并核对兑换上限和起兑单位。" }
        if tiered && (!MileageInput.points.contains(firstLimit) || firstLimit <= 0 ||
                      !(laterPointsPerMile == 0 || MileageInput.ratio.contains(laterPointsPerMile))) {
            return "请核对首档的上限和后续兑换比例。"
        }
        return nil
    }
}

enum MileagePerkKind: String, CaseIterable, Codable, Identifiable {
    case transfer = "接送机"
    case lounge = "贵宾厅（航站楼内）"
    case terminal = "贵宾楼（独立于航站楼）"
    case delayInsurance = "航班延误保障"
    case custom = "其他权益"

    var id: Self { self }
    var icon: String {
        switch self {
        case .transfer: "car.side"
        case .lounge: "chair.lounge"
        case .terminal: "building.2"
        case .delayInsurance: "clock.badge.checkmark"
        case .custom: "gift"
        }
    }
}

struct MileageMonthlyPurchases: Codable, Equatable {
    var count = 0
    var minimum: Double = 0
    var expectedCount = 0

    var isValid: Bool {
        (0...10_000).contains(count) && (0...10_000).contains(expectedCount)
            && MileageInput.amount.contains(minimum) && (count == 0 || minimum > 0)
    }
}

struct MileagePerk: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: MileagePerkKind
    var name = ""
    var uses = 1
    var valuePerUse: Double = 0
    var qualifyingSpend: Double = 0
    var monthlySpendMinimum: Double?
    var usageLimit: Int?
    var copay: Double?

    var includedInEstimate: Bool?
    var alternativeMonthlyPurchases: MileageMonthlyPurchases?
    var monthlyPurchases: MileageMonthlyPurchases {
        get { alternativeMonthlyPurchases ?? MileageMonthlyPurchases() }
        set { alternativeMonthlyPurchases = newValue }
    }
    var isIncluded: Bool {
        get { includedInEstimate ?? true }
        set { includedInEstimate = newValue }
    }

    var title: String { name.isEmpty ? kind.rawValue : name }
    var spendThreshold: Double {
        let purchases = monthlyPurchases
        var monthly = monthlySpendMinimum ?? 0
        if purchases.count > 0 {
            let purchaseSpend = purchases.expectedCount >= purchases.count ? Double(purchases.count) * purchases.minimum : .infinity
            monthly = monthly > 0 ? min(monthly, purchaseSpend) : purchaseSpend
        }
        return max(qualifyingSpend, monthly * 12)
    }
    private var countedUses: Double {
        guard let usageLimit, usageLimit > 0 else { return Double(uses) }
        return Double(min(uses, usageLimit))
    }
    var value: Double { kind == .delayInsurance ? valuePerUse : countedUses * valuePerUse }
    var cost: Double { kind == .delayInsurance ? 0 : countedUses * (copay ?? 0) }
}

struct MileageRuleSource: Codable, Equatable, Identifiable {
    var title: String
    var url: URL
    var id: URL { url }
}

struct MileagePlan: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var earningCardID: UUID?
    var redemptionCardID: UUID?
    var bank = ""
    var annualFee = MileageAnnualFee()
    var earning = MileageEarning()
    var package = MileagePointsPackage()
    var redemption = MileageRedemption()
    var valuePerTenThousand: Double = 600
    var paymentFeePercent: Double = 0
    var perks: [MileagePerk] = []
    var notes = ""
    var sources: [MileageRuleSource] = []
    var hotelSettings: MileageHotelReward?
    var companionSettings: MileageCompanionFee?

    var companion: MileageCompanionFee {
        get { companionSettings ?? MileageCompanionFee() }
        set { companionSettings = newValue }
    }

    var hotel: MileageHotelReward {
        get { hotelSettings ?? MileageHotelReward() }
        set { hotelSettings = newValue }
    }

    var problem: String? {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "请填写方案名称。" }
        guard !redemption.isEnabled || MileageInput.amount.contains(valuePerTenThousand),
              (0...100).contains(paymentFeePercent)
        else { return "请核对每万里程价值和手续费比例。" }
        if let problem = annualFee.problem ?? companion.problem { return problem }
        if let problem = earning.problem ?? package.problem ?? redemption.problem ?? hotel.problem { return problem }
        if perks.contains(where: { !(0...10_000).contains($0.uses) || !MileageInput.amount.contains($0.valuePerUse)
            || !MileageInput.amount.contains($0.qualifyingSpend) || !MileageInput.amount.contains($0.monthlySpendMinimum ?? 0)
            || !MileageInput.amount.contains($0.copay ?? 0) || !(0...10_000).contains($0.usageLimit ?? 0) || !$0.monthlyPurchases.isValid }) {
            return "请核对权益次数、估值、自付金额和达标门槛。"
        }
        return nil
    }

    func points(at spend: Double) -> Double {
        let primarySpend = max(0, spend - companion.allocatedBudget)
        let monthlySpend = primarySpend / 12
        return primarySpend * earning.basePointsPerYuan + earning.annualBonus(monthlySpend: monthlySpend)
            + package.annualPoints(monthlySpend: monthlySpend)
    }

    func estimate(at spend: Double) -> MileageEstimate {
        let second = companion
        let allocated = min(spend, second.allocatedBudget)
        let primarySpend = spend - allocated
        let earned = points(at: spend)
        let fee = annualFee.charge(spend: primarySpend, points: earned)
        let availablePoints = max(0, earned - fee.points)
        let secondCharge = second.enabled ? second.fee.charge(
            spend: second.sharesQualifyingSpend ? spend : allocated, points: availablePoints
        ) : (cash: 0, points: 0)
        let rawMiles = redemption.potentialMiles(from: max(0, availablePoints - secondCharge.points))
        let miles = redemption.usableMiles(rawMiles)
        let bonus = redemption.promotion.bonus(on: miles)
        let hotelPoints = hotel.points(at: primarySpend)
        let unlocked = perks.filter { $0.isIncluded && primarySpend >= $0.spendThreshold }
        return MileageEstimate(spend: spend, primarySpend: primarySpend, companionSpend: allocated, points: earned, feePoints: fee.points + secondCharge.points, rawMiles: rawMiles, baseMiles: miles,
                               bonusMiles: bonus, mileageValue: (miles + bonus) * valuePerTenThousand / 10_000,
                               hotelPoints: hotelPoints, hotelValue: hotelPoints * hotel.valuePerThousand / 1_000,
                               perksValue: unlocked.reduce(0) { $0 + $1.value }, perksCost: unlocked.reduce(0) { $0 + $1.cost },
                               primaryFee: fee.cash, companionFee: secondCharge.cash, packageCost: package.annualCost, paymentFee: spend * paymentFeePercent / 100)
    }

    func boundaries(through maximum: Double) -> [Double] {
        let second = companion
        let allocation = second.allocatedBudget
        var earningEnds = earning.monthlyBoundaries.map { allocation + $0 * 12 }
        earningEnds.append(allocation)
        if let cap = package.capMonthlySpend { earningEnds.append(allocation + cap * 12) }
        let earningSpans = Set(earningEnds.filter { $0 > 0 && $0 < maximum } + [0, maximum]).sorted()
        var amounts = earningSpans + (perks.filter(\.isIncluded).map(\.spendThreshold) + hotel.boundaries).map { allocation + $0 }
        if annualFee.method == .spend { amounts.append(allocation + annualFee.annualizedSpendThreshold) }
        if second.enabled && second.fee.method == .spend &&
            (second.sharesQualifyingSpend || allocation >= second.fee.annualizedSpendThreshold) {
            amounts.append(second.fee.annualizedSpendThreshold)
        }
        // Each fee may consume points before redemption. Include the original thresholds
        // and their offsets for every possible combination of qualifying fee waivers.
        var pointThresholds = redemption.pointsBoundaries
        let fees = second.enabled ? [annualFee, second.fee] : [annualFee]
        for fee in fees where fee.method == .points {
            pointThresholds += [fee.points] + pointThresholds.map { $0 + fee.points }
        }
        for threshold in pointThresholds {
            for (lo, hi) in zip(earningSpans, earningSpans.dropFirst()) {
                let lowerPoints = points(at: lo)
                let upperPoints = points(at: hi)
                guard lowerPoints < threshold, threshold <= upperPoints else { continue }
                amounts.append(lo + (threshold - lowerPoints) / (upperPoints - lowerPoints) * (hi - lo))
                break
            }
        }
        return Set(amounts.filter { $0 >= 0 && $0 <= maximum }).sorted()
    }
}

enum MileageInput {
    static let amount: ClosedRange<Double> = 0...100_000_000
    static let points: ClosedRange<Double> = 0...1_000_000_000_000
    static let rate: ClosedRange<Double> = 0...1_000
    static let ratio: ClosedRange<Double> = 0.01...1_000_000
}

struct MileageEstimate {
    let spend: Double
    let primarySpend: Double
    let companionSpend: Double
    let points: Double
    let feePoints: Double
    let rawMiles: Double
    let baseMiles: Double
    let bonusMiles: Double
    let mileageValue: Double
    let hotelPoints: Double
    let hotelValue: Double
    let perksValue: Double
    let perksCost: Double
    let primaryFee: Double
    let companionFee: Double
    var annualFee: Double { primaryFee + companionFee }
    let packageCost: Double
    let paymentFee: Double

    var miles: Double { baseMiles + bonusMiles }
    var cost: Double { annualFee + packageCost + paymentFee + perksCost }
    var net: Double { mileageValue + hotelValue + perksValue - cost }
}

struct MileageAnalysis {
    private static let tolerance = 0.000_001
    private(set) var firstBreakEven: Double?
    private(set) var lastBreakEven: Double?
    private(set) var best: MileageEstimate
    let boundaries: [Double]

    init(plan: MileagePlan, maximum: Double) {
        boundaries = plan.boundaries(through: maximum)
        best = plan.estimate(at: 0)
        // Fee waivers and benefits can change abruptly. Evaluate the right-hand
        // value at each boundary separately from the segment before it.
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            let lower = start
            let upper = end - min(0.000_01, (end - start) / 2)
            analyze(plan: plan, lower: lower, upper: upper)
        }
        record(plan: plan, start: maximum, end: maximum, startNet: plan.estimate(at: maximum).net, endNet: plan.estimate(at: maximum).net)
    }

    private mutating func considerBest(_ candidate: MileageEstimate) {
        if candidate.net > best.net + Self.tolerance { best = candidate }
    }

    private mutating func record(plan: MileagePlan, start: Double, end: Double, startNet: Double, endNet: Double) {
        considerBest(plan.estimate(at: start))
        considerBest(plan.estimate(at: end))
        let loWins = startNet >= -Self.tolerance
        let hiWins = endNet >= -Self.tolerance
        guard loWins || hiWins else { return }
        let crossing = loWins == hiWins ? start : start + (end - start) * -startNet / (endNet - startNet)
        let lo = loWins ? start : crossing
        let hi = hiWins ? end : crossing
        // Zero spend itself is not a break-even point when the first positive
        // spend immediately incurs a loss.
        guard hi >= 0.01 || (lo == 0 && startNet > Self.tolerance) else { return }
        firstBreakEven = min(firstBreakEven ?? lo, lo)
        lastBreakEven = max(lastBreakEven ?? hi, hi)
    }

    private mutating func analyze(plan: MileagePlan, lower: Double, upper: Double) {
        let start = plan.estimate(at: lower)
        let end = plan.estimate(at: upper)
        let step = Double(plan.redemption.step)
        let gain = end.rawMiles - start.rawMiles
        guard step > 0, upper > lower, gain > Self.tolerance else {
            record(plan: plan, start: lower, end: upper, startNet: start.net, endNet: end.net)
            return
        }

        let slope = gain / (upper - lower)
        let unitValue = plan.valuePerTenThousand / 10_000
        let feeRate = plan.paymentFeePercent / 100
        let firstBlock = floor(start.baseMiles / step)
        let lastBlock = floor(end.baseMiles / step)
        func spend(for block: Double) -> Double {
            lower + (block * step - start.rawMiles) / slope
        }

        // Net value at the start of each complete redemption block is linear
        // in its index. Evaluate the ends and the blocks around the zero
        // crossing without walking every redemption in a large spending range.
        func blockNet(_ block: Double, at spend: Double) -> Double {
            let miles = block * step
            return (miles + plan.redemption.promotion.bonus(on: miles)) * unitValue
                + start.perksValue + start.hotelValue - start.cost - (spend - lower) * feeRate
        }
        var ends = [firstBlock + 1, lastBlock]
        if let cap = plan.redemption.promotion.baseAtCap {
            ends += [floor(cap / step), ceil(cap / step)]
        }
        ends = Set(ends.filter { $0 > firstBlock && $0 <= lastBlock }).sorted()
        var candidates = [firstBlock] + ends
        for (lo, hi) in zip(ends, ends.dropFirst()) {
            let a = blockNet(lo, at: spend(for: lo))
            let b = blockNet(hi, at: spend(for: hi))
            if (a < 0) != (b < 0) {
                let crossing = lo + (hi - lo) * -a / (b - a)
                candidates += [floor(crossing), ceil(crossing)]
            }
        }
        for block in Set(candidates).sorted() where block >= firstBlock && block <= lastBlock {
            let from = max(lower, min(upper, spend(for: block)))
            let to = min(upper, spend(for: block + 1))
            guard to >= from else { continue }
            let net = blockNet(block, at: from)
            record(plan: plan, start: from, end: to, startNet: net, endNet: net - (to - from) * feeRate)
        }
    }
}
