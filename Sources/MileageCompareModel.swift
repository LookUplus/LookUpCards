import Foundation

enum MileageAwardMode: String, Codable, CaseIterable, Sendable {
    case distance, zone, dynamic

    var label: String {
        switch self {
        case .distance: "按航距"
        case .zone: "按区域"
        case .dynamic: "动态/抵现"
        }
    }
}

let mileageCabins = ["经济舱", "超级经济舱", "公务舱", "头等舱"]

struct MileageAwardBand: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var group: String
    var label: String
    var cabin: String
    var minValue: Double?
    var maxValue: Double?
    var milesOneWay: Int
    var milesRoundTrip: Int?
    var note: String

    init(id: String, group: String = "", label: String, cabin: String,
         minValue: Double? = nil, maxValue: Double? = nil,
         milesOneWay: Int, milesRoundTrip: Int? = nil, note: String = "") {
        self.id = id
        self.group = group
        self.label = label
        self.cabin = cabin
        self.minValue = minValue
        self.maxValue = maxValue
        self.milesOneWay = milesOneWay
        self.milesRoundTrip = milesRoundTrip
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        label = try c.decode(String.self, forKey: .label)
        cabin = try c.decode(String.self, forKey: .cabin)
        minValue = try c.decodeIfPresent(Double.self, forKey: .minValue)
        maxValue = try c.decodeIfPresent(Double.self, forKey: .maxValue)
        milesOneWay = try c.decode(Int.self, forKey: .milesOneWay)
        milesRoundTrip = try c.decodeIfPresent(Int.self, forKey: .milesRoundTrip)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    func miles(roundTrip: Bool) -> Int {
        guard roundTrip else { return milesOneWay }
        return milesRoundTrip ?? milesOneWay * 2
    }

    func matches(distance: Double) -> Bool {
        guard distance > 0 else { return false }
        if let minValue, distance <= minValue { return false }
        if let maxValue, distance > maxValue { return false }
        return true
    }
}

struct MileageAwardProgram: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    var isDomestic: Bool
    var mode: MileageAwardMode
    var unitLabel: String
    var priority: Int
    var defaultValuePer10k: Int
    var verifiedDate: String
    var sourceURL: String
    var note: String
    var bands: [MileageAwardBand]
    var isCustom: Bool

    init(id: String, name: String, isDomestic: Bool, mode: MileageAwardMode, unitLabel: String,
         priority: Int, defaultValuePer10k: Int, verifiedDate: String, sourceURL: String,
         note: String, bands: [MileageAwardBand], isCustom: Bool = false) {
        self.id = id
        self.name = name
        self.isDomestic = isDomestic
        self.mode = mode
        self.unitLabel = unitLabel
        self.priority = priority
        self.defaultValuePer10k = defaultValuePer10k
        self.verifiedDate = verifiedDate
        self.sourceURL = sourceURL
        self.note = note
        self.bands = bands
        self.isCustom = isCustom
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isDomestic = try c.decodeIfPresent(Bool.self, forKey: .isDomestic) ?? true
        mode = try c.decode(MileageAwardMode.self, forKey: .mode)
        unitLabel = try c.decodeIfPresent(String.self, forKey: .unitLabel) ?? ""
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 999
        defaultValuePer10k = try c.decodeIfPresent(Int.self, forKey: .defaultValuePer10k) ?? 600
        verifiedDate = try c.decodeIfPresent(String.self, forKey: .verifiedDate) ?? ""
        sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        bands = try c.decodeIfPresent([MileageAwardBand].self, forKey: .bands) ?? []
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
    }

    var groups: [String] {
        var result: [String] = []
        for band in bands where !band.group.isEmpty && !result.contains(band.group) {
            result.append(band.group)
        }
        return result
    }

    func matchingBands(distance: Double, group: String?) -> [MileageAwardBand] {
        bands.filter { band in
            let groupOK = group == nil || band.group.isEmpty || band.group == group
            return groupOK && band.matches(distance: distance)
        }
    }

    static func shortCabin(_ cabin: String) -> String {
        switch cabin {
        case "经济舱": "经济"
        case "超级经济舱": "超经"
        case "公务舱": "公务"
        case "头等舱": "头等"
        default: cabin
        }
    }
}

struct MileageSavedRoute: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    var programID: String?
    var miles: Int

    init(id: String = UUID().uuidString, name: String, programID: String? = nil, miles: Int) {
        self.id = id
        self.name = name
        self.programID = programID
        self.miles = miles
    }
}

struct MileageCompareInput: Codable, Equatable, Sendable {
    var ratioSpend: Double
    var feePercent: Double
    var hasRigidFee: Bool
    var annualFee: Double
    var tripsPerYear: Int
    var miles: Int
    var ticketPrice: Double
    var valuePer10k: Double

