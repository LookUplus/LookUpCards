import SwiftUI

struct MileagePlanEditor: View {
    private enum Page: String, CaseIterable {
        case fees = "卡片年费"
        case earning = "积分累计"
        case miles = "里程兑换"
        case hotel = "酒店积分"
        case perks = "其他权益"
    }

    @Environment(\.dismiss) private var dismiss
    @State private var draft: MileagePlan
    @State private var page = Page.fees
    @State private var error: String?
    let cards: [Card]
    let referenceSpend: Double
    let save: (MileagePlan) throws -> Void

    init(plan: MileagePlan, cards: [Card], referenceSpend: Double, save: @escaping (MileagePlan) throws -> Void) {
        _draft = State(initialValue: plan)
        self.cards = cards
        self.referenceSpend = referenceSpend
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EditorHeader(title: "里程回本方案", symbol: "airplane")
            GlassSegments("方案参数", selection: $page, options: Page.allCases.map { ($0, $0.rawValue) })
                .padding(.horizontal, 24).padding(.bottom, 12)
            Divider()
            ScrollView {
                Group {
                    switch page {
                    case .fees: feePage
                    case .earning: earningPage
                    case .miles: milesPage
                    case .hotel: hotelPage
                    case .perks: perkPage
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
                .id(page)
            }
            .frame(minHeight: 375, maxHeight: 480)
            Divider()
            footer
        }
        .frame(width: 655)
        .background(Art.sidebar)
        .foregroundStyle(Art.ink)
        .onChange(of: draft.earningCardID) { _, id in
            guard let chosen = cards.first(where: { $0.id == id }) else { return }
            draft.bank = chosen.displayBank
            if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft.title = chosen.name }
        }
    }

    private var feePage: some View {
        VStack(alignment: .leading, spacing: 13) {
            section("组合", icon: "creditcard") {
                EditorField(title: "方案名称") {
                    TextField("方案名称", text: $draft.title).labelsHidden().textFieldStyle(.roundedBorder)
                }
                HStack(alignment: .top, spacing: 12) {
                    cardPicker("消费卡", selection: $draft.earningCardID)
                    cardPicker("额外兑换卡", selection: $draft.redemptionCardID)
                }
                if let card = cards.first(where: { $0.id == (draft.redemptionCardID ?? draft.earningCardID) }),
                   !card.annualFee.isEmpty {
                    DisclosureGroup("卡片年费记录") {
                        hint(card.annualFee).padding(.top, 4)
                    }.font(.caption)
                }
            }
            section("年费与手续费", icon: "wallet.bifold") {
                feeFields($draft.annualFee)
                number("消费手续费率", value: $draft.paymentFeePercent, unit: "%")
            }
            section("组合年费", icon: "creditcard") {
                Toggle("另计第二张卡年费", isOn: $draft.companion.enabled)
                if draft.companion.enabled {
                    feeFields($draft.companion.fee)
                    if draft.companion.fee.method == .spend {
                        Toggle("两张卡的消费可合并达标", isOn: $draft.companion.sharesQualifyingSpend)
                        if draft.companion.sharesQualifyingSpend {
                            hint("用方案预计年消费判断第二张卡是否达标。")
                        } else {
                            number("年预算优先分给第二张卡", value: $draft.companion.separateQualifyingSpend, unit: "元")
                            hint("先从组合年预算中分配这笔金额。余下预算用于第一张卡的积分、年费和权益测算。")
                        }
                    } else if draft.companion.fee.method == .points {
                        hint("两张卡使用同一积分账户。先抵第一张卡年费，再用余额抵第二张卡年费，最后兑换里程。")
                    }
                }
            }
        }
    }

