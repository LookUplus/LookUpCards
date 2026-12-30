import SwiftUI

struct MileageCompareView: View {
    let embedded: Bool
    @State private var programs: [MileageAwardProgram]
    @State private var routes: [MileageSavedRoute]
    @State private var schemes: [MileageCompareScheme]

    @State private var selectedProgramID: String
    @State private var roundTrip: Bool
    @State private var ratioText: String
    @State private var feeText: String
    @State private var hasRigidFee: Bool
    @State private var annualText: String
    @State private var tripsText: String
    @State private var milesText: String
    @State private var ticketText: String
    @State private var valueText: String

    @State private var distanceText = ""
    @State private var onlyMatched = false
    @State private var activeGroup = ""
    @State private var pickedBandID: String?
    @State private var lastAutoMiles: String?
    @State private var pickedEstimatedRoundTrip = false
    @State private var onlyCurrentRoutes = true

    @State private var showingLibrary = false
    @State private var routePromptOpen = false
    @State private var editingRoute: MileageSavedRoute?
    @State private var schemePromptOpen = false

    private static let programKey = "mileageCompare.programID"
    private static let roundTripKey = "mileageCompare.roundTrip"

    init(embedded: Bool = false) {
        self.embedded = embedded
        let loadedPrograms = MileageCompareStore.loadPrograms()
        let savedPID = UserDefaults.standard.string(forKey: Self.programKey) ?? ""
        let initialPID = loadedPrograms.contains(where: { $0.id == savedPID })
            ? savedPID : (loadedPrograms.first?.id ?? "")
        let saved = MileageCompareStore.loadInput()

        _programs = State(initialValue: loadedPrograms)
        _routes = State(initialValue: MileageCompareStore.loadRoutes())
        _schemes = State(initialValue: MileageCompareStore.loadSchemes())
        _selectedProgramID = State(initialValue: initialPID)
        _roundTrip = State(initialValue: UserDefaults.standard.bool(forKey: Self.roundTripKey))
        _ratioText = State(initialValue: Self.trimNumber(saved.ratioSpend))
        _feeText = State(initialValue: Self.trimNumber(saved.feePercent))
        _hasRigidFee = State(initialValue: saved.hasRigidFee)
        _annualText = State(initialValue: Self.trimNumber(saved.annualFee))
        _tripsText = State(initialValue: String(saved.tripsPerYear))
        _milesText = State(initialValue: String(saved.miles))
        _ticketText = State(initialValue: Self.trimNumber(saved.ticketPrice))
        _valueText = State(initialValue: Self.trimNumber(saved.valuePer10k))
        _activeGroup = State(initialValue: loadedPrograms.first(where: { $0.id == initialPID })?.groups.first ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading
            parametersCard
            resultCard
            awardChartCard
            routesCard
            schemesCard
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .sheet(isPresented: $showingLibrary) {
            MileageAwardLibrarySheet(programs: $programs, onPersist: { updated in
                MileageCompareStore.savePrograms(updated)
            })
            .onDisappear {
                let reloaded = MileageCompareStore.loadPrograms()
                if !reloaded.contains(where: { $0.id == selectedProgramID }) {
                    selectedProgramID = reloaded.first?.id ?? ""
                }
            }
        }
        .sheet(isPresented: $routePromptOpen) {
            TextPromptSheet(title: "存为常用航线 / 常用里程需求",
                            fieldLabel: "名称（例如：上海-东京 国泰经济单程）",
                            initialValue: suggestedRouteName,
                            confirmTitle: "保存") { name in
                let miles = parsedInt(milesText)
                guard miles > 0 else { return }
                routes.append(MileageSavedRoute(name: name, programID: selectedProgramID, miles: miles))
                MileageCompareStore.saveRoutes(routes)
            }
        }
        .sheet(item: $editingRoute) { route in
            RouteEditSheet(route: route) { updated in
                if let idx = routes.firstIndex(where: { $0.id == updated.id }) {
                    routes[idx] = updated
                    MileageCompareStore.saveRoutes(routes)
                }
            }
        }
        .sheet(isPresented: $schemePromptOpen) {
            TextPromptSheet(title: "保存当前参数为对比行",
                            fieldLabel: "方案名称",
                            initialValue: "\(ratioText):\(feeText.isEmpty ? "0" : feeText) · \(milesText)里程",
                            confirmTitle: "保存") { name in
                guard result.problem == nil else { return }
                schemes.append(MileageCompareScheme(name: name, input: currentInput))
                MileageCompareStore.saveSchemes(schemes)
            }
        }
        .onChange(of: selectedProgramID) { _, newID in
            UserDefaults.standard.set(newID, forKey: Self.programKey)
            pickedBandID = nil
            lastAutoMiles = nil
            pickedEstimatedRoundTrip = false
            distanceText = ""
            activeGroup = programs.first(where: { $0.id == newID })?.groups.first ?? ""
            if let program = programs.first(where: { $0.id == newID }) {
                valueText = String(program.defaultValuePer10k)
            }
        }
        .onChange(of: roundTrip) { _, newValue in
            UserDefaults.standard.set(newValue, forKey: Self.roundTripKey)
            if let bandID = pickedBandID,
               let band = selectedProgram?.bands.first(where: { $0.id == bandID }),
               let lastAutoMiles, milesText == lastAutoMiles {
                let next = String(band.miles(roundTrip: newValue))
                milesText = next
                self.lastAutoMiles = next
                pickedEstimatedRoundTrip = newValue && band.milesRoundTrip == nil
            } else {
                pickedEstimatedRoundTrip = false
            }
        }
        .onChange(of: ratioText) { _, _ in saveSnapshot() }
        .onChange(of: feeText) { _, _ in saveSnapshot() }
        .onChange(of: hasRigidFee) { _, _ in saveSnapshot() }
        .onChange(of: annualText) { _, _ in saveSnapshot() }
        .onChange(of: tripsText) { _, _ in saveSnapshot() }
        .onChange(of: milesText) { _, _ in saveSnapshot() }
        .onChange(of: ticketText) { _, _ in saveSnapshot() }
        .onChange(of: valueText) { _, _ in saveSnapshot() }
    }

    private var selectedProgram: MileageAwardProgram? {
        programs.first(where: { $0.id == selectedProgramID }) ?? programs.first
    }

    private var currentInput: MileageCompareInput {
        MileageCompareInput(
            ratioSpend: parsedDouble(ratioText, emptyFallback: 0),
            feePercent: parsedDouble(feeText, emptyFallback: 0),
            hasRigidFee: hasRigidFee,
            annualFee: parsedDouble(annualText, emptyFallback: 0),
            tripsPerYear: parsedInt(tripsText),
            miles: parsedInt(milesText),
            ticketPrice: parsedDouble(ticketText, emptyFallback: 0),
            valuePer10k: parsedDouble(valueText, emptyFallback: 0)
        )
    }

    private var result: MileageCompareResult {
        MileageCompareResult.evaluate(currentInput)
    }

    private var suggestedRouteName: String {
        let shortName = selectedProgram.map { String($0.name.prefix(4)) } ?? ""
        return "\(shortName)\(roundTrip ? "往返" : "单程") \(MileageCompareFormat.integer(parsedInt(milesText)))"
    }

    private func parsedDouble(_ text: String, emptyFallback: Double) -> Double {
        let cleaned = text.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: "％", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return emptyFallback }
        guard let value = Double(cleaned), value.isFinite else { return -1 }
        return value
    }

    private func parsedInt(_ text: String) -> Int {
        let value = parsedDouble(text, emptyFallback: 0)
        guard value.isFinite, value > 0, value <= 1_000_000_000 else { return 0 }
        return Int(value.rounded())
    }

