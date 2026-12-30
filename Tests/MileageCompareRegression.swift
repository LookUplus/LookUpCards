import Foundation

enum MileageCompareRegression {
    static func run() {
        let base = MileageCompareInput()
        precondition(base.ratioSpend == 10 && base.feePercent == 0.38 && !base.hasRigidFee && base.miles == 12_000)

        let baseResult = MileageCompareResult.evaluate(base)
        precondition(baseResult.problem == nil)
        precondition(baseResult.spendAmountCents == 12_000_000)
        precondition(baseResult.feeCents == 45_600)
        precondition(baseResult.annualShareCents == 0)
        precondition(baseResult.totalCostCents == 45_600)
        precondition(baseResult.costPer10kCents == 38_000)
        precondition(baseResult.verdict == .milesWins)
        precondition(baseResult.differenceCents == 90_000 - 45_600)

        var cheapTicket = base
        cheapTicket.ticketPrice = 300
        let cheapResult = MileageCompareResult.evaluate(cheapTicket)
        precondition(cheapResult.verdict == .cashWins && cheapResult.differenceCents == 15_600)

        var equalTicket = base
        equalTicket.ticketPrice = 456
        let tieResult = MileageCompareResult.evaluate(equalTicket)
        precondition(tieResult.verdict == .tie && tieResult.differenceCents == 0)

        var value600 = base
        value600.valuePer10k = 600
        let value600Result = MileageCompareResult.evaluate(value600)
        precondition(value600Result.estimatedValueCents == 72_000)
        precondition(value600Result.valueDiffCents == 72_000 - 45_600)
        var value900 = value600
        value900.valuePer10k = 900
        let value900Result = MileageCompareResult.evaluate(value900)
        precondition(value900Result.totalCostCents == value600Result.totalCostCents)
        precondition(value900Result.costPer10kCents == value600Result.costPer10kCents)
        precondition(value900Result.estimatedValueCents == 108_000)
        precondition(value900Result.valueDiffCents == 108_000 - 45_600)
        precondition(abs(value900Result.valuePerMile - 0.09) < 1e-12)

        var rigid = base
        rigid.hasRigidFee = true
        rigid.annualFee = 480
        rigid.tripsPerYear = 4
        let rigidResult = MileageCompareResult.evaluate(rigid)
        precondition(rigidResult.annualShareCents == 12_000)
        precondition(rigidResult.totalCostCents == 57_600)

        var rounding = rigid
        rounding.annualFee = 100
        rounding.tripsPerYear = 3
        let roundingResult = MileageCompareResult.evaluate(rounding)
        precondition(roundingResult.annualShareCents == 3_333)
        precondition(roundingResult.totalCostCents == roundingResult.feeCents + roundingResult.annualShareCents)
        precondition(roundingResult.estimatedValueCents - roundingResult.totalCostCents == roundingResult.valueDiffCents)

        var invalid = base
        invalid.ratioSpend = 0
        precondition(MileageCompareResult.evaluate(invalid).problem != nil)
        invalid.ratioSpend = .infinity
        precondition(MileageCompareResult.evaluate(invalid).problem != nil)
        invalid = base
        invalid.miles = 0
        precondition(MileageCompareResult.evaluate(invalid).problem != nil)
        invalid = base
        invalid.feePercent = -0.1
        precondition(MileageCompareResult.evaluate(invalid).problem != nil)
        invalid = rigid
        invalid.tripsPerYear = 0
        precondition(MileageCompareResult.evaluate(invalid).problem != nil)
        invalid = base
        invalid.ticketPrice = -1
        precondition(MileageCompareResult.evaluate(invalid).problem != nil)
        invalid = base
        invalid.valuePer10k = -1
        precondition(MileageCompareResult.evaluate(invalid).problem != nil)

        let huBand = MileageAwardBand(id: "t1", label: "1–800", cabin: "经济舱",
                                      milesOneWay: 8_000, milesRoundTrip: 14_000)
        precondition(huBand.miles(roundTrip: false) == 8_000)
        precondition(huBand.miles(roundTrip: true) == 14_000)
        let cxBand = MileageAwardBand(id: "t2", label: "日本", cabin: "经济舱", milesOneWay: 13_000)
        precondition(cxBand.miles(roundTrip: true) == 26_000)

        let bounded = MileageAwardBand(id: "t3", label: "801–1200", cabin: "经济舱",
                                       minValue: 800, maxValue: 1200, milesOneWay: 12_000)
        precondition(!bounded.matches(distance: 800))
        precondition(bounded.matches(distance: 801))
        precondition(bounded.matches(distance: 1200))
        precondition(!bounded.matches(distance: 1201))
        precondition(!bounded.matches(distance: 0))

        checkCatalog()
        checkStore()
    }