    init(ratioSpend: Double = 10, feePercent: Double = 0.38, hasRigidFee: Bool = false,
         annualFee: Double = 480, tripsPerYear: Int = 4, miles: Int = 12000,
         ticketPrice: Double = 900, valuePer10k: Double = 600) {
        self.ratioSpend = ratioSpend
        self.feePercent = feePercent
        self.hasRigidFee = hasRigidFee
        self.annualFee = annualFee
        self.tripsPerYear = tripsPerYear
        self.miles = miles
        self.ticketPrice = ticketPrice
        self.valuePer10k = valuePer10k
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ratioSpend = try c.decodeIfPresent(Double.self, forKey: .ratioSpend) ?? 10
        feePercent = try c.decodeIfPresent(Double.self, forKey: .feePercent) ?? 0.38
        hasRigidFee = try c.decodeIfPresent(Bool.self, forKey: .hasRigidFee) ?? false
        annualFee = try c.decodeIfPresent(Double.self, forKey: .annualFee) ?? 480
        tripsPerYear = try c.decodeIfPresent(Int.self, forKey: .tripsPerYear) ?? 4
        miles = try c.decodeIfPresent(Int.self, forKey: .miles) ?? 12000
        ticketPrice = try c.decodeIfPresent(Double.self, forKey: .ticketPrice) ?? 900
        valuePer10k = try c.decodeIfPresent(Double.self, forKey: .valuePer10k) ?? 600
    }
}

enum MileageCompareVerdict: String, Equatable, Sendable {
    case cashWins, milesWins, tie, invalid
}

struct MileageCompareResult: Equatable, Sendable {
    let problem: String?
    let spendAmountCents: Int64
    let feeCents: Int64
    let annualShareCents: Int64
    let totalCostCents: Int64
    let costPer10kCents: Int64
    let ticketCents: Int64
    let differenceCents: Int64
    let verdict: MileageCompareVerdict
    let estimatedValueCents: Int64
    let valueDiffCents: Int64
    let valuePerMile: Double

    static func evaluate(_ input: MileageCompareInput) -> MileageCompareResult {
        let invalid = { (message: String) in
            MileageCompareResult(problem: message, spendAmountCents: 0, feeCents: 0,
                                 annualShareCents: 0, totalCostCents: 0, costPer10kCents: 0,
                                 ticketCents: 0, differenceCents: 0, verdict: .invalid,
                                 estimatedValueCents: 0, valueDiffCents: 0, valuePerMile: 0)
        }
        guard input.ratioSpend.isFinite, input.ratioSpend > 0 else { return invalid("累积比例需大于 0（例如 10:1 填 10）。") }
        guard input.feePercent.isFinite, input.feePercent >= 0 else { return invalid("手续费率不能为负数。") }
        guard input.miles > 0 else { return invalid("所需里程需大于 0。") }
        guard input.ticketPrice.isFinite, input.ticketPrice >= 0 else { return invalid("航司正价票价格不能为负数。") }
        guard input.valuePer10k.isFinite, input.valuePer10k >= 0 else { return invalid("里程估值不能为负数。") }
        if input.hasRigidFee {
            guard input.annualFee.isFinite, input.annualFee >= 0, input.tripsPerYear >= 1 else {
                return invalid("选择刚性年费后，请填写不小于 0 的年费，且每年出里程票张数至少为 1。")
            }
        }

        func dec(_ value: Double) -> Decimal {
            Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(value)
        }
        func cents(_ yuan: Decimal) -> Int64 {
            var value = yuan * 100
            var rounded = Decimal()
            NSDecimalRound(&rounded, &value, 0, .plain)
            return NSDecimalNumber(decimal: rounded).int64Value
        }

        let milesDecimal = Decimal(input.miles)
        let spendYuan = milesDecimal * dec(input.ratioSpend)
        let feeYuan = spendYuan * dec(input.feePercent) / 100
        let annualYuan = input.hasRigidFee ? dec(input.annualFee) / Decimal(input.tripsPerYear) : 0
        let totalYuan = feeYuan + annualYuan
        let costPer10kYuan = totalYuan / milesDecimal * 10_000
        let ticketYuan = dec(input.ticketPrice)
        let estimatedYuan = milesDecimal * dec(input.valuePer10k) / 10_000

        let feeCents = cents(feeYuan)
        let annualShareCents = cents(annualYuan)
        let totalCostCents = feeCents + annualShareCents
        let ticketCents = cents(ticketYuan)
        let verdict: MileageCompareVerdict
        if ticketCents < totalCostCents {
            verdict = .cashWins
        } else if ticketCents > totalCostCents {
            verdict = .milesWins
        } else {
            verdict = .tie
        }

        return MileageCompareResult(
            problem: nil,
            spendAmountCents: cents(spendYuan),
            feeCents: feeCents,
            annualShareCents: annualShareCents,
            totalCostCents: totalCostCents,
            costPer10kCents: cents(costPer10kYuan),
            ticketCents: ticketCents,
            differenceCents: abs(ticketCents - totalCostCents),
            verdict: verdict,
            estimatedValueCents: cents(estimatedYuan),
            valueDiffCents: cents(estimatedYuan) - totalCostCents,
            valuePerMile: input.valuePer10k / 10_000
        )
    }
}