    private func saveSnapshot() {
        let input = currentInput
        if MileageCompareResult.evaluate(input).problem == nil {
            MileageCompareStore.saveInput(input)
        }
    }

    private static func trimNumber(_ value: Double) -> String {
        if value.isFinite, value.rounded() == value, abs(value) < 1e15 { return String(Int(value)) }
        var text = String(format: "%.4f", value)
        while text.contains(".") && text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private static func perMileLabel(_ valuePerMile: Double) -> String {
        guard valuePerMile.isFinite, valuePerMile > 0 else { return "¥0" }
        var text = String(format: "%.4f", valuePerMile)
        while text.contains(".") && text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return "¥" + text
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) { headingText; Spacer(minLength: 18); libraryButton }
                VStack(alignment: .leading, spacing: 12) { headingText; libraryButton }
            }
        }
    }

    private var headingText: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !embedded {
                Text("里程对比").font(.system(size: 31, weight: .bold)).tracking(-0.6)
                    .foregroundStyle(Art.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(embedded ? "拖动滑块调好参数，或从下方兑换标准表点选里程。" : "联动累积比例、刚性年费与手续费，快速比较正价现金买票与里程换票。")
                .font(.subheadline).foregroundStyle(Art.muted)
        }
    }

    private var libraryButton: some View {
        Button { showingLibrary = true } label: {
            Label("航司兑换标准库", systemImage: "books.vertical")
        }
        .fixedSize()
        .controlSize(.large)
    }

    private func cardHeader(_ title: String, icon: String, trailing: String? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Art.warmInk)
                .frame(width: 32, height: 32)
                .background(Art.wash, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(Art.ink).fixedSize()
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(Art.muted)
            }
        }
    }

    private var parametersCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            cardHeader("联动参数", icon: "slider.horizontal.3", trailing: "滑块快调 · 输入框精填")

            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        airlinePicker; Spacer(minLength: 8); tripSegments
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        airlinePicker; tripSegments
                    }
                }
                if programs.isEmpty {
                    Text("标准库为空，请点击右上角「航司兑换标准库」新建条目或恢复默认库。")
                        .font(.caption).foregroundStyle(Art.warmInk)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(minimum: 190), spacing: 24, alignment: .top),
                               GridItem(.flexible(minimum: 190), spacing: 24, alignment: .top)],
                      alignment: .leading, spacing: 18) {
                SliderTextRow(title: "累积比例", text: $ratioText,
                              range: 1...50, step: 0.5, suffix: "元/里程",
                              presets: [5, 8, 10, 12, 15, 25],
                              caption: "每 \(ratioText.isEmpty ? "—" : ratioText) 元消费攒 1 里程（比例 X : 1 中的 X）")

                SliderTextRow(title: "手续费率", text: $feeText,
                              range: 0...3, step: 0.01, suffix: "%",
                              presets: [0, 0.38, 0.4, 0.5, 0.6, 1],
                              caption: "刷出里程所付手续费占消费额的比例")

                rigidFeeControl

                SliderTextRow(title: "所需里程", text: $milesText,
                              range: 1000...200000, step: 500, suffix: "里程",
                              presets: [6000, 12000, 25000, 50000],
                              caption: pickedEstimatedRoundTrip ? "本次填入值按单程×2 估算（官方未单列往返）" : "可从下方兑换表一键带出，也可直接拖动")

                SliderTextRow(title: "正价票价格", text: $ticketText,
                              range: 0...30000, step: 50, suffix: "元",
                              presets: [500, 800, 1200, 2000, 3500],
                              caption: "航司现金正价票价格，拖动实时看哪种买法划算")

                VStack(alignment: .leading, spacing: 6) {
                    SliderTextRow(title: "里程估值", text: $valueText,
                                  range: 100...2000, step: 10, suffix: "元/万",
                                  presets: [400, 500, 600, 800, 900],
                                  caption: "估值单位为元/万里程；每里程约 \(Self.perMileLabel(result.valuePerMile))")
                    if let program = selectedProgram {
                        Button("恢复该航司默认估值 \(program.defaultValuePer10k)/万") {
                            valueText = String(program.defaultValuePer10k)
                        }
                        .buttonStyle(.plain)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Art.lavender)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private var airlinePicker: some View {
        HStack(spacing: 8) {
            Text("航司计划").font(.subheadline.weight(.semibold)).foregroundStyle(Art.ink).fixedSize()
            Picker("航司计划", selection: $selectedProgramID) {
                ForEach(programs) { program in
                    Text(program.name).tag(program.id)
                }
            }
            .labelsHidden()
            .frame(minWidth: 210, idealWidth: 320, maxWidth: 370)
        }
    }

    private var tripSegments: some View {
        GlassSegments("行程", selection: $roundTrip,
                      options: [(false, "单程"), (true, "往返")])
            .accessibilityLabel("单程或往返")
    }

    private var rigidFeeControl: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("刚性年费").font(.subheadline.weight(.semibold)).foregroundStyle(Art.ink).fixedSize()
                Spacer(minLength: 4)
                GlassSegments("刚性年费", selection: $hasRigidFee,
                              options: [(false, "无"), (true, "有")])
                    .accessibilityLabel("是否有刚性年费")
            }
            if hasRigidFee {
                HStack(spacing: 8) {
                    Text("年费").font(.caption).foregroundStyle(Art.muted).frame(width: 28, alignment: .leading)
                    Slider(value: Binding(
                        get: { min(max(parsedDouble(annualText, emptyFallback: 0), 0), 3000) },
                        set: { annualText = String(Int($0.rounded())) }
                    ), in: 0...3000, step: 10).tint(Art.coral)
                    TextField("年费金额", text: $annualText)
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 64)
                    Text("元").font(.caption).foregroundStyle(Art.muted).fixedSize()
                }
                HStack(spacing: 8) {
                    Text("张数").font(.caption).foregroundStyle(Art.muted).frame(width: 28, alignment: .leading)
                    Slider(value: Binding(
                        get: { min(max(Double(parsedInt(tripsText)), 1), 20) },
                        set: { tripsText = String(Int($0.rounded())) }
                    ), in: 1...20, step: 1).tint(Art.coral)
                    TextField("每年张数", text: $tripsText)
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 64)
                    Text("张/年").font(.caption).foregroundStyle(Art.muted).fixedSize()
                }
                Text("每年用这张卡出 \(tripsText) 张里程票，每张摊年费 \(MileageCompareFormat.money(result.annualShareCents))")
                    .font(.caption2).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("年费摊 ¥0，不推高换票临界线。")
                        .font(.caption.weight(.medium)).foregroundStyle(Art.ink)
                    Text("可刷免但你打算硬交的卡，切到「有」按实际承担年费算更准。")
                        .font(.caption2).foregroundStyle(Art.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Art.canvas, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            cardHeader("正价买 vs 换里程 · 结果", icon: "arrow.left.arrow.right",
                       trailing: "按\(roundTrip ? "往返" : "单程") · \(MileageCompareFormat.integer(parsedInt(milesText))) 里程")

            if let problem = result.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Art.warmInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Art.wash, in: RoundedRectangle(cornerRadius: 12))
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 28) {
                        thresholdBlock
                        Divider().frame(height: 78)
                        ruleBlock
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        thresholdBlock
                        ruleBlock
                    }
                }

                verdictBanner

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], alignment: .leading, spacing: 10) {
                    metricTile("攒里程需消费", MileageCompareFormat.money(result.spendAmountCents),
                               sub: "所需里程 × 比例")
                    metricTile("手续费成本", MileageCompareFormat.money(result.feeCents),
                               sub: "消费额 × 手续费率")
                    metricTile("刚性年费摊", MileageCompareFormat.money(result.annualShareCents),
                               sub: hasRigidFee ? "年费 ÷ 出票张数" : "无刚性年费")
                    metricTile("每万里程成本", MileageCompareFormat.money(result.costPer10kCents),
                               sub: "资金总成本 ÷ 里程")
                }

                VStack(alignment: .leading, spacing: 11) {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            valuationTitle
                            Spacer(minLength: 8)
                            Text("每里程约 \(Self.perMileLabel(result.valuePerMile))")
                                .font(.caption).foregroundStyle(Art.muted)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            valuationTitle
                            Text("每里程约 \(Self.perMileLabel(result.valuePerMile))")
                                .font(.caption).foregroundStyle(Art.muted)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10)], alignment: .leading, spacing: 10) {
                        valuationTile("这批里程估值价值", MileageCompareFormat.money(result.estimatedValueCents), valueColor: Art.ink,
                                      sub: "\(valueText.isEmpty ? "0" : valueText) 元 / 万里程")
                        valuationTile("估值价值 − 资金成本", MileageCompareFormat.signedMoney(result.valueDiffCents),
                                      valueColor: result.valueDiffCents >= 0 ? Art.jade : Art.warmInk,
                                      sub: result.valueDiffCents >= 0 ? "估值高于资金成本" : "估值低于资金成本")
                        valuationTile("每万估值 − 每万成本", MileageCompareFormat.signedMoney(estimatedPer10kDiffCents),
                                      valueColor: estimatedPer10kDiffCents >= 0 ? Art.jade : Art.warmInk,
                                      sub: "估值 \(valueText.isEmpty ? "0" : valueText)/万 · 成本 \(MileageCompareFormat.money(result.costPer10kCents))/万")
                    }
                }
                .padding(14)
                .background(Art.coolWash.opacity(0.6), in: RoundedRectangle(cornerRadius: 13))

                Text("口径说明：临界正价票只含「手续费 + 刚性年费摊」资金成本，不计税费、不抵扣现金票返里程；里程估值单独在上方参考区展示，不与资金成本重复相加。比较时请让「正价票价格」与「所需里程」保持同为单程或同为往返。")
                    .font(.caption2).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private var valuationTitle: some View {
        Label("里程估值参考（独立口径）", systemImage: "sparkles")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Art.lavender)
            .fixedSize()
    }

    private var estimatedPer10kDiffCents: Int64 {
        let v = parsedDouble(valueText, emptyFallback: 0)
        guard v.isFinite else { return 0 }
        return Int64((v * 100 - Double(result.costPer10kCents)).rounded())
    }

    private var thresholdBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("临界正价票（里程票资金总成本）")
                .font(.subheadline.weight(.medium)).foregroundStyle(Art.muted)
            Text(MileageCompareFormat.money(result.totalCostCents))
                .font(.system(size: 42, weight: .bold)).tracking(-0.8)
                .monospacedDigit()
                .foregroundStyle(Art.ink)
            Text("手续费 \(MileageCompareFormat.money(result.feeCents)) ＋ 年费摊 \(MileageCompareFormat.money(result.annualShareCents))")
                .font(.caption).foregroundStyle(Art.muted)
        }
    }

    private var ruleBlock: some View {
        let threshold = MileageCompareFormat.money(result.totalCostCents)
        return VStack(alignment: .leading, spacing: 7) {
            Label("票价 < \(threshold)：现金买划算", systemImage: "banknote")
                .font(.callout.weight(.semibold)).foregroundStyle(Art.lavender)
            Label("票价 > \(threshold)：换里程划算", systemImage: "airplane")
                .font(.callout.weight(.semibold)).foregroundStyle(Art.jade)
            Text("等于 \(threshold) 时两者打平").font(.caption).foregroundStyle(Art.muted)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var verdictBanner: some View {
        let background: Color
        let tint: Color
        let title: String
        let icon: String
        let sub = "当前正价 \(MileageCompareFormat.money(result.ticketCents)) · 资金成本 \(MileageCompareFormat.money(result.totalCostCents))"
        switch result.verdict {
        case .cashWins:
            background = Art.coolWash; tint = Art.lavender; icon = "banknote.fill"
            title = "当前正价下，现金买票更划算（省 \(MileageCompareFormat.money(result.differenceCents))）"
        case .milesWins:
            background = Art.jade.opacity(0.15); tint = Art.jade; icon = "airplane.circle.fill"
            title = "当前正价下，换里程票更划算（省 \(MileageCompareFormat.money(result.differenceCents))）"
        case .tie:
            background = Art.wash; tint = Art.warmInk; icon = "equal.circle.fill"
            title = "当前正价与资金成本刚好打平"
        case .invalid:
            background = Art.wash; tint = Art.warmInk; icon = "exclamationmark.circle"
            title = "参数待完善"
        }
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sub).font(.caption).foregroundStyle(Art.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(background, in: RoundedRectangle(cornerRadius: 12))
    }

    private func metricTile(_ title: String, _ value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Art.muted)
            Text(value).font(.system(size: 19, weight: .bold)).foregroundStyle(Art.ink)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            Text(sub).font(.caption2).foregroundStyle(Art.muted).lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Art.canvas, in: RoundedRectangle(cornerRadius: 10))
    }

    private func valuationTile(_ title: String, _ value: String, valueColor: Color, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Art.muted)
            Text(value).font(.system(size: 19, weight: .bold)).foregroundStyle(valueColor)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            Text(sub).font(.caption2).foregroundStyle(Art.muted).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Art.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
    }

    private var awardChartCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    cardHeaderTitleOnly("航司兑换标准 · 点选带出", icon: "airplane.departure")
                    Spacer(minLength: 10)
                    chartHeaderButtons
                }
                VStack(alignment: .leading, spacing: 10) {
                    cardHeaderTitleOnly("航司兑换标准 · 点选带出", icon: "airplane.departure")
                    chartHeaderButtons
                }
            }

            if let program = selectedProgram {
                VStack(alignment: .leading, spacing: 7) {
                    Text(program.note)
                        .font(.caption).foregroundStyle(Art.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { sourceLinks(program); Spacer(minLength: 8); chartHint }
                        VStack(alignment: .leading, spacing: 5) { sourceLinks(program); chartHint }
                    }
                }

                if !program.groups.isEmpty {
                    HStack(spacing: 10) {
                        Text("航线范围").font(.subheadline.weight(.semibold)).foregroundStyle(Art.ink).fixedSize()
                        if let shortOptions = glassGroupOptions(for: program) {
                            GlassSegments("航线范围", selection: groupBinding(for: program), options: shortOptions)
                                .accessibilityLabel("航线范围")
                        } else {
                            Picker("航线范围", selection: groupBinding(for: program)) {
                                ForEach(program.groups, id: \.self) { group in
                                    Text(group).tag(group)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 330)
                        }
                        Spacer(minLength: 0)
                    }
                }

                if program.bands.isEmpty {
                    Label(program.mode == .dynamic
                          ? "该计划为动态定价或积分抵现，无统一固定表。请在上方直接拖动/输入所需里程，或存到下方「我的常用航线」；也可点上方「编辑 / 增删规则」为它添加自己的参考档位。"
                          : "该条目还没有规则行。点上方「编辑 / 增删规则」添加区间或区域档位，或在上方直接输入所需里程。",
                          systemImage: program.mode == .dynamic ? "sparkles" : "info.circle")
                        .font(.callout)
                        .foregroundStyle(Art.warmInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Art.wash, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    if program.mode == .distance {
                        distanceSearchRow(program: program)
                    }
                    bandGroupsList(program: program)
                }
            } else {
                Text("请先在上方「航司计划」选择一个条目。").font(.callout).foregroundStyle(Art.muted)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private func cardHeaderTitleOnly(_ title: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Art.warmInk)
                .frame(width: 32, height: 32)
                .background(Art.wash, in: RoundedRectangle(cornerRadius: 9))
            Text(title).font(.headline).foregroundStyle(Art.ink).fixedSize()
        }
    }

    private var chartHeaderButtons: some View {
        HStack(spacing: 8) {
            if let program = selectedProgram {
                Text(program.mode.label)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Art.coolWash, in: Capsule())
                    .foregroundStyle(Art.lavender)
            }
            Button("编辑 / 增删规则") { showingLibrary = true }
                .controlSize(.small)
                .fixedSize()
        }
    }

    private func sourceLinks(_ program: MileageAwardProgram) -> some View {
        HStack(spacing: 14) {
            if !program.verifiedDate.isEmpty {
                Text("核对日期 \(program.verifiedDate)").font(.caption2).foregroundStyle(Art.muted)
            }
            if let url = URL(string: program.sourceURL), url.scheme?.hasPrefix("http") == true {
                Link("查看来源 / 官网 ↗", destination: url)
                    .font(.caption2)
            }
        }
        .fixedSize()
    }

    private var chartHint: some View {
        Text("点舱位按钮填入所需里程（当前\(roundTrip ? "往返" : "单程")）")
            .font(.caption2).foregroundStyle(Art.muted)
            .fixedSize()
    }

    private func distanceSearchRow(program: MileageAwardProgram) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    distanceFieldLabel(program)
                    Spacer(minLength: 8)
                    matchToggle
                }
                VStack(alignment: .leading, spacing: 8) {
                    distanceFieldLabel(program)
                    matchToggle
                }
            }
            HStack(spacing: 6) {
                Text("快捷").font(.caption2).foregroundStyle(Art.muted)
                FlowLayout(spacing: 6) {
                    ForEach(distancePresets(for: program), id: \.self) { preset in
                        let label = Int(preset).formatted(.number)
                        Button(label) { distanceText = String(Int(preset)) }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Art.surface, in: RoundedRectangle(cornerRadius: 7))
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Art.stroke) }
                            .foregroundStyle(Art.ink)
                    }
                }
            }
            if let distance = distanceValue {
                let matches = program.matchingBands(distance: distance, group: effectiveGroup(for: program))
                if matches.isEmpty {
                    Text("航距 \(Int(distance)) \(program.unitLabel) 在当前范围没有匹配区间，可手填上方所需里程。")
                        .font(.caption).foregroundStyle(Art.warmInk)
                } else if Set(matches.map(\.label)).count > 1 {
                    Text("航距 \(Int(distance)) \(program.unitLabel) 同时匹配多个分区（浅蓝行），请按目的地选对应 Type（如日本选 Type 2）。")
                        .font(.caption).foregroundStyle(Art.lavender)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("已定位到「\(matches.first?.label ?? "")」（浅蓝行），点击对应舱位即可填入里程。")
                        .font(.caption).foregroundStyle(Art.lavender)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(Art.canvas, in: RoundedRectangle(cornerRadius: 11))
    }

    private func distanceFieldLabel(_ program: MileageAwardProgram) -> some View {
        HStack(spacing: 8) {
            Text("航距定位").font(.subheadline.weight(.medium)).foregroundStyle(Art.ink).fixedSize()
            TextField("输入航距", text: $distanceText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 100)
            Text(program.unitLabel).font(.caption).foregroundStyle(Art.muted).fixedSize()
        }
    }

    private var matchToggle: some View {
        Toggle("只看匹配区间", isOn: $onlyMatched)
            .toggleStyle(.switch).controlSize(.small).tint(Art.coral).fixedSize()
    }

    private func distancePresets(for program: MileageAwardProgram) -> [Double] {
        program.unitLabel == "英里" ? [500, 750, 1500, 2750, 5000] : [800, 1200, 1600, 2000, 3000]
    }

    private var distanceValue: Double? {
        let text = distanceText.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let value = Double(text), value > 0, value.isFinite else { return nil }
        return value
    }

    private func groupBinding(for program: MileageAwardProgram) -> Binding<String> {
        Binding(
            get: { activeGroup.isEmpty ? (program.groups.first ?? "") : activeGroup },
            set: { activeGroup = $0; pickedBandID = nil }
        )
    }

    private func shortGroupLabel(_ group: String) -> String {
        if group.contains("国内") { return "国内" }
        if group.contains("港澳台") { return "国际港澳" }
        if group.contains("国际") { return "国际" }
        return String(group.prefix(4))
    }

    private func glassGroupOptions(for program: MileageAwardProgram) -> [(String, String)]? {
        let pairs = program.groups.map { ($0, shortGroupLabel($0)) }
        let labels = pairs.map(\.1)
        guard pairs.allSatisfy({ !$0.1.isEmpty && $0.1.count <= 4 }), Set(labels).count == labels.count else {
            return nil
        }
        return pairs
    }

    private func effectiveGroup(for program: MileageAwardProgram) -> String? {
        guard !program.groups.isEmpty else { return nil }
        return activeGroup.isEmpty ? program.groups.first : activeGroup
    }

    private func bandGroupsList(program: MileageAwardProgram) -> some View {
        let groupFilter = effectiveGroup(for: program)
        let filteredBands = program.bands.filter { groupFilter == nil || $0.group.isEmpty || $0.group == groupFilter }
        let ordered = orderedLabelGroups(filteredBands)
        let distance = program.mode == .distance ? distanceValue : nil
        let visible = onlyMatched && distance != nil
            ? ordered.filter { item in item.bands.contains { $0.matches(distance: distance!) } }
            : ordered

        return VStack(alignment: .leading, spacing: 8) {
            if visible.isEmpty {
                Text("当前筛选下没有匹配档位，可关闭「只看匹配区间」或直接手填里程。")
                    .font(.caption).foregroundStyle(Art.muted)
            }
            ForEach(visible) { group in
                let highlighted = rowHighlight(group: group, distance: distance)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        bandGroupLabel(group)
                            .frame(width: 165, alignment: .topLeading)
                        chipsRow(group, distance: distance)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        bandGroupLabel(group)
                        chipsRow(group, distance: distance)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(highlighted ? Art.coolWash.opacity(0.7) : Art.canvas,
                            in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func bandGroupLabel(_ group: LabelGroup) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(group.label)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Art.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let note = group.bands.first(where: { !$0.note.isEmpty })?.note {
                Text(note)
                    .font(.caption2).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chipsRow(_ group: LabelGroup, distance: Double?) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(group.bands) { band in
                bandChip(band, distance: distance)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowHighlight(group: LabelGroup, distance: Double?) -> Bool {
        guard let distance else { return false }
        return group.bands.contains { $0.matches(distance: distance) }
    }

    private func bandChip(_ band: MileageAwardBand, distance: Double?) -> some View {
        let value = band.miles(roundTrip: roundTrip)
        let isPicked = pickedBandID == band.id
        let isMatch = distance.map { band.matches(distance: $0) } ?? false
        return Button {
            let next = String(value)
            milesText = next
            lastAutoMiles = next
            pickedBandID = band.id
            pickedEstimatedRoundTrip = roundTrip && band.milesRoundTrip == nil
        } label: {
            Text("\(MileageAwardProgram.shortCabin(band.cabin)) \(MileageCompareFormat.integer(value))")
                .font(.callout.weight(isPicked ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(isPicked ? Art.wash : (isMatch ? Art.coolWash : Art.surface),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isPicked ? Art.coral : (isMatch ? Art.lavender.opacity(0.65) : Art.stroke),
                                      lineWidth: isPicked ? 1.6 : 1)
                }
                .foregroundStyle(isPicked ? Art.warmInk : (isMatch ? Art.lavender : Art.ink))
        }
        .buttonStyle(.plain)
        .help(band.milesRoundTrip != nil || !roundTrip ? "点击填入所需里程" : "官方未单列往返值，按单程×2 估算")
    }

    private struct LabelGroup: Identifiable {
        let label: String
        let bands: [MileageAwardBand]
        var id: String { label }
    }

    private func orderedLabelGroups(_ bands: [MileageAwardBand]) -> [LabelGroup] {
        var labels: [String] = []
        var map: [String: [MileageAwardBand]] = [:]
        for band in bands {
            if map[band.label] == nil { labels.append(band.label) }
            map[band.label, default: []].append(band)
        }
        return labels.map { LabelGroup(label: $0, bands: map[$0] ?? []) }
    }

    private var routesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader("我的常用航线", icon: "bookmark")

            ViewThatFits(in: .horizontal) {
                HStack {
                    onlyCurrentToggle
                    Spacer(minLength: 8)
                    saveRouteButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    onlyCurrentToggle
                    saveRouteButton
                }
            }

            let visible = routes.filter { !onlyCurrentRoutes || $0.programID == selectedProgramID || $0.programID == nil }
            if visible.isEmpty {
                Text("还没有记录。动态航司（如美联航、达美、东航随心兑等）查到所需里程后点「保存当前里程」，下次一键填入；也可把往返常飞组合存下来。")
                    .font(.caption).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(visible) { route in
                        HStack(spacing: 0) {
                            Button {
                                milesText = String(route.miles)
                                lastAutoMiles = nil
                                pickedBandID = nil
                                pickedEstimatedRoundTrip = false
                            } label: {
                                Text("\(route.name) · \(MileageCompareFormat.integer(route.miles))")
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                    .padding(.leading, 10).padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                            Button {
                                routes.removeAll { $0.id == route.id }
                                MileageCompareStore.saveRoutes(routes)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .foregroundStyle(Art.muted)
                            }
                            .buttonStyle(.plain)
                            .help("删除该常用航线")
                        }
                        .background(Art.canvas, in: Capsule())
                        .overlay { Capsule().strokeBorder(Art.stroke) }
                        .foregroundStyle(Art.ink)
                        .help("点击填入里程；右键可编辑名称或里程")
                        .contextMenu {
                            Button("载入里程") {
                                milesText = String(route.miles)
                                lastAutoMiles = nil
                                pickedBandID = nil
                                pickedEstimatedRoundTrip = false
                            }
                            Button("编辑名称与里程…") { editingRoute = route }
                            Divider()
                            Button("删除常用航线", role: .destructive) {
                                routes.removeAll { $0.id == route.id }
                                MileageCompareStore.saveRoutes(routes)
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private var onlyCurrentToggle: some View {
        Toggle("只显示当前航司相关", isOn: $onlyCurrentRoutes)
            .font(.caption).toggleStyle(.switch).controlSize(.small).tint(Art.coral).fixedSize()
    }

    private var saveRouteButton: some View {
        Button { routePromptOpen = true } label: {
            Label("保存当前里程", systemImage: "plus")
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(parsedInt(milesText) <= 0)
    }

    private var schemesCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    cardHeaderTitleOnly("多方案对比", icon: "square.stack.3d.up")
                    Spacer(minLength: 10)
                    schemeButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    cardHeaderTitleOnly("多方案对比", icon: "square.stack.3d.up")
                    schemeButtons
                }
            }

            Text("每行独立算临界成本，右侧结论统一按上方当前正价 \(MileageCompareFormat.money(result.ticketCents)) 实时比较。")
                .font(.caption).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)

            if schemes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("还没有对比行。先加一套常见组合试试，或调好上方参数后点「把当前参数存为对比行」：")
                        .font(.caption).foregroundStyle(Art.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    FlowLayout(spacing: 8) {
                        Button("＋ 10:1 · 0.38%") { addPresetScheme("10:1 · 0.38%", ratio: 10, fee: 0.38, rigid: false) }
                        Button("＋ 12:1 · 0 手续费") { addPresetScheme("12:1 · 0 手续费", ratio: 12, fee: 0, rigid: false) }
                        Button("＋ 25:1 · 刚性年费") { addPresetScheme("25:1 · 年费480摊4张", ratio: 25, fee: 0, rigid: true) }
                    }
                    .controlSize(.small)
                }
            } else {
                ForEach(schemes) { scheme in
                    schemeRow(scheme)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private var schemeButtons: some View {
        HStack(spacing: 8) {
            if !schemes.isEmpty {
                Menu("添加预设") {
                    Button("10:1 · 0.38% 手续费") { addPresetScheme("10:1 · 0.38%", ratio: 10, fee: 0.38, rigid: false) }
                    Button("12:1 · 0 手续费") { addPresetScheme("12:1 · 0 手续费", ratio: 12, fee: 0, rigid: false) }
                    Button("25:1 · 刚性年费 ¥480/4张") { addPresetScheme("25:1 · 年费480摊4张", ratio: 25, fee: 0, rigid: true) }
                }
                .controlSize(.small)
                .fixedSize()
            }
            Button { schemePromptOpen = true } label: {
                Label("存当前参数", systemImage: "plus")
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(result.problem != nil)
        }
    }

    private func schemeRow(_ scheme: MileageCompareScheme) -> some View {
        let schemeResult = MileageCompareResult.evaluate(scheme.input)
        let ticketCents = result.problem == nil ? result.ticketCents : schemeResult.ticketCents
        let diff = abs(ticketCents - schemeResult.totalCostCents)
        let verdictText: String
        let verdictColor: Color
        if schemeResult.problem != nil {
            verdictText = "参数有误"; verdictColor = Art.warmInk
        } else if ticketCents < schemeResult.totalCostCents {
            verdictText = "现金买省 \(MileageCompareFormat.money(diff))"; verdictColor = Art.lavender
        } else if ticketCents > schemeResult.totalCostCents {
            verdictText = "换里程省 \(MileageCompareFormat.money(diff))"; verdictColor = Art.jade
        } else {
            verdictText = "刚好打平"; verdictColor = Art.warmInk
        }

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                schemeInfo(scheme)
                schemeNumbers(schemeResult, verdictText: verdictText, verdictColor: verdictColor)
                schemeActions(scheme)
            }
            VStack(alignment: .leading, spacing: 10) {
                schemeInfo(scheme)
                HStack { schemeNumbers(schemeResult, verdictText: verdictText, verdictColor: verdictColor); Spacer(); schemeActions(scheme) }
            }
        }
        .padding(12)
        .background(Art.canvas, in: RoundedRectangle(cornerRadius: 11))
    }

    private func schemeInfo(_ scheme: MileageCompareScheme) -> some View {
        let r = MileageCompareResult.evaluate(scheme.input)
        return VStack(alignment: .leading, spacing: 4) {
            Text(scheme.name).font(.subheadline.weight(.semibold)).foregroundStyle(Art.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(MileageCompareFormat.number(scheme.input.ratioSpend)):1 比例 · 手续费 \(MileageCompareFormat.number(scheme.input.feePercent))% · \(scheme.input.hasRigidFee ? "年费¥\(MileageCompareFormat.number(scheme.input.annualFee))/\(scheme.input.tripsPerYear)张" : "无刚性年费") · \(MileageCompareFormat.integer(scheme.input.miles)) 里程")
                .font(.caption).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("每万资金成本 \(MileageCompareFormat.money(r.costPer10kCents)) · 估值 \(MileageCompareFormat.number(scheme.input.valuePer10k))/万")
                .font(.caption2).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func schemeNumbers(_ schemeResult: MileageCompareResult, verdictText: String, verdictColor: Color) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text("临界 \(MileageCompareFormat.money(schemeResult.totalCostCents))")
                .font(.headline).monospacedDigit().foregroundStyle(Art.ink).fixedSize()
            Text(verdictText).font(.caption.weight(.medium)).foregroundStyle(verdictColor).fixedSize()
        }
    }

    private func schemeActions(_ scheme: MileageCompareScheme) -> some View {
        HStack(spacing: 6) {
            Button("载入") { loadScheme(scheme.input) }
                .controlSize(.small)
            Button("删除", role: .destructive) {
                schemes.removeAll { $0.id == scheme.id }
                MileageCompareStore.saveSchemes(schemes)
            }
            .controlSize(.small)
        }
        .fixedSize()
    }

    private func addPresetScheme(_ name: String, ratio: Double, fee: Double, rigid: Bool) {
        var draft = currentInput
        draft.ratioSpend = ratio
        draft.feePercent = fee
        draft.hasRigidFee = rigid
        schemes.append(MileageCompareScheme(name: name, input: draft))
        MileageCompareStore.saveSchemes(schemes)
    }

    private func loadScheme(_ input: MileageCompareInput) {
        ratioText = Self.trimNumber(input.ratioSpend)
        feeText = Self.trimNumber(input.feePercent)
        hasRigidFee = input.hasRigidFee
        annualText = Self.trimNumber(input.annualFee)
        tripsText = String(input.tripsPerYear)
        milesText = String(input.miles)
        valueText = Self.trimNumber(input.valuePer10k)
        lastAutoMiles = nil
        pickedBandID = nil
        pickedEstimatedRoundTrip = false
    }
}

private struct SliderTextRow: View {
    let title: String
    @Binding var text: String
    let range: ClosedRange<Double>
    let step: Double
    let suffix: String
    var presets: [Double] = []
    var caption: String? = nil

    private var sliderValue: Double {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = Double(cleaned) ?? range.lowerBound
        guard parsed.isFinite else { return range.lowerBound }
        return min(max(parsed, range.lowerBound), range.upperBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Art.ink).fixedSize()
                Spacer(minLength: 4)
                TextField(title, text: $text)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 76)
                Text(suffix).font(.caption).foregroundStyle(Art.muted).fixedSize()
            }
            Slider(value: Binding(
                get: { sliderValue },
                set: { text = Self.formatSlider($0, step: step) }
            ), in: range, step: step)
            .tint(Art.coral)
            if !presets.isEmpty {
                HStack(spacing: 5) {
                    ForEach(presets, id: \.self) { preset in
                        let formatted = Self.formatSlider(preset, step: step)
                        let active = text == formatted
                        Button(formatted) { text = formatted }
                            .buttonStyle(.plain)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(active ? Art.wash : Art.canvas, in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(active ? Art.coral.opacity(0.45) : Art.stroke, lineWidth: 1)
                            }
                            .foregroundStyle(active ? Art.warmInk : Art.ink)
                    }
                    Spacer(minLength: 0)
                }
            }
            if let caption {
                Text(caption).font(.caption2).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func formatSlider(_ value: Double, step: Double) -> String {
        if step >= 1 { return String(Int(value.rounded())) }
        let decimals = step >= 0.1 ? 1 : (step >= 0.01 ? 2 : 3)
        var text = String(format: "%.\(decimals)f", value)
        while text.contains(".") && text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                widest = max(widest, x - spacing)
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        widest = max(widest, x > 0 ? x - spacing : 0)
        let width = proposal.width != nil ? min(widest, maxWidth) : widest
        return CGSize(width: max(0, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct TextPromptSheet: View {
    let title: String
    let fieldLabel: String
    let confirmTitle: String
    let onSave: (String) -> Void

    @State private var value: String
    @Environment(\.dismiss) private var dismiss

    init(title: String, fieldLabel: String, initialValue: String,
         confirmTitle: String = "保存", onSave: @escaping (String) -> Void) {
        self.title = title
        self.fieldLabel = fieldLabel
        self.confirmTitle = confirmTitle
        self.onSave = onSave
        _value = State(initialValue: initialValue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Art.ink)
            VStack(alignment: .leading, spacing: 6) {
                Text(fieldLabel).font(.caption).foregroundStyle(Art.muted)
                TextField(fieldLabel, text: $value)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirmTitle) { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 430)
    }

    private func submit() {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}

private struct MileageAwardLibrarySheet: View {
    @Binding var programs: [MileageAwardProgram]
    let onPersist: ([MileageAwardProgram]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var search = ""
    @State private var filterIndex = 0
    @State private var editingBand: MileageAwardBand?
    @State private var bandSheetOpen = false
    @State private var confirmResetAll = false
    @State private var confirmDeleteProgram = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("航司兑换标准库").font(.title2.weight(.bold)).foregroundStyle(Art.ink)
                    Text("内置表可改参数与规则行、恢复默认；也可自建条目。")
                        .font(.caption).foregroundStyle(Art.muted)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .background(Art.surface)

            Divider()

            HStack(spacing: 0) {
                VStack(spacing: 10) {
                    TextField("搜索航司或计划", text: $search)
                        .textFieldStyle(.roundedBorder)
                    Picker("筛选", selection: $filterIndex) {
                        Text("全部").tag(0)
                        Text("国内").tag(1)
                        Text("国际").tag(2)
                        Text("自建").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    List(selection: $selectedID) {
                        ForEach(filteredPrograms) { program in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(program.name).font(.callout.weight(.medium)).lineLimit(2)
                                Text("\(program.mode.label) · \(program.isCustom ? "自建" : "内置")")
                                    .font(.caption2).foregroundStyle(Art.muted)
                            }
                            .tag(program.id)
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)

                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            Button("新建条目") { createProgram() }.controlSize(.small)
                            Button("复制副本") { duplicateSelected() }.controlSize(.small)
                                .disabled(selectedProgram == nil)
                        }
                        Button("恢复官方默认库…") { confirmResetAll = true }
                            .controlSize(.small)
                            .foregroundStyle(Art.warmInk)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(14)
                .frame(width: 290)
                .background(Art.sidebar)

                Divider()

                Group {
                    if let binding = selectedProgramBinding {
                        ProgramDetailEditor(
                            program: binding,
                            onEditBand: { band in
                                editingBand = band
                                bandSheetOpen = true
                            },
                            onNewBand: {
                                editingBand = nil
                                bandSheetOpen = true
                            },
                            onDeleteProgram: { confirmDeleteProgram = true }
                        )
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "airplane").font(.largeTitle).foregroundStyle(Art.muted)
                            Text("选择左侧一个条目进行编辑，或新建自定义条目。").foregroundStyle(Art.muted)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(Art.canvas)
            }
        }
        .frame(minWidth: 920, idealWidth: 980, minHeight: 600, idealHeight: 680)
        .onAppear {
            if selectedID == nil || !programs.contains(where: { $0.id == selectedID }) {
                selectedID = programs.first?.id
            }
        }
        .sheet(isPresented: $bandSheetOpen) {
            BandDraftSheet(band: editingBand, programMode: selectedProgram?.mode ?? .distance) { band in
                guard let id = selectedID, let index = programs.firstIndex(where: { $0.id == id }) else { return }
                var updated = programs[index]
                if let bandIndex = updated.bands.firstIndex(where: { $0.id == band.id }) {
                    updated.bands[bandIndex] = band
                } else {
                    updated.bands.append(band)
                }
                programs[index] = updated
                onPersist(programs)
            }
        }
        .confirmationDialog("恢复官方默认库？", isPresented: $confirmResetAll, titleVisibility: .visible) {
            Button("恢复官方条目（保留我的自建条目）") {
                programs = MileageAwardCatalog.builtin + programs.filter(\.isCustom)
                onPersist(programs)
                selectedID = programs.first?.id
            }
            Button("全部重置为出厂官方库（清空自建）", role: .destructive) {
                programs = MileageAwardCatalog.builtin
                onPersist(programs)
                selectedID = programs.first?.id
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("「保留自建」用官方原版替换所有内置条目并保留自建条目；「全部重置」恢复初始官方默认库。")
        }
        .confirmationDialog("删除该航司条目？", isPresented: $confirmDeleteProgram, titleVisibility: .visible) {
            Button("删除条目", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("内置条目删除后可通过「恢复官方默认库」找回。")
        }
    }

    private var filteredPrograms: [MileageAwardProgram] {
        programs.filter { program in
            let matchFilter: Bool
            switch filterIndex {
            case 1: matchFilter = program.isDomestic
            case 2: matchFilter = !program.isDomestic
            case 3: matchFilter = program.isCustom
            default: matchFilter = true
            }
            let matchSearch = search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || program.name.localizedCaseInsensitiveContains(search)
                || program.note.localizedCaseInsensitiveContains(search)
            return matchFilter && matchSearch
        }
    }

    private var selectedProgram: MileageAwardProgram? {
        guard let selectedID else { return programs.first }
        return programs.first(where: { $0.id == selectedID })
    }

    private var selectedProgramBinding: Binding<MileageAwardProgram>? {
        guard let program = selectedProgram,
              let index = programs.firstIndex(where: { $0.id == program.id }) else { return nil }
        return Binding(
            get: { programs[index] },
            set: { newValue in
                programs[index] = newValue
                onPersist(programs)
            }
        )
    }

    private func createProgram() {
        let id = "custom-" + UUID().uuidString
        let nextPriority = (programs.map(\.priority).max() ?? 100) + 1
        let program = MileageAwardProgram(
            id: id, name: "自定义里程计划", isDomestic: true, mode: .distance, unitLabel: "公里",
            priority: nextPriority, defaultValuePer10k: 600, verifiedDate: "自定义",
            sourceURL: "", note: "自建条目：可添加区间或区域规则行，点击即可带出里程。",
            bands: [], isCustom: true
        )
        programs.append(program)
        onPersist(programs)
        search = ""
        filterIndex = 0
        selectedID = id
    }

    private func duplicateSelected() {
        guard var copy = selectedProgram else { return }
        let newID = "custom-" + UUID().uuidString
        copy.id = newID
        copy.name += "（副本）"
        copy.isCustom = true
        copy.priority = (programs.map(\.priority).max() ?? 100) + 1
        copy.bands = copy.bands.map { band in
            var b = band
            b.id = newID + "|" + band.id
            return b
        }
        programs.append(copy)
        onPersist(programs)
        selectedID = newID
    }

    private func deleteSelected() {
        guard let id = selectedID ?? selectedProgram?.id else { return }
        programs.removeAll { $0.id == id }
        onPersist(programs)
        selectedID = programs.first?.id
    }
}

private struct ProgramDetailEditor: View {
    @Binding var program: MileageAwardProgram
    let onEditBand: (MileageAwardBand) -> Void
    let onNewBand: () -> Void
    let onDeleteProgram: () -> Void

    @State private var confirmResetOne = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Text(program.isCustom ? "自建条目" : "内置官方条目")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Art.coolWash, in: Capsule())
                        .foregroundStyle(Art.lavender)
                    Spacer()
                    if !program.isCustom,
                       MileageAwardCatalog.builtin.contains(where: { $0.id == program.id }) {
                        Button("恢复该航司官方默认…") { confirmResetOne = true }
                            .controlSize(.small)
                    }
                    Button("删除条目…", role: .destructive, action: onDeleteProgram)
                        .controlSize(.small)
                }

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 11) {
                    GridRow {
                        Text("名称").font(.subheadline).foregroundStyle(Art.muted)
                        TextField("名称", text: $program.name).textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("规则类型").font(.subheadline).foregroundStyle(Art.muted)
                        HStack(spacing: 10) {
                            Picker("规则类型", selection: Binding(
                                get: { program.mode },
                                set: { newMode in
                                    program.mode = newMode
                                    if newMode == .distance, program.unitLabel.isEmpty { program.unitLabel = "公里" }
                                    if newMode != .distance { program.unitLabel = "" }
                                }
                            )) {
                                ForEach(MileageAwardMode.allCases, id: \.self) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 145)
                            if program.mode == .distance {
                                TextField("单位", text: $program.unitLabel)
                                    .textFieldStyle(.roundedBorder).frame(width: 76)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    GridRow {
                        Text("分类").font(.subheadline).foregroundStyle(Art.muted)
                        Toggle("国内航线表（未勾选为国际及港澳台表）", isOn: $program.isDomestic).tint(Art.coral)
                    }
                    GridRow {
                        Text("默认估值").font(.subheadline).foregroundStyle(Art.muted)
                        HStack {
                            TextField("元/万里程", value: $program.defaultValuePer10k, format: .number)
                                .textFieldStyle(.roundedBorder).frame(width: 90)
                            Text("元 / 万里程").font(.caption).foregroundStyle(Art.muted)
                            Spacer(minLength: 0)
                        }
                    }
                    GridRow {
                        Text("核对日期").font(.subheadline).foregroundStyle(Art.muted)
                        TextField("如 2026-12-30 或 自定义", text: $program.verifiedDate)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("来源链接").font(.subheadline).foregroundStyle(Art.muted)
                        HStack {
                            TextField("https://…（可留空）", text: $program.sourceURL)
                                .textFieldStyle(.roundedBorder)
                            if let url = URL(string: program.sourceURL), url.scheme?.hasPrefix("http") == true {
                                Link("打开 ↗", destination: url).font(.caption).fixedSize()
                            }
                        }
                    }
                    GridRow {
                        Text("说明").font(.subheadline).foregroundStyle(Art.muted)
                        TextField("规则说明", text: $program.note, axis: .vertical)
                            .textFieldStyle(.roundedBorder).lineLimit(2...5)
                    }
                }

                Divider()

                HStack {
                    Text("规则行（\(program.bands.count)）").font(.headline).foregroundStyle(Art.ink)
                    Spacer()
                    Button(action: onNewBand) { Label("添加规则行", systemImage: "plus") }
                        .controlSize(.small)
                }
                Text("距离表按「下限 < 航距 ≤ 上限」匹配（下限留空不限小、上限留空不限大）；官方往返留空时，往返按单程×2 估算。")
                    .font(.caption).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if program.bands.isEmpty {
                    Text(program.mode == .dynamic ? "动态/抵现条目通常无需规则行；也可添加你自己的参考档位，添加后主界面同样可点选带出。" : "暂无规则行，点「添加规则行」新增。")
                        .font(.caption).foregroundStyle(Art.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(program.bands) { band in
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    if !band.group.isEmpty {
                                        Text(band.group).font(.caption2)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Art.coolWash, in: Capsule())
                                            .foregroundStyle(Art.lavender)
                                    }
                                    Text("\(band.label) · \(band.cabin)")
                                        .font(.callout.weight(.medium)).foregroundStyle(Art.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Text(bandSummary(band))
                                    .font(.caption).foregroundStyle(Art.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button("编辑") { onEditBand(band) }.controlSize(.small).fixedSize()
                            Button("删除", role: .destructive) {
                                program.bands.removeAll { $0.id == band.id }
                            }
                            .controlSize(.small).fixedSize()
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Art.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(22)
        }
        .confirmationDialog("恢复该航司官方默认？", isPresented: $confirmResetOne, titleVisibility: .visible) {
            Button("恢复官方默认") {
                if let official = MileageAwardCatalog.builtin.first(where: { $0.id == program.id }) {
                    var restored = official
                    restored.priority = program.priority
                    program = restored
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会覆盖你对该条目的说明、估值与规则行修改。")
        }
    }

    private func bandSummary(_ band: MileageAwardBand) -> String {
        var parts: [String] = []
        if band.minValue != nil || band.maxValue != nil {
            let lo = band.minValue.map { String(Int($0)) } ?? "不限"
            let hi = band.maxValue.map { String(Int($0)) } ?? "不限"
            parts.append("航距 \(lo) < d ≤ \(hi)")
        }
        parts.append("单程 \(MileageCompareFormat.integer(band.milesOneWay))")
        if let rt = band.milesRoundTrip {
            parts.append("往返 \(MileageCompareFormat.integer(rt))")
        } else {
            parts.append("往返按单程×2")
        }
        return parts.joined(separator: " · ")
    }
}

private struct BandDraftSheet: View {
    let band: MileageAwardBand?
    let programMode: MileageAwardMode
    let onSave: (MileageAwardBand) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var groupText: String
    @State private var labelText: String
    @State private var cabin: String
    @State private var minText: String
    @State private var maxText: String
    @State private var oneWayText: String
    @State private var roundTripText: String
    @State private var noteText: String

    init(band: MileageAwardBand?, programMode: MileageAwardMode,
         onSave: @escaping (MileageAwardBand) -> Void) {
        self.band = band
        self.programMode = programMode
        self.onSave = onSave
        _groupText = State(initialValue: band?.group ?? "")
        _labelText = State(initialValue: band?.label ?? "")
        _cabin = State(initialValue: band?.cabin ?? "经济舱")
        _minText = State(initialValue: band?.minValue.map { Self.clean($0) } ?? "")
        _maxText = State(initialValue: band?.maxValue.map { Self.clean($0) } ?? "")
        _oneWayText = State(initialValue: band.map { String($0.milesOneWay) } ?? "")
        _roundTripText = State(initialValue: band?.milesRoundTrip.map { String($0) } ?? "")
        _noteText = State(initialValue: band?.note ?? "")
    }

    private static func clean(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private var draft: (band: MileageAwardBand?, problem: String?) {
        let label = labelText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return (nil, "请填写区间名或区域名。") }
        func optionalNumber(_ text: String) -> Double? {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : Double(t)
        }
        if !minText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, optionalNumber(minText) == nil {
            return (nil, "航距下限需为数字或留空。")
        }
        if !maxText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, optionalNumber(maxText) == nil {
            return (nil, "航距上限需为数字或留空。")
        }
        let minV = optionalNumber(minText)
        let maxV = optionalNumber(maxText)
        if let minV, minV < 0 { return (nil, "航距下限不能为负。") }
        if let maxV, maxV <= 0 { return (nil, "航距上限需大于 0。") }
        if let minV, let maxV, maxV <= minV { return (nil, "航距上限需大于下限。") }

        guard let oneWay = Int(oneWayText.trimmingCharacters(in: .whitespacesAndNewlines)), oneWay > 0 else {
            return (nil, "单程所需里程需为正整数。")
        }
        let rtRaw = roundTripText.trimmingCharacters(in: .whitespacesAndNewlines)
        var roundTripMiles: Int? = nil
        if !rtRaw.isEmpty {
            guard let rt = Int(rtRaw), rt > 0 else { return (nil, "往返里程若填写需为正整数，留空则按单程×2。") }
            roundTripMiles = rt
        }
        let baseID = band?.id ?? "user|\(UUID().uuidString)"
        return (MileageAwardBand(
            id: baseID, group: groupText.trimmingCharacters(in: .whitespacesAndNewlines),
            label: label, cabin: cabin, minValue: minV, maxValue: maxV,
            milesOneWay: oneWay, milesRoundTrip: roundTripMiles,
            note: noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        ), nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(band == nil ? "添加规则行" : "编辑规则行")
                .font(.title3.weight(.semibold)).foregroundStyle(Art.ink)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("分组(可空)").foregroundStyle(Art.muted).font(.subheadline)
                    TextField("如 国内航线 / 国际及港澳台；留空不分组", text: $groupText)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text(programMode == .zone ? "区域名" : "区间名").foregroundStyle(Art.muted).font(.subheadline)
                    TextField(programMode == .zone ? "如 中国境内 → 日韩" : "如 801–1,200 公里", text: $labelText)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("舱位").foregroundStyle(Art.muted).font(.subheadline)
                    Picker("舱位", selection: $cabin) {
                        ForEach(mileageCabins, id: \.self) { item in
                            Text(item).tag(item)
                        }
                    }
                    .labelsHidden()
                }
                if programMode == .distance {
                    GridRow {
                        Text("航距下限(不含)").foregroundStyle(Art.muted).font(.subheadline)
                        TextField("留空无下限，如 800", text: $minText).textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("航距上限(含)").foregroundStyle(Art.muted).font(.subheadline)
                        TextField("留空无上限，如 1200", text: $maxText).textFieldStyle(.roundedBorder)
                    }
                }
                GridRow {
                    Text("单程里程").foregroundStyle(Art.muted).font(.subheadline)
                    TextField("正整数，如 13000", text: $oneWayText).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("官方往返").foregroundStyle(Art.muted).font(.subheadline)
                    TextField("可空；留空则往返按单程×2", text: $roundTripText).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("备注(可空)").foregroundStyle(Art.muted).font(.subheadline)
                    TextField("如代表城市或特殊说明", text: $noteText, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...3)
                }
            }

            if let problem = draft.problem {
                Text(problem).font(.caption).foregroundStyle(Art.warmInk)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if let value = draft.band {
                        onSave(value)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.band == nil)
            }
        }
        .padding(24)
        .frame(width: 500)
    }
}

private struct RouteEditSheet: View {
    let route: MileageSavedRoute
    let onSave: (MileageSavedRoute) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nameText: String
    @State private var milesText: String

    init(route: MileageSavedRoute, onSave: @escaping (MileageSavedRoute) -> Void) {
        self.route = route
        self.onSave = onSave
        _nameText = State(initialValue: route.name)
        _milesText = State(initialValue: String(route.miles))
    }

    private var parsedMiles: Int {
        let cleaned = milesText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value.isFinite, value > 0 else { return 0 }
        return Int(value.rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("编辑常用航线").font(.title3.weight(.semibold)).foregroundStyle(Art.ink)
            VStack(alignment: .leading, spacing: 6) {
                Text("名称").font(.caption).foregroundStyle(Art.muted)
                TextField("名称", text: $nameText)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
            }
            SliderTextRow(title: "所需里程", text: $milesText,
                          range: 1000...200000, step: 500, suffix: "里程",
                          presets: [6000, 12000, 25000, 50000])
            if nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parsedMiles <= 0 {
                Text("请填写名称，且里程需大于 0。").font(.caption).foregroundStyle(Art.warmInk)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    let name = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, parsedMiles > 0 else { return }
                    onSave(MileageSavedRoute(id: route.id, name: name, programID: route.programID, miles: parsedMiles))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parsedMiles <= 0)
            }
        }
        .padding(24)
        .frame(width: 430)
    }
}