    private static func checkCatalog() {
        let catalog = MileageAwardCatalog.builtin
        precondition(catalog.count >= 20)
        precondition(Set(catalog.map(\.id)).count == catalog.count)
        for program in catalog {
            precondition(!program.name.isEmpty && program.defaultValuePer10k > 0)
            precondition(!program.note.isEmpty && !program.verifiedDate.isEmpty)
            precondition(program.sourceURL.hasPrefix("http"))
            precondition(Set(program.bands.map(\.id)).count == program.bands.count)
            if program.mode != .dynamic {
                precondition(!program.bands.isEmpty)
            }
            for band in program.bands {
                precondition(band.milesOneWay > 0)
                if let rt = band.milesRoundTrip { precondition(rt > 0) }
                precondition(!band.label.isEmpty && !band.cabin.isEmpty)
            }
        }

        func expect(_ programID: String, group: String? = nil, label: String, cabin: String,
                    oneWay: Int, roundTrip: Int? = nil) {
            let program = catalog.first { $0.id == programID }
            precondition(program != nil, "missing program \(programID)")
            let match = program!.bands.first {
                $0.label == label && $0.cabin == cabin && (group == nil || $0.group == group)
            }
            precondition(match != nil, "missing band \(programID) \(label) \(cabin)")
            precondition(match!.milesOneWay == oneWay, "wrong miles \(programID) \(label)")
            if let roundTrip { precondition(match!.milesRoundTrip == roundTrip) }
        }

        expect("cx-asia-miles", label: "751–2,750 英里 · Type 2", cabin: "经济舱", oneWay: 13_000)
        expect("cz-skypearl", group: "国内航线", label: "801–1,700 公里", cabin: "经济舱", oneWay: 12_000)
        expect("mf-domestic", label: "1,001–1,500 公里", cabin: "经济舱", oneWay: 13_000)
        expect("mf-intl", label: "中国境内 → 日韩", cabin: "经济舱", oneWay: 25_000)
        expect("3u-domestic", label: "801–1,200 公里", cabin: "经济舱", oneWay: 12_000, roundTrip: 22_000)
        expect("hu-fortune", group: "国内航线", label: "1–800 公里", cabin: "经济舱", oneWay: 8_000, roundTrip: 14_000)
        expect("ca-domestic", label: "(A1) 0–800 公里", cabin: "经济舱", oneWay: 8_000, roundTrip: 15_000)
        expect("ca-domestic", label: "(A2) 801–1,200 公里", cabin: "经济舱", oneWay: 12_000, roundTrip: 22_000)
        expect("sq-krisflyer", label: "Zone 7 · 日本 / 韩国", cabin: "经济舱", oneWay: 25_500)
        expect("sq-krisflyer", label: "Zone 7 · 日本 / 韩国", cabin: "公务舱", oneWay: 54_500)

        let cx = catalog.first { $0.id == "cx-asia-miles" }!
        let matches = cx.matchingBands(distance: 1100, group: nil)
        precondition(Set(matches.map(\.label)).count == 2)
        let cz = catalog.first { $0.id == "cz-skypearl" }!
        precondition(cz.groups.count == 2)
        precondition(!cz.matchingBands(distance: 1000, group: "国内航线").isEmpty)
        precondition(cz.matchingBands(distance: 1000, group: "国内航线").allSatisfy { $0.group == "国内航线" })

        for id in ["mu-eastern", "9c-spring", "ua-mileageplus", "dl-skymiles", "fb-flyingblue"] {
            precondition(catalog.first { $0.id == id }?.mode == .dynamic)
        }
    }

