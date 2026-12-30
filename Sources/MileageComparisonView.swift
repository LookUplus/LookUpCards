import Charts
import SwiftUI

enum MileageText {
    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    static func money(_ value: Double, signed: Bool = false) -> String {
        let prefix = value < -0.005 ? "−" : (signed && value > 0.005 ? "+" : "")
        return prefix + "¥" + number(abs(value))
    }

    static func axis(_ value: Double) -> String {
        abs(value) >= 10_000 ? number(value / 10_000) + " 万" : number(value)
    }
}

struct MileageComparisonView: View {
    var embedded = false
    @EnvironmentObject private var library: CardLibrary
    @State private var edit: MileagePlan?
    @State private var removing: MileagePlan?
    @State private var hidden: Set<UUID> = []

    private var comparison: MileageComparison {
        library.data.mileageComparison ?? MileageExamples.comparison(cards: library.data.cards)
    }

    var body: some View {
        let model = comparison
        let results = model.plans.filter { $0.problem == nil }.enumerated().map { index, plan in
            MileageComparisonResult(plan: plan, spend: model.annualSpend, maximum: model.maximumSpend, index: index)
        }
        VStack(alignment: .leading, spacing: 17) {
            ViewThatFits(in: .horizontal) {
                HStack { heading; Spacer(minLength: 18); addMenu }
                VStack(alignment: .leading, spacing: 12) { heading; addMenu }
            }
            MileageSpendingControls(annualSpend: model.annualSpend, maximumSpend: model.maximumSpend) { spend, maximum in
                do {
                    try save {
                        $0.annualSpend = spend
                        $0.maximumSpend = maximum
                    }
                } catch { library.error = error.localizedDescription }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 274), spacing: 13, alignment: .topLeading)],
                      alignment: .leading, spacing: 13) {
                ForEach(results) { result in
                    MileageResultCard(result: result, maximumSpend: model.maximumSpend) {
                        edit = result.plan
                    } duplicate: {
                        var copied = result.plan
                        copied.id = UUID()
                        copied.title += "（副本）"
                        edit = copied
                    } remove: {
                        removing = result.plan
                    }
                }
            }
            if !results.isEmpty {
                chartPanel(results, model: model)
            }
            if model.plans.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "airplane.circle").font(.title2).foregroundStyle(Art.lavender)
                    Text("添加一套卡片组合开始测算。").foregroundStyle(Art.muted)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
            }
            ForEach(model.plans.filter { $0.problem != nil }) { plan in
                HStack {
                    Label(plan.title, systemImage: "exclamationmark.circle")
                    Spacer()
                    Button("修正参数") { edit = plan }
                }.padding(14).modifier(Panel())
            }
        }
        .sheet(item: $edit) { plan in
            MileagePlanEditor(plan: plan, cards: library.data.cards.filter { $0.kind == .credit },
                              referenceSpend: model.annualSpend) { updated in
                try save { model in
                    if let index = model.plans.firstIndex(where: { $0.id == updated.id }) {
                        model.plans[index] = updated
                    } else {
                        model.plans.append(updated)
                    }
                }
            }
        }
        .alert("删除方案？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { plan in
            Button("取消", role: .cancel) { removing = nil }
            Button("删除", role: .destructive) {
                do { try save { $0.plans.removeAll { $0.id == plan.id } } }
                catch { library.error = error.localizedDescription }
                removing = nil
            }
        } message: { plan in
            Text(plan.title)
        }
    }

    @ViewBuilder private var heading: some View {
        if embedded {
            Text("按预计年消费、积分估值与权益使用次数，比较各套组合的年净收益。")
                .font(.subheadline).foregroundStyle(Art.muted)
        } else {
        VStack(alignment: .leading, spacing: 5) {
            Text("里程回本").font(.system(size: 31, weight: .bold)).tracking(-0.6)
                .accessibilityAddTraits(.isHeader)
            Text("按年比较里程、酒店积分和其他权益的估值与成本。")
                .font(.subheadline).foregroundStyle(Art.muted)
        }
        }
    }

    private var addMenu: some View {
        Menu {
            Button("空白方案", systemImage: "square.and.pencil") { edit = MileagePlan() }
            Divider()
            ForEach(MileageExamples.templates(cards: library.data.cards)) { example in
                Button(example.title) {
                    var draft = example
                    draft.id = UUID()
                    edit = draft
                }
            }
        } label: {
            Label("添加方案", systemImage: "plus")
        }
        .fixedSize().menuStyle(.borderlessButton).padding(.horizontal, 9).padding(.vertical, 5)
        .background(Art.wash, in: RoundedRectangle(cornerRadius: 9))
    }

    private func chartPanel(_ results: [MileageComparisonResult], model: MileageComparison) -> some View {
        let shown = results.filter { !hidden.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("年净收益", systemImage: "chart.xyaxis.line").font(.headline)
                Spacer()
                Text("横轴 · 年消费    纵轴 · 净收益（元）")
                    .font(.caption).foregroundStyle(Art.muted)
            }
            if shown.isEmpty {
                Text("选择一个方案查看净收益。")
                    .foregroundStyle(Art.muted)
                    .frame(maxWidth: .infinity, minHeight: 210)
            } else {
                chart(shown, model: model)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { legend(results) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: 8)], alignment: .leading, spacing: 6) {
                    legend(results)
                }
            }
            Text("金额按人民币计，消费按 12 个月均摊。图中标记对应预计年消费。")
                .font(.caption).foregroundStyle(Art.muted)
        }
        .padding(15)
        .modifier(Panel())
    }

    private func chart(_ results: [MileageComparisonResult], model: MileageComparison) -> some View {
        Chart {
            RuleMark(y: .value("回本线", 0))
                .foregroundStyle(Art.muted.opacity(0.8))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            RuleMark(x: .value("预计年消费", model.annualSpend))
                .foregroundStyle(Art.stroke)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            ForEach(results) { result in
                ForEach(result.series, id: \.spend) { point in
                    LineMark(x: .value("年消费", point.spend), y: .value("净收益", point.net),
                             series: .value("方案", result.id.uuidString))
                        .foregroundStyle(result.color)
                        .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                }
                PointMark(x: .value("预计年消费", result.estimate.spend), y: .value("预计净收益", result.estimate.net))
                    .foregroundStyle(result.color)
                    .symbolSize(53)
                    .accessibilityLabel(result.plan.title)
                    .accessibilityValue(MileageText.money(result.estimate.net, signed: true))
            }
        }
        .chartXScale(domain: 0...model.maximumSpend)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { mark in
                AxisGridLine().foregroundStyle(Art.stroke.opacity(0.4))
                AxisValueLabel {
                    if let value = mark.as(Double.self) { Text(MileageText.axis(value)).font(.caption2) }
                }.foregroundStyle(Art.muted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { mark in
                AxisGridLine().foregroundStyle(Art.stroke.opacity(0.62))
                AxisValueLabel {
                    if let value = mark.as(Double.self) { Text(MileageText.axis(value)).font(.caption2) }
                }.foregroundStyle(Art.muted)
            }
        }
        .chartLegend(.hidden)
        .frame(height: 225)
    }

    @ViewBuilder private func legend(_ results: [MileageComparisonResult]) -> some View {
        ForEach(results) { result in
            let shown = !hidden.contains(result.id)
            Button {
                if shown { hidden.insert(result.id) } else { hidden.remove(result.id) }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(shown ? result.color : Art.stroke).frame(width: 8, height: 8)
                    Text(result.plan.title).lineLimit(1)
                }.font(.caption.weight(.medium)).foregroundStyle(shown ? Art.ink : Art.muted)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Art.canvas, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityValue(shown ? "在图中显示" : "在图中隐藏")
            .help(shown ? "在图中隐藏" : "在图中显示")
        }
    }

    private func save(_ update: (inout MileageComparison) -> Void) throws {
        var next = library.data
        var updated = comparison
        update(&updated)
        next.mileageComparison = updated
        try library.commit(next)
    }
}