struct MileageCompareScheme: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    var input: MileageCompareInput

    init(id: String = UUID().uuidString, name: String, input: MileageCompareInput) {
        self.id = id
        self.name = name
        self.input = input
    }
}

enum MileageCompareStore {
    private static let programsKey = "mileageCompare.programs.v1"
    private static let routesKey = "mileageCompare.routes.v1"
    private static let schemesKey = "mileageCompare.schemes.v1"
    private static let inputKey = "mileageCompare.lastInput.v1"

    static func loadPrograms(defaults: UserDefaults = .standard) -> [MileageAwardProgram] {
        guard let data = defaults.data(forKey: programsKey),
              let decoded = try? JSONDecoder().decode([MileageAwardProgram].self, from: data) else {
            return MileageAwardCatalog.builtin
        }
        return decoded
    }

    static func savePrograms(_ programs: [MileageAwardProgram], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(programs) else { return }
        defaults.set(data, forKey: programsKey)
    }

    static func resetPrograms(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: programsKey)
    }

    static func loadRoutes(defaults: UserDefaults = .standard) -> [MileageSavedRoute] {
        guard let data = defaults.data(forKey: routesKey) else { return [] }
        return (try? JSONDecoder().decode([MileageSavedRoute].self, from: data)) ?? []
    }

    static func saveRoutes(_ routes: [MileageSavedRoute], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(routes) else { return }
        defaults.set(data, forKey: routesKey)
    }

    static func loadSchemes(defaults: UserDefaults = .standard) -> [MileageCompareScheme] {
        guard let data = defaults.data(forKey: schemesKey) else { return [] }
        return (try? JSONDecoder().decode([MileageCompareScheme].self, from: data)) ?? []
    }

    static func saveSchemes(_ schemes: [MileageCompareScheme], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(schemes) else { return }
        defaults.set(data, forKey: schemesKey)
    }

    static func loadInput(defaults: UserDefaults = .standard) -> MileageCompareInput {
        guard let data = defaults.data(forKey: inputKey) else { return MileageCompareInput() }
        return (try? JSONDecoder().decode(MileageCompareInput.self, from: data)) ?? MileageCompareInput()
    }

    static func saveInput(_ input: MileageCompareInput, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(input) else { return }
        defaults.set(data, forKey: inputKey)
    }
}

enum MileageCompareFormat {
    static func money(_ cents: Int64) -> String {
        let amount = Decimal(cents) / 100
        return "¥" + amount.formatted(.number.precision(.fractionLength(cents % 100 == 0 ? 0 : 2)))
    }

    static func signedMoney(_ cents: Int64) -> String {
        if cents > 0 { return "+" + money(cents) }
        if cents < 0 { return "−" + money(-cents) }
        return money(0)
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    static func integer(_ value: Int) -> String {
        value.formatted(.number)
    }
}

enum MileageAwardCatalog {
    static let verifiedDate = "2026-12-30"

    private static func bandID(_ prefix: String, _ label: String, _ cabin: String) -> String {
        "\(prefix)|\(label)|\(cabin)"
    }

    private static func dist(_ prefix: String, _ group: String, _ label: String,
                             _ min: Double?, _ max: Double?,
                             econ: (Int, Int?)? = nil, prem: (Int, Int?)? = nil,
                             biz: (Int, Int?)? = nil, first: (Int, Int?)? = nil,
                             note: String = "") -> [MileageAwardBand] {
        zoneBands(prefix, label, econ: econ, prem: prem, biz: biz, first: first,
                  group: group, min: min, max: max, note: note)
    }

    private static func cx(_ prefix: String, _ label: String,
                           econ: (Int, Int?)? = nil, prem: (Int, Int?)? = nil,
                           biz: (Int, Int?)? = nil, first: (Int, Int?)? = nil,
                           group: String = "", min: Double? = nil, max: Double? = nil,
                           note: String = "") -> [MileageAwardBand] {
        zoneBands(prefix, label, econ: econ, prem: prem, biz: biz, first: first,
                  group: group, min: min, max: max, note: note)
    }

    private static func zoneBands(_ prefix: String, _ label: String,
                                  econ: (Int, Int?)? = nil, prem: (Int, Int?)? = nil,
                                  biz: (Int, Int?)? = nil, first: (Int, Int?)? = nil,
                                  group: String = "", min: Double? = nil, max: Double? = nil,
                                  note: String = "") -> [MileageAwardBand] {
        var result: [MileageAwardBand] = []
        for (cabin, pair) in [("经济舱", econ), ("超级经济舱", prem), ("公务舱", biz), ("头等舱", first)] {
            if let pair, pair.0 > 0 {
                result.append(MileageAwardBand(
                    id: bandID("\(prefix)·\(group)", label, cabin), group: group, label: label, cabin: cabin,
                    minValue: min, maxValue: max, milesOneWay: pair.0, milesRoundTrip: pair.1, note: note
                ))
            }
        }
        return result
    }