    private static func checkStore() {
        let suite = "test.mileagecompare.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            preconditionFailure("cannot create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        precondition(MileageCompareStore.loadPrograms(defaults: defaults) == MileageAwardCatalog.builtin)
        precondition(MileageCompareStore.loadRoutes(defaults: defaults).isEmpty)
        precondition(MileageCompareStore.loadSchemes(defaults: defaults).isEmpty)
        precondition(MileageCompareStore.loadInput(defaults: defaults) == MileageCompareInput())

        var custom = MileageAwardCatalog.builtin
        custom[0].bands[0].milesOneWay = 7_777
        custom.removeLast()
        MileageCompareStore.savePrograms(custom, defaults: defaults)
        let reloaded = MileageCompareStore.loadPrograms(defaults: defaults)
        precondition(reloaded == custom)
        precondition(reloaded.count == MileageAwardCatalog.builtin.count - 1)
        precondition(reloaded[0].bands[0].milesOneWay == 7_777)

        let newCustom = MileageAwardProgram(
            id: "custom-test", name: "自建测试航司", isDomestic: true, mode: .zone, unitLabel: "",
            priority: 999, defaultValuePer10k: 650, verifiedDate: "自定义",
            sourceURL: "https://example.com", note: "测试自建",
            bands: [MileageAwardBand(id: "custom-test-b1", label: "测试区", cabin: "公务舱", milesOneWay: 40_000)],
            isCustom: true
        )
        custom.append(newCustom)
        MileageCompareStore.savePrograms(custom, defaults: defaults)
        precondition(MileageCompareStore.loadPrograms(defaults: defaults).last == newCustom)

        MileageCompareStore.resetPrograms(defaults: defaults)
        precondition(MileageCompareStore.loadPrograms(defaults: defaults) == MileageAwardCatalog.builtin)

        let routes = [
            MileageSavedRoute(id: "r1", name: "示例航线A", programID: "cx-asia-miles", miles: 13_000),
            MileageSavedRoute(id: "r2", name: "示例航线B", programID: nil, miles: 25_000),
        ]
        MileageCompareStore.saveRoutes(routes, defaults: defaults)
        precondition(MileageCompareStore.loadRoutes(defaults: defaults) == routes)

        var schemeInput = MileageCompareInput()
        schemeInput.ratioSpend = 12.5
        schemeInput.feePercent = 0.5
        schemeInput.hasRigidFee = true
        schemeInput.annualFee = 600
        schemeInput.tripsPerYear = 5
        let schemes = [
            MileageCompareScheme(id: "s1", name: "方案甲", input: schemeInput),
            MileageCompareScheme(id: "s2", name: "方案乙", input: MileageCompareInput()),
        ]
        MileageCompareStore.saveSchemes(schemes, defaults: defaults)
        precondition(MileageCompareStore.loadSchemes(defaults: defaults) == schemes)

        MileageCompareStore.saveInput(schemeInput, defaults: defaults)
        precondition(MileageCompareStore.loadInput(defaults: defaults) == schemeInput)

        defaults.set(Data("broken".utf8), forKey: "mileageCompare.lastInput.v1")
        precondition(MileageCompareStore.loadInput(defaults: defaults) == MileageCompareInput())
        defaults.set(Data("broken".utf8), forKey: "mileageCompare.programs.v1")
        precondition(MileageCompareStore.loadPrograms(defaults: defaults) == MileageAwardCatalog.builtin)
    }
}