private struct MileageSpendingControls: View {
    let annualSpend: Double
    let maximumSpend: Double
    let apply: (Double, Double) -> Void
    @State private var annualInput = ""
    @State private var maximumInput = ""

    private var budget: (spend: Double, maximum: Double)? {
        guard let annual = SpendMoney.expression(annualInput), let maximum = SpendMoney.expression(maximumInput),
              maximum > 0, annual <= maximum, MileageInput.amount.contains(Double(maximum) / 100)
        else { return nil }
        return (Double(annual) / 100, Double(maximum) / 100)
    }

    private var budgetChanged: Bool {
        guard let budget else { return false }
        return budget.spend != annualSpend || budget.maximum != maximumSpend
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 14) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Art.lavender)
                    .frame(width: 36, height: 34)
                    .background(Art.coolWash, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                amountField("预计年消费", input: $annualInput)
                amountField("测算上限", input: $maximumInput)
                Spacer(minLength: 0)
                Button("应用") { applyBudget() }.disabled(!budgetChanged)
            }
            if budget == nil && !annualInput.isEmpty && !maximumInput.isEmpty {
                Text("测算上限须大于零，并覆盖预计年消费。").font(.caption).foregroundStyle(Art.warmInk)
            }
        }.padding(13).modifier(Panel(radius: 14))
        .onChange(of: annualSpend, initial: true) { _, value in annualInput = editableAmount(value) }
        .onChange(of: maximumSpend, initial: true) { _, value in maximumInput = editableAmount(value) }
    }

    private func amountField(_ title: String, input: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Art.muted)
            HStack(spacing: 5) {
                TextField(title, text: input).labelsHidden().onSubmit(applyBudget)
                    .textFieldStyle(.roundedBorder).monospacedDigit()
                Text("元").font(.caption).foregroundStyle(Art.muted)
            }
        }.frame(maxWidth: 210)
    }

    private func applyBudget() {
        guard budgetChanged, let budget else { return }
        apply(budget.spend, budget.maximum)
    }

    private func editableAmount(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...2)))
    }
}