    static let builtin: [MileageAwardProgram] = {
        var cxBands = [MileageAwardBand]()
        cxBands += cx("cx", "1–750 英里", econ: (7000, nil), prem: (11000, nil), biz: (16000, nil), first: (25000, nil),
                      min: nil, max: 750, note: "如广州、厦门、杭州、武汉、南京、海口、台北、河内、马尼拉等")
        cxBands += cx("cx", "751–2,750 英里 · Type 1", econ: (9000, nil), prem: (18000, nil), biz: (27000, nil), first: (43000, nil),
                      min: 750, max: 2750, note: "如北京、上海、成都、首尔、曼谷、新加坡、吉隆坡、胡志明市等")
        cxBands += cx("cx", "751–2,750 英里 · Type 2", econ: (13000, nil), prem: (23000, nil), biz: (33000, nil), first: (50000, nil),
                      min: 750, max: 2750, note: "日本航线（东京/大阪/名古屋/福冈/札幌等）及雅加达/巴厘岛、新德里/孟买等")
        cxBands += cx("cx", "2,751–5,000 英里", econ: (20000, nil), prem: (39000, nil), biz: (60000, nil), first: (90000, nil),
                      min: 2750, max: 5000)
        cxBands += cx("cx", "5,001–7,500 英里", econ: (27000, nil), prem: (52000, nil), biz: (91000, nil), first: (125000, nil),
                      min: 5000, max: 7500)
        cxBands += cx("cx", "7,501 英里以上", econ: (38000, nil), prem: (78000, nil), biz: (119000, nil), first: (160000, nil),
                      min: 7500, max: nil)

        var cxpBands = [MileageAwardBand]()
        cxpBands += cx("cxp", "1–750 英里", econ: (10000, nil), prem: (14000, nil), biz: (20000, nil), min: nil, max: 750)
        cxpBands += cx("cxp", "751–2,750 英里", econ: (15000, nil), prem: (25000, nil), biz: (33000, nil), min: 750, max: 2750)
        cxpBands += cx("cxp", "2,751–5,000 英里", econ: (27000, nil), prem: (43000, nil), biz: (63000, nil), first: (100000, nil), min: 2750, max: 5000)
        cxpBands += cx("cxp", "5,001–7,500 英里", econ: (40000, nil), prem: (55000, nil), biz: (93000, nil), first: (135000, nil), min: 5000, max: 7500)
        cxpBands += cx("cxp", "7,501 英里以上", econ: (47000, nil), prem: (80000, nil), biz: (120000, nil), first: (170000, nil), min: 7500, max: nil)

        var huBands = [MileageAwardBand]()
        huBands += dist("hu", "国内航线", "1–800 公里", nil, 800, econ: (8000, 14000), biz: (14000, 26000))
        huBands += dist("hu", "国内航线", "801–1,200 公里", 800, 1200, econ: (11000, 20000), biz: (20000, 38000))
        huBands += dist("hu", "国内航线", "1,201–1,600 公里", 1200, 1600, econ: (13000, 23000), biz: (23000, 43000))
        huBands += dist("hu", "国内航线", "1,601–2,000 公里", 1600, 2000, econ: (15000, 26000), biz: (26000, 49000))
        huBands += dist("hu", "国内航线", "2,001–3,000 公里", 2000, 3000, econ: (18000, 32000), biz: (32000, 60000))
        huBands += dist("hu", "国内航线", "3,000 公里以上", 3000, nil, econ: (28000, 50000), biz: (50000, 95000))
        huBands += dist("hu", "国际及地区", "1–2,500 公里", nil, 2500, econ: (24000, 40000), biz: (40000, 70000))
        huBands += dist("hu", "国际及地区", "2,501–5,000 公里", 2500, 5000, econ: (28000, 45000), biz: (50000, 90000))
        huBands += dist("hu", "国际及地区", "5,001–8,500 公里", 5000, 8500, econ: (45000, 80000), biz: (95000, 170000))
        huBands += dist("hu", "国际及地区", "8,501–11,000 公里", 8500, 11000, econ: (55000, 90000), biz: (110000, 200000))
        huBands += dist("hu", "国际及地区", "11,000 公里以上", 11000, nil, econ: (80000, 135000), biz: (130000, 220000))

        var czBands = [MileageAwardBand]()
        czBands += dist("cz", "国内航线", "1–800 公里", nil, 800, econ: (6000, nil), prem: (7000, nil), biz: (12000, nil), first: (15000, nil))
        czBands += dist("cz", "国内航线", "801–1,700 公里", 800, 1700, econ: (12000, nil), prem: (14000, nil), biz: (24000, nil), first: (30000, nil))
        czBands += dist("cz", "国内航线", "1,701–3,000 公里", 1700, 3000, econ: (15000, nil), prem: (18000, nil), biz: (30000, nil), first: (38000, nil))
        czBands += dist("cz", "国内航线", "3,001–5,000 公里", 3000, 5000, econ: (25000, nil), prem: (30000, nil), biz: (50000, nil), first: (63000, nil))
        czBands += dist("cz", "国际及港澳台", "1–800 公里", nil, 800, econ: (20000, nil), prem: (24000, nil), biz: (30000, nil), first: (40000, nil))
        czBands += dist("cz", "国际及港澳台", "801–1,700 公里", 800, 1700, econ: (25000, nil), prem: (30000, nil), biz: (38000, nil), first: (50000, nil))
        czBands += dist("cz", "国际及港澳台", "1,701–3,000 公里", 1700, 3000, econ: (28000, nil), prem: (34000, nil), biz: (42000, nil), first: (56000, nil))
        czBands += dist("cz", "国际及港澳台", "3,001–5,000 公里", 3000, 5000, econ: (30000, nil), prem: (36000, nil), biz: (45000, nil), first: (60000, nil))
        czBands += dist("cz", "国际及港澳台", "5,001–7,700 公里", 5000, 7700, econ: (40000, nil), prem: (48000, nil), biz: (60000, nil), first: (80000, nil))
        czBands += dist("cz", "国际及港澳台", "7,701–10,000 公里", 7700, 10000, econ: (55000, nil), prem: (66000, nil), biz: (90000, nil), first: (203000, nil), note: "头等舱数值按官网表原文收录，使用前请与官网计算器核对")
        czBands += dist("cz", "国际及港澳台", "10,001–15,000 公里", 10000, 15000, econ: (64000, nil), prem: (77000, nil), biz: (110000, nil), first: (233000, nil))

        var mfBands = [MileageAwardBand]()
        mfBands += dist("mf", "", "1–500 公里", nil, 500, econ: (5000, nil), prem: (6000, nil), biz: (9000, nil), first: (10000, nil))
        mfBands += dist("mf", "", "501–1,000 公里", 500, 1000, econ: (9000, nil), prem: (11000, nil), biz: (16000, nil), first: (18000, nil))
        mfBands += dist("mf", "", "1,001–1,500 公里", 1000, 1500, econ: (13000, nil), prem: (16000, nil), biz: (23000, nil), first: (26000, nil))
        mfBands += dist("mf", "", "1,501–2,000 公里", 1500, 2000, econ: (18000, nil), prem: (22000, nil), biz: (32000, nil), first: (36000, nil))
        mfBands += dist("mf", "", "2,001–3,000 公里", 2000, 3000, econ: (23000, nil), prem: (28000, nil), biz: (41000, nil), first: (46000, nil))
        mfBands += dist("mf", "", "3,000 公里以上", 3000, nil, econ: (28000, nil), prem: (34000, nil), biz: (50000, nil), first: (56000, nil))

        var mfiBands = [MileageAwardBand]()
        mfiBands += cx("mfi", "中国境内 → 港澳台", econ: (20000, nil), prem: (24000, nil), biz: (26000, nil), first: (36000, nil))
        mfiBands += cx("mfi", "中国境内 → 日韩", econ: (25000, nil), prem: (30000, nil), biz: (32500, nil), first: (45000, nil))
        mfiBands += cx("mfi", "中国境内 → 东南亚", econ: (30000, nil), prem: (36000, nil), biz: (39000, nil), first: (54000, nil))
        mfiBands += cx("mfi", "中国境内 → 南亚", econ: (40000, nil), biz: (60000, nil), first: (80000, nil))
        mfiBands += cx("mfi", "中国境内 → 澳大利亚", econ: (40000, nil), biz: (60000, nil), first: (80000, nil))
        mfiBands += cx("mfi", "中国境内 → 中东", econ: (40000, nil), biz: (60000, nil), first: (80000, nil))
        mfiBands += cx("mfi", "中国境内 → 欧洲", econ: (50000, nil), biz: (80000, nil), first: (120000, nil))
        mfiBands += cx("mfi", "中国境内 → 非洲", econ: (50000, nil), biz: (80000, nil), first: (120000, nil))
        mfiBands += cx("mfi", "中国境内 → 北美", econ: (60000, nil), biz: (110000, nil), first: (155000, nil))

        var u3Bands = [MileageAwardBand]()
        u3Bands += dist("3u", "", "1–800 公里", nil, 800, econ: (8000, 15000), biz: (14000, 25000))
        u3Bands += dist("3u", "", "801–1,200 公里", 800, 1200, econ: (12000, 22000), biz: (21000, 35000))
        u3Bands += dist("3u", "", "1,201–1,600 公里", 1200, 1600, econ: (14000, 25000), biz: (24000, 43000))
        u3Bands += dist("3u", "", "1,601–2,000 公里", 1600, 2000, econ: (18000, 28000), biz: (28000, 46000))
        u3Bands += dist("3u", "", "2,001–3,000 公里", 2000, 3000, econ: (22000, 38000), biz: (36000, 62000))
        u3Bands += dist("3u", "", "3,000 公里以上", 3000, nil, econ: (28000, 52000), biz: (50000, 98000))

        var u3iBands = [MileageAwardBand]()
        u3iBands += cx("3ui", "中国 → 港澳台（B1）", econ: (18000, 34000), biz: (30000, 55000))
        u3iBands += cx("3ui", "中国 → 亚洲主要城市（B2）", econ: (25000, 45000), biz: (40000, 75000))
        u3iBands += cx("3ui", "中国 → 中东 / 海岛（B3）", econ: (35000, 65000), biz: (60000, 110000))
        u3iBands += cx("3ui", "中国 → 欧洲 E1", econ: (40000, 70000), biz: (65000, 120000))
        u3iBands += cx("3ui", "中国 → 欧洲 E2", econ: (45000, 80000), biz: (70000, 130000))
        u3iBands += cx("3ui", "中国 → 欧洲 E3", econ: (50000, 90000), biz: (80000, 150000))
        u3iBands += cx("3ui", "中国 → 大洋洲（D1）", econ: (55000, 100000), biz: (90000, 160000))
        u3iBands += cx("3ui", "中国 → 北美（C1）", econ: (60000, 110000), biz: (100000, 180000))
        u3iBands += cx("3ui", "中国 → 非洲（F1）", econ: (40000, 75000), biz: (65000, 120000))

        var caBands = [MileageAwardBand]()
        caBands += dist("ca", "", "(A1) 0–800 公里", nil, 800, econ: (8000, 15000), biz: (15000, 27000), first: (20000, 30000))
        caBands += dist("ca", "", "(A2) 801–1,200 公里", 800, 1200, econ: (12000, 22000), biz: (21000, 35000), first: (25000, 37000))
        caBands += dist("ca", "", "(A3) 1,201–2,000 公里", 1200, 2000, econ: (15000, 26000), biz: (26000, 45000), first: (30000, 48000))
        caBands += dist("ca", "", "(A4) 2,000 公里以上", 2000, nil, econ: (20000, 36000), biz: (34000, 62000), first: (40000, 65000))

        var caiBands = [MileageAwardBand]()
        caiBands += cx("cai", "B 区 · 港澳台", econ: (25000, 45000), biz: (53000, 90000), first: (75000, 120000))
        caiBands += cx("cai", "C 区 · 北亚（日韩等）", econ: (25000, 45000), biz: (47000, 80000), first: (75000, 120000))
        caiBands += cx("cai", "D 区 · 东南亚", econ: (30000, 50000), biz: (60000, 110000), first: (98000, 170000))
        caiBands += cx("cai", "E 区 · 南亚", econ: (30000, 50000), biz: (45000, 70000), first: (65000, 100000))
        caiBands += cx("cai", "F 区 · 欧洲", econ: (50000, 90000), biz: (100000, 180000), first: (150000, 260000))
        caiBands += cx("cai", "G 区 · 大洋洲", econ: (60000, nil), biz: (110000, nil), first: (155000, nil))
        caiBands += cx("cai", "H 区 · 北美", econ: (60000, nil), biz: (120000, nil), first: (160000, nil))
        caiBands += cx("cai", "I 区 · 南美", econ: (100000, nil), biz: (120000, nil), first: (160000, nil))
        caiBands += cx("cai", "J 区 · 中美 / 加勒比海", econ: (80000, nil), biz: (120000, nil), first: (160000, nil))
        caiBands += cx("cai", "K 区 · 夏威夷", econ: (60000, nil), biz: (120000, nil), first: (160000, nil))
        caiBands += cx("cai", "L 区 · 中东 / 非洲", econ: (30000, nil), biz: (45000, nil), first: (65000, nil))

        var sqBands = [MileageAwardBand]()
        let sqZones: [(String, String, (Int, Int?)?, (Int, Int?)?, (Int, Int?)?, (Int, Int?)?)] = [
            ("Zone 2", "马来西亚/印尼/文莱", (8000, nil), nil, (22000, nil), (32000, nil)),
            ("Zone 3", "东南亚其他（泰/菲/越/缅/柬/老）", (13000, nil), nil, (25000, nil), (38000, nil)),
            ("Zone 4", "中国大陆（除京沪）及港澳台", (15500, nil), (28000, nil), (35500, nil), (47500, nil)),
            ("Zone 5", "北京 / 上海", (20500, nil), (36000, nil), (45000, nil), (61500, nil)),
            ("Zone 6", "南亚（印度/斯里兰卡/马尔代夫等）", (19000, nil), (36000, nil), (45000, nil), (61500, nil)),
            ("Zone 7", "日本 / 韩国", (25500, nil), (39500, nil), (54500, nil), (81000, nil)),
            ("Zone 8", "澳大利亚（珀斯/达尔文）", (20500, nil), nil, (42500, nil), (60500, nil)),
            ("Zone 9", "澳洲其他及新西兰", (29000, nil), (53500, nil), (72000, nil), (98000, nil)),
            ("Zone 10", "中东 / 非洲 / 土耳其", (32000, nil), (51500, nil), (68000, nil), (95000, nil)),
            ("Zone 11", "欧洲", (44000, nil), (74500, nil), (108500, nil), (148000, nil)),
            ("Zone 12", "美国西海岸", (44000, nil), (79000, nil), (112500, nil), (154000, nil)),
            ("Zone 13", "美国东海岸", (46000, nil), (84500, nil), (117000, nil), (156000, nil)),
        ]
        for (zone, desc, econ, prem, biz, first) in sqZones {
            sqBands += cx("sq", "\(zone) · \(desc)", econ: econ, prem: prem, biz: biz, first: first)
        }

        func make(_ id: String, _ name: String, _ isDomestic: Bool, _ mode: MileageAwardMode,
                  _ unit: String, _ priority: Int, _ value: Int, _ url: String, _ note: String,
                  _ bands: [MileageAwardBand]) -> MileageAwardProgram {
            MileageAwardProgram(id: id, name: name, isDomestic: isDomestic, mode: mode, unitLabel: unit,
                                priority: priority, defaultValuePer10k: value, verifiedDate: verifiedDate,
                                sourceURL: url, note: note, bands: bands)
        }

        return [
            make("cx-asia-miles", "国泰航空 · 亚洲万里通（本家）", false, .distance, "英里", 1, 900,
                 "https://www.asiamiles.com/",
                 "2026-05-01 起国泰本家标准兑换（单程；往返按单程×2 估算）。751–2,750 英里分 Type 1 与 Type 2（日本等），输入该范围航距会同时高亮两档，请按目的地选。实际所需里程与奖位以国泰实时查询为准。",
                 cxBands),
            make("cx-partners", "亚洲万里通 · 伙伴航司参考", false, .distance, "英里", 2, 900,
                 "https://www.asiamiles.com/",
                 "伙伴航司参考档（核对档为 2026-06）。注意：官方伙伴兑换规则自 2027-01-05 起另有调整（部分最高约 20%），此处不作最新承诺，使用前请以亚洲万里通实时查询为准。",
                 cxpBands),
            make("hu-fortune", "海南航空 · 金鹏（传统奖励）", true, .distance, "公里", 3, 500,
                 "https://ffp.hnair.com/FFPClub/cn/xfjf/hkdhbz/jljpdh/201809/t20180907_25195.html",
                 "适用海南航空（HU）及大新华航空（CN）实际承运传统奖励票；往返采用官方往返标准（非单程×2）。官方页面适用兑换日期自 2017-07-01 起；另有灵活奖励票与折扣活动浮动，以金鹏实时查询为准。",
                 huBands),
            make("cz-skypearl", "南方航空 · 明珠（标准兑换）", true, .distance, "公里", 4, 600,
                 "https://skypearl.csair.cn/cn/redemption/ticket_cz.html",
                 "南航承运标准兑换：官网明确来回程为单程标准两倍，故往返自动按单程×2 计算；「超级经济舱」对应明珠经济舱。标准兑换座位有限，南航 App 另有里程动态机票浮动；部分航线另有特定航线标准，以官网兑换计算器为准。",
                 czBands),
            make("mf-domestic", "厦门航空 · 白鹭（国内距离表）", true, .distance, "公里", 5, 600,
                 "https://cdn-mfemas.xiamenair.com/cms_mobile/newmemberHandbook/third/one.html",
                 "2026 年 7 月新版白鹭会员手册国内标准（官方单位「积分」即里程数值）；「超级经济舱」对应乐享经济舱；表为单程值，往返按单程×2 估算。",
                 mfBands),
            make("mf-intl", "厦门航空 · 白鹭（国际区域表）", false, .zone, "", 6, 600,
                 "https://cdn-mfemas.xiamenair.com/cms_mobile/newmemberHandbook/third/one.html",
                 "2026 年 7 月新版白鹭会员手册国际及港澳台单程标准（官方未列往返列，往返按单程×2 估算）；未列出的舱位组合表示表内未提供，可手填或存常用航线。",
                 mfiBands),
            make("3u-domestic", "四川航空 · 金熊猫（国内距离表）", true, .distance, "公里", 7, 500,
                 "https://serviceapp.sichuanair.com/views/staticinfo/static5b28a69bb7fd4bfdb11e26f3e4645660.html",
                 "官方表头「千公里」已换算为实际里程；往返采用官方往返标准。以川航自营航班兑换为主（兑换南航国内航班亦参照此表），具体以川航实时查询为准。",
                 u3Bands),
            make("3u-intl", "四川航空 · 金熊猫（国际区域表）", false, .zone, "", 8, 500,
                 "https://serviceapp.sichuanair.com/views/staticinfo/static5b28a69bb7fd4bfdb11e26f3e4645660.html",
                 "中国出发国际/地区标准（官方千公里单位已换算）；欧洲分 E1/E2/E3 子区，各子区对应城市清单请查川航官网链接。往返为官方往返值。",
                 u3iBands),
            make("ca-domestic", "国航凤凰知音 · 国内（含深航/山航）", true, .distance, "公里", 9, 550,
                 "https://static.airchina.com.cn/download/pdf/handbook/putong_CN.pdf",
                 "核对自官方《凤凰知音会员手册》：适用国航系成员（国航/深航/山航等，澳门航除外）实际承运，往返为官方往返值。官方注明按航线、承运人、日期分淡旺季浮动，本表为基准标准，具体里程数以凤凰知音实时查询为准。",
                 caBands),
            make("ca-intl", "国航凤凰知音 · 国际（中国大陆出发）", false, .zone, "", 10, 550,
                 "https://static.airchina.com.cn/download/pdf/handbook/putong_CN.pdf",
                 "核对自官方《凤凰知音会员手册》中国航系（除澳门航）表：起始区域为中国大陆（A 区）；港澳台/北亚/东南亚/南亚/欧洲填了官方往返值，其余区域往返暂按单程×2 估算。分淡旺季浮动，以凤凰知音实时查询为准。",
                 caiBands),
            make("sq-krisflyer", "新加坡航空 KrisFlyer（新加坡出发 Saver）", false, .zone, "", 11, 850,
                 "https://www.singaporeair.com/content/dam/sia/web-assets/pdfs/ppsclub-krisflyer/krisflyer/progupdates/awardcharts/Singapore_Airlines_One-Way_AdvantageSaver_Award_Chart_261002.pdf",
                 "新加坡（Zone 1）出发的单程 Saver 表（官方 PDF 注明 Effective 1 Nov 2025、官网 2026-10 发布版），已按千里程单位换算；官方注明往返 = 表值×2；官方 Advantage 档及「^」未开放组合未收录。需另付税费（本模块按要求不计税）。",
                 sqBands),
            make("mu-eastern", "中国东方航空 · 东方万里行（动态/标准提示）", true, .dynamic, "", 12, 500,
                 "https://ecactivity.ceair.com/UI/BASIS184/pc/index.html?id=2805",
                 "东航标准积分奖励票与「机票随心兑」等浮动产品并存，官方公告已取消原固定来回程兑换标准并调整规则。请在东航 App 查到实际所需积分后直接手填，或保存为常用航线一键带入。",
                 []),
            make("9c-spring", "春秋航空 · 绿翼积分（积分抵现）", true, .dynamic, "", 13, 600,
                 "https://www.ch.com/",
                 "春秋为绿翼积分抵现制：在支付页按积分直接抵扣票款，没有固定里程票兑换表。如 10,000 积分抵 ¥X，可在上方估值处按对应比例折算比较；也可把常用积分需求存为常用航线。",
                 []),
            make("loong-air", "长龙航空（自定义常用航线）", true, .dynamic, "", 14, 600,
                 "https://www.loongair.cn/",
                 "未查到统一公开的固定里程票兑换表（长龙畅飞卡等以现金权益使用为主）。查到所需里程后可手填或保存为常用航线。",
                 []),
            make("ua-mileageplus", "美联航 United MileagePlus（动态）", false, .dynamic, "", 15, 800,
                 "https://www.united.com/",
                 "美联航奖励机票以全面动态定价为主，无统一固定里程表。以美联航官网/App 实时查询所需里程填入，或保存常用航线。",
                 []),
            make("dl-skymiles", "达美航空 SkyMiles（动态）", false, .dynamic, "", 16, 800,
                 "https://www.delta.com/",
                 "达美 SkyMiles 兑换机票为动态定价，随日期与票价浮动。请以达美官网实时查询所需里程填入，或保存常用航线。",
                 []),
            make("fb-flyingblue", "法荷航 Flying Blue（动态为主）", false, .dynamic, "", 17, 750,
                 "https://www.flyingblue.com/",
                 "Flying Blue 虽有参考起兑里程，实际所需里程按航班动态浮动。请以官网实时查询结果填入，或保存常用航线。",
                 []),
            make("nh-ana", "全日空 ANA Mileage Club（分区/浮动）", false, .dynamic, "", 18, 750,
                 "https://www.ana.co.jp/",
                 "ANA 国际线与伙伴票按分区表、国内线按距离与季节浮动，且不同票规里程数不同。建议用 ANA 官网里程计算器查准所需里程后填入，常用航线可保存。",
                 []),
            make("jl-jal", "日本航空 JAL Mileage Bank（分区/浮动）", false, .dynamic, "", 19, 750,
                 "https://www.jal.co.jp/",
                 "JAL 国际线按分区表、国内线按航线与季节浮动。请以 JAL 官网所需里程查询结果填入，或保存常用航线。",
                 []),
            make("ek-skywards", "阿联酋航空 Skywards（实时报价）", false, .dynamic, "", 20, 700,
                 "https://www.emirates.com/",
                 "阿联酋 Skywards 奖励票按区域、日期与舱位实时报价且往返规则特殊，以 Emirates 官网兑换计算器实时结果填入为准，可保存常用航线。",
                 []),
        ]
    }()
}