    @ViewBuilder private func feeFields(_ fee: Binding<MileageAnnualFee>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            number("原年费", value: fee.cash, unit: "元/年")
            EditorField(title: "减免方式") {
                Picker("减免方式", selection: fee.method) {
                    ForEach(MileageAnnualFee.Method.allCases) { method in Text(method.rawValue).tag(method) }
                }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        switch fee.wrappedValue.method {
        case .fixed:
            EmptyView()
        case .spend:
            HStack(alignment: .top, spacing: 12) {
                number("免年费所需合格消费", value: fee.spend, unit: "元")
                integer("统计月份", value: fee.qualifyingMonths, unit: "月")
            }
            hint("年预算按月均摊，只用统计月份内的预计消费判断减免。")
        case .points:
            HStack(alignment: .top, spacing: 12) {
                number("抵扣所需积分", value: fee.points, unit: "分")
                number("抵扣后仍需付", value: fee.copay, unit: "元")
            }
            hint("达到积分门槛时先扣掉抵费积分，积分不足按原年费。")
        case .purchases:
            HStack(alignment: .top, spacing: 12) {
                integer("免年费笔数", value: fee.purchaseTarget, unit: "笔")
                integer("预计合格笔数", value: fee.expectedPurchases, unit: "笔")
            }
        }
    }

    private var earningCardSpend: Double { max(0, referenceSpend - draft.companion.allocatedBudget) }

    private var earningPage: some View {
        VStack(alignment: .leading, spacing: 13) {
            section("合格消费发分", icon: "sparkles") {
                HStack(alignment: .top, spacing: 12) {
                    number("基础积分", value: $draft.earning.basePointsPerYuan, unit: "分/元")
                    number("月奖励上限", value: $draft.earning.bonusMonthlyLimit, unit: "分")
                }
                ForEach($draft.earning.bonusTiers) { $tier in
                    HStack(alignment: .bottom, spacing: 10) {
                        number("月消费累计至", value: $tier.through, unit: "元")
                        number("该段额外积分", value: $tier.pointsPerYuan, unit: "分/元")
                        let id = tier.id
                        Button {
                            draft.earning.bonusTiers.removeAll { $0.id == id }
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("移除发分档").padding(.bottom, 4)
                    }
                }
                Button("添加发分档", systemImage: "plus") { addTier() }
                DisclosureGroup("生日月积分") {
                    number("生日月每元额外积分", value: $draft.earning.birthdayRate, unit: "分/元")
                    hint("填 0 时全年沿用普通分档。填写后，生日月按此倍率发放额外积分，与普通月使用相同的月上限。")
                }
                hint("上限只限制额外发分。上限填写 0 表示不限，最后分档填写 0 元覆盖其余消费。")
            }
            section("独立付费积分包", icon: "shippingbox") {
                Toggle("计入积分包", isOn: $draft.package.enabled)
                if draft.package.enabled {
                    HStack(alignment: .top, spacing: 12) {
                        EditorField(title: "收费方式") {
                            Picker("收费方式", selection: $draft.package.billing) {
                                ForEach(MileagePointsPackage.Billing.allCases) { billing in Text(billing.rawValue).tag(billing) }
                            }.labelsHidden()
                        }
                        number("购买价格", value: $draft.package.price, unit: "元")
                        integer("年内生效月数", value: $draft.package.months, unit: "月")
                    }
                    HStack(alignment: .top, spacing: 12) {
                        number("合格渠道占比", value: $draft.package.eligiblePercent, unit: "%")
                        number("每元合格消费赠分", value: $draft.package.extraPointsPerYuan, unit: "分/元")
                        number("月赠分上限", value: $draft.package.monthlyLimit, unit: "分")
                    }
                    if draft.package.problem == nil {
                        let points = draft.package.annualPoints(monthlySpend: earningCardSpend / 12)
                        Label("预计积分包年赠分 " + MileageText.number(points) + " 分", systemImage: "sparkles")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Art.warmInk).monospacedDigit()
                    }
                    hint("积分包按合格消费额乘以每元赠分，再按月封顶。上限填 0 表示不限。赠分与其他积分分别计算。")
                }
            }
        }
    }

    private var milesPage: some View {
        section("航空里程", icon: "airplane") {
            Toggle("计入里程估值", isOn: $draft.redemption.isEnabled).toggleStyle(.switch)
            if draft.redemption.isEnabled {
                EditorField(title: "兑换平台（选填）") {
                    TextField("如壹钱包", text: Binding(get: { draft.redemption.platform ?? "" },
                                                       set: { draft.redemption.platform = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                GlassSegments("兑换比例", selection: $draft.redemption.tiered,
                              options: [(false, "统一比例"), (true, "分段比例")])
                HStack(alignment: .top, spacing: 12) {
                    number(draft.redemption.tiered ? "首档兑换比例" : "兑换比例",
                           value: $draft.redemption.pointsPerMile, unit: "分/里程")
                    number("每万里程价值", value: $draft.valuePerTenThousand, unit: "元")
                }
                if draft.redemption.tiered {
                    HStack(alignment: .top, spacing: 12) {
                        number("首档限额", value: $draft.redemption.firstLimit)
                        EditorField(title: "限额单位") {
                            Picker("限额单位", selection: $draft.redemption.thresholdUnit) {
                                ForEach(MileageRedemption.ThresholdUnit.allCases) { unit in Text(unit.rawValue).tag(unit) }
                            }.labelsHidden()
                        }
                        number("之后的兑换比例", value: $draft.redemption.laterPointsPerMile, unit: "分/里程")
                    }
                    hint("超过首档后按第二个比例折算。填 0 时，超过首档的积分暂不计价。")
                }
                HStack(alignment: .top, spacing: 12) {
                    number("基础里程年上限", value: $draft.redemption.annualMileLimit, unit: "里程")
                    integer("起兑单位", value: $draft.redemption.step, unit: "里程")
                }
                hint("年度上限 0 为不限。起兑单位填 500 时，按每 500 里程向下取整，填 0 按连续比例估算。")
                Divider()
                Toggle("模拟兑换加赠", isOn: $draft.redemption.promotion.enabled).toggleStyle(.switch)
                if draft.redemption.promotion.enabled {
                    HStack(alignment: .top, spacing: 12) {
                        number("加赠比例", value: $draft.redemption.promotion.percent, unit: "%")
                        number("预计参与兑换占比", value: $draft.redemption.promotion.eligibleShare, unit: "%")
                        number("加赠里程上限", value: $draft.redemption.promotion.limit, unit: "里程")
                    }
                    hint("加赠按实际兑出的基础里程乘以参与占比和加赠比例计算。上限填 0 表示不限。")
                }
            } else {
                hint("酒店积分和其他权益仍可估值，卡积分仍可抵扣年费。")
            }
        }
    }

    private var hotelPage: some View {
        section("酒店积分奖励", icon: "bed.double") {
            Toggle("计入酒店积分", isOn: $draft.hotel.enabled).toggleStyle(.switch)
            if draft.hotel.enabled {
                HStack(alignment: .top, spacing: 12) {
                    EditorField(title: "积分名称") {
                        TextField("积分名称", text: $draft.hotel.name).labelsHidden().textFieldStyle(.roundedBorder)
                    }
                    number("每千积分估值", value: $draft.hotel.valuePerThousand, unit: "元")
                    integer("预计活动月数", value: $draft.hotel.activeMonths, unit: "月")
                }
                HStack(alignment: .top, spacing: 12) {
                    number("每月总消费门槛", value: $draft.hotel.monthlyTotal, unit: "元")
                    number("预计月指定消费", value: $draft.hotel.monthlyDesignated, unit: "元")
                    number("总消费达标即送", value: $draft.hotel.baseMonthlyPoints, unit: "分")
                }
                Toggle("指定消费档可独立达标", isOn: $draft.hotel.designatedEarnsIndependently)
                hint("指定消费计入月总消费。各指定消费档取已达最高档的累计奖励。")
                ForEach($draft.hotel.tiers) { $tier in
                    HStack(alignment: .bottom, spacing: 12) {
                        number("其中指定消费满", value: $tier.spend, unit: "元")
                        number("该档另送", value: $tier.points, unit: "分")
                        let id = tier.id
                        Button("移除档位", systemImage: "minus.circle") { draft.hotel.tiers.removeAll { $0.id == id } }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).padding(.bottom, 4)
                    }
                }
                Button("添加指定消费档位", systemImage: "plus") {
                    draft.hotel.tiers.append(MileageHotelTier(spend: (draft.hotel.tiers.map(\.spend).max() ?? 0) + 500))
                }
                DisclosureGroup("境外消费加赠") {
                    HStack(alignment: .top, spacing: 12) {
                        number("境外门槛", value: $draft.hotel.overseas.minimum, unit: "元")
                        number("预计月境外消费", value: $draft.hotel.overseas.expectedSpend, unit: "元")
                        number("额外奖励", value: $draft.hotel.overseas.points, unit: "分")
                    }
                    hint("月总消费与其中境外消费同时达标时计入。境外门槛填 0 时关闭。")
                }
                if draft.hotel.problem == nil {
                    let points = draft.hotel.points(at: earningCardSpend)
                    Label("预计年奖励 " + MileageText.number(points) + " 分", systemImage: "sparkles")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Art.warmInk)
                }
            }
        }
    }

    private var perkPage: some View {
        section("计划使用的权益", icon: "gift") {
            HStack {
                hint("只填一年预计会用到的次数和每次对你的价值。")
                Spacer()
                Menu("添加权益", systemImage: "plus") {
                    ForEach(MileagePerkKind.allCases) { kind in
                        Button(kind.rawValue, systemImage: kind.icon) { draft.perks.append(MileagePerk(kind: kind)) }
                    }
                }.fixedSize()
            }
            ForEach($draft.perks) { $perk in
                Divider()
                HStack {
                    Label(perk.kind.rawValue, systemImage: perk.kind.icon).font(.subheadline.weight(.semibold))
                    Spacer()
                    Toggle("计入估值", isOn: $perk.isIncluded).toggleStyle(.checkbox)
                    let id = perk.id
                    Button(role: .destructive) { draft.perks.removeAll { $0.id == id } } label: {
                        Image(systemName: "minus.circle")
                    }.buttonStyle(.borderless).accessibilityLabel("移除 " + perk.title)
                }
                EditorField(title: "权益名称（选填）") {
                    TextField(perk.kind.rawValue, text: $perk.name).labelsHidden().textFieldStyle(.roundedBorder)
                }
                if perk.kind == .delayInsurance {
                    number("预计年度保障价值", value: $perk.valuePerUse, unit: "元")
                    hint("按你预计的保障价值填写。可用预计符合条件的理赔次数乘以单次预计赔付估计。")
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        integer("年内使用次数", value: $perk.uses, unit: "次")
                        number("单次价值", value: $perk.valuePerUse, unit: "元")
                        number("每次自付", value: defaultValue($perk.copay), unit: "元")
                    }
                    integer("年使用上限 · 0 为不限", value: defaultValue($perk.usageLimit), unit: "次")
                }
                HStack(alignment: .top, spacing: 12) {
                    number("解锁所需年消费", value: $perk.qualifyingSpend, unit: "元")
                    number("解锁所需月消费", value: defaultValue($perk.monthlySpendMinimum), unit: "元")
                }
                DisclosureGroup("或按月合格笔数解锁") {
                    HStack(alignment: .top, spacing: 12) {
                        integer("所需笔数", value: $perk.monthlyPurchases.count, unit: "笔")
                        number("每笔最低", value: $perk.monthlyPurchases.minimum, unit: "元")
                        integer("预计每月合格", value: $perk.monthlyPurchases.expectedCount, unit: "笔")
                    }
                    hint("每月合格笔数与月消费金额达到其中一项即可。所需笔数填 0 可关闭此条件。")
                }
            }
            if !draft.perks.isEmpty {
                hint("填写的月、年消费门槛须同时达成，填 0 表示没有该门槛。月消费按年消费除以 12 估算。")
            }
        }
    }

    private func defaultValue<Value: Numeric>(_ binding: Binding<Value?>) -> Binding<Value> {
        Binding(get: { binding.wrappedValue ?? 0 }, set: { binding.wrappedValue = $0 == 0 ? nil : $0 })
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 9) {
            if let notice = error ?? draft.problem {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(Art.warmInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let value = draft.estimate(at: referenceSpend)
                VStack(alignment: .leading, spacing: 3) {
                    Text("预计年消费 " + MileageText.money(referenceSpend)).font(.caption).foregroundStyle(Art.muted)
                    Text("净收益 " + MileageText.money(value.net, signed: true))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
            Spacer(minLength: 10)
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("保存方案") {
                do {
                    try save(draft)
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
            .buttonStyle(StudioActionButtonStyle(prominent: true))
            .keyboardShortcut(.defaultAction)
            .disabled(draft.problem != nil)
        }
        .padding(.vertical, 14).padding(.horizontal, 24)
    }

    private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline)
            content()
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 14))
    }

    private func cardPicker(_ title: String, selection: Binding<UUID?>) -> some View {
        EditorField(title: title) {
            Picker(title, selection: selection) {
                Text("不关联").tag(Optional<UUID>.none)
                ForEach(cards) { card in
                    let network = CardNetwork.match(card.network)?.name ?? card.network
                    Text([card.displayBank, card.name, network].filter { !$0.isEmpty }.joined(separator: " · ")).tag(Optional(card.id))
                }
            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func number(_ title: String, value: Binding<Double>, unit: String = "") -> some View {
        EditorField(title: title) {
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number.grouping(.never).precision(.fractionLength(0...4)))
                    .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit()
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(Art.muted).fixedSize() }
            }
        }
    }

    private func integer(_ title: String, value: Binding<Int>, unit: String) -> some View {
        EditorField(title: title) {
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number.grouping(.never))
                    .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(Art.muted).fixedSize()
            }
        }
    }

    private func addTier() {
        if let last = draft.earning.bonusTiers.indices.last, draft.earning.bonusTiers[last].through == 0 {
            let previous = last == 0 ? 0 : draft.earning.bonusTiers[last - 1].through
            draft.earning.bonusTiers[last].through = previous + 5_000
        }
        draft.earning.bonusTiers.append(MileageBonusTier())
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
    }
}