private struct MileageComparisonResult: Identifiable {
    let plan: MileagePlan
    let color: Color
    let estimate: MileageEstimate
    let analysis: MileageAnalysis
    let series: [MileageEstimate]

    var id: UUID { plan.id }

    init(plan: MileagePlan, spend: Double, maximum: Double, index: Int) {
        self.plan = plan
        let colors = [Art.coral, Art.jade, Art.lavender, Art.color(0x1E6097, 0x82BFF3), Art.color(0x986118, 0xF1CB79)]
        color = colors[index % colors.count]
        estimate = plan.estimate(at: spend)
        let curve = MileageAnalysis(plan: plan, maximum: maximum)
        analysis = curve
        var stops = (0...64).map { maximum * Double($0) / 64 }
        for point in curve.boundaries where point > 0 {
            stops += [max(0, point - 0.01), point]
        }
        stops += [spend, curve.best.spend]
        stops += [curve.firstBreakEven, curve.lastBreakEven].compactMap { $0 }
        series = Set(stops).sorted().map { plan.estimate(at: $0) }
    }
}

private struct MileageResultCard: View {
    let result: MileageComparisonResult
    let maximumSpend: Double
    let edit: () -> Void
    let duplicate: () -> Void
    let remove: () -> Void

    private var plan: MileagePlan { result.plan }
    private var estimate: MileageEstimate { result.estimate }
    private var analysis: MileageAnalysis { result.analysis }
    private var status: (String, String, Color) {
        if estimate.net > 0.005 { return ("已回本", "checkmark.circle.fill", Art.jade) }
        if estimate.net < -0.005 { return ("未回本", "minus.circle", Art.warmInk) }
        return ("收支相抵", "equal.circle", Art.lavender)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 8) {
                BankMark(bank: plan.bank, size: 31)
                Text(plan.title).font(.subheadline.weight(.semibold)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Button(action: edit) { Image(systemName: "pencil").frame(width: 18) }
                    .buttonStyle(.borderless).help("编辑方案").accessibilityLabel("编辑 " + plan.title)
                Menu {
                    Button("复制方案", action: duplicate)
                    Button("删除方案", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis")
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(plan.title + " 的更多操作")
            }
            HStack(alignment: .firstTextBaseline) {
                Text(MileageText.money(estimate.net, signed: true))
                    .font(.system(size: 27, weight: .semibold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 3)
                Label(status.0, systemImage: status.1).font(.caption.weight(.medium)).foregroundStyle(status.2)
            }
            HStack(spacing: 6) {
                if plan.redemption.isEnabled {
                    Label(MileageText.number(estimate.miles) + " 里程", systemImage: "airplane")
                } else if plan.hotel.enabled {
                    Label(MileageText.number(estimate.hotelPoints) + " " + plan.hotel.name, systemImage: "bed.double")
                } else {
                    Label("按权益估值", systemImage: "gift")
                }
                Spacer(minLength: 2)
                Label(MileageText.money(estimate.cost) + " 成本", systemImage: "wallet.bifold")
            }
            .font(.caption).foregroundStyle(Art.muted).lineLimit(1).minimumScaleFactor(0.75)
            Divider()
            Label(breakEvenLabel, systemImage: "scope").font(.caption.weight(.semibold)).foregroundStyle(Art.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let last = analysis.lastBreakEven, last < maximumSpend - 0.02 {
                Text("最后可回本约 " + MileageText.money(last))
                    .font(.caption).foregroundStyle(Art.muted).monospacedDigit()
            }
            Text("区间最高净收益 " + MileageText.money(analysis.best.net, signed: true)
                 + " · 年消费 " + MileageText.money(analysis.best.spend))
                .font(.caption).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("收益明细") {
                VStack(alignment: .leading, spacing: 5) {
                    if plan.companion.allocatedBudget > 0 {
                        detail("第一张卡消费", MileageText.money(estimate.primarySpend))
                        detail("第二张卡消费", MileageText.money(estimate.companionSpend))
                    }
                    detail("年度发分", MileageText.number(estimate.points) + " 分")
                    if estimate.feePoints > 0 { detail("抵扣年费", MileageText.number(estimate.feePoints) + " 分") }
                    if plan.redemption.isEnabled {
                        if let platform = plan.redemption.platform, !platform.isEmpty { detail("兑换平台", platform) }
                        if plan.redemption.promotion.enabled {
                            detail("基础里程", MileageText.number(estimate.baseMiles))
                            detail("加赠里程", MileageText.number(estimate.bonusMiles))
                        }
                        detail("里程估值", MileageText.money(estimate.mileageValue))
                    }
                    if plan.hotel.enabled {
                        detail(plan.hotel.name, MileageText.number(estimate.hotelPoints) + " 分")
                        detail("酒店积分估值", MileageText.money(estimate.hotelValue))
                    }
                    if !plan.perks.isEmpty || !plan.redemption.isEnabled {
                        detail("使用权益估值", MileageText.money(estimate.perksValue))
                        ForEach(plan.perks) { perk in
                            let unlocked = estimate.primarySpend >= perk.spendThreshold
                            detail(perk.title, perk.isIncluded ? MileageText.money(unlocked ? perk.value : 0) : "未计入")
                        }
                    }
                    if plan.companion.enabled {
                        detail("第一张卡实付年费", MileageText.money(estimate.primaryFee))
                        detail("第二张卡实付年费", MileageText.money(estimate.companionFee))
                    } else {
                        detail("实付年费", MileageText.money(estimate.annualFee))
                    }
                    detail("积分包", MileageText.money(estimate.packageCost))
                    detail("消费手续费", MileageText.money(estimate.paymentFee))
                    if estimate.perksCost > 0 { detail("权益自付", MileageText.money(estimate.perksCost)) }
                    if estimate.miles > 0 {
                        detail("回本估值 / 万里程",
                               MileageText.money(max(0, estimate.cost - estimate.perksValue - estimate.hotelValue) / estimate.miles * 10_000))
                    }
                    if !plan.notes.isEmpty { Text(plan.notes).fixedSize(horizontal: false, vertical: true).padding(.top, 3) }
                    ForEach(plan.sources) { source in
                        Link(destination: source.url) { Label(source.title, systemImage: "arrow.up.right.square") }
                    }
                }.font(.caption).foregroundStyle(Art.muted).padding(.top, 7)
            }.font(.caption.weight(.medium))
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel(radius: 15))
    }

    private var breakEvenLabel: String {
        guard let first = analysis.firstBreakEven else { return "测算上限内未回本" }
        return first < 0.01 ? "从零消费起可覆盖成本" : "首次回本约 " + MileageText.money(first)
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 10)
            Text(value).monospacedDigit()
        }
    }
}
