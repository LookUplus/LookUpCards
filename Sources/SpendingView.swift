import AppKit
import SwiftUI

struct SpendingView: View {
    @EnvironmentObject private var library: CardLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var month: SpendMonth
    @Binding var cardID: UUID?
    @State private var group: SpendGroup?
    @State private var ledgerShown = false
    @State private var paymentFilter: SpendPaymentStatus?
    @AppStorage("spendMemoFilters") private var savedMemoFilters = Data()
    @State private var memoFilterID: UUID?
    @State private var editingMemoFilters = false
    @State private var entryEditor: SpendEntryEditor.Item?
    @State private var progressEditor: ProgressEdit?
    @State private var inspectedGoal: String?
    @State private var goalEditor: Benefit?
    @State private var managingHiddenGoals = false
    @State private var shareShown = false
    @State private var receiptInboxShown = false
    @State private var billImportShown = false
    @State private var lastCard: UUID?
    @State private var lastChannel = SpendChannel.wechat

    private struct ProgressEdit: Identifiable {
        let id: String
    }

    private var creditCards: [Card] {
        library.data.cards.filter { $0.kind == .credit }.sorted {
            ($0.displayBank + $0.name + $0.lastFour).localizedStandardCompare($1.displayBank + $1.name + $1.lastFour) == .orderedAscending
        }
    }
    private var ledger: SpendLedger { library.data.spending ?? SpendLedger() }
    private var availableMonths: [SpendMonth] { ledger.monthsForLedger(including: month) }
    private var monthEntries: [SpendEntry] { ledger.entries.filter { SpendMonth($0.date) == month } }
    private var shownEntries: [SpendEntry] {
        monthEntries.filter { (group == nil || group == $0.channel.group) && (cardID == nil || cardID == $0.cardID) }
            .sorted { $0.date > $1.date }
    }
    private var review: Benefit? { library.data.visibleBenefits.first { $0.id == month.reviewID } }
    private var memoFilters: [SpendMemoFilter] {
        (try? JSONDecoder().decode([SpendMemoFilter].self, from: savedMemoFilters)) ?? SpendMemoFilter.presets
    }
    private var memoFilter: SpendMemoFilter? { memoFilters.first { $0.id == memoFilterID } }

    var body: some View {
        let inActivityPeriod = SpendMonth.supported.contains(month)
        let allGoals = SpendCatalog(library: library.data, month: month).goals
        let goals = allGoals.filter { goal in
            (group.map(goal.groups.contains) ?? true) && (cardID.map(goal.cardIDs.contains) ?? true)
        }
        VStack(alignment: .leading, spacing: 22) {
            header
            overview
            if !inActivityPeriod { historyLedgerBanner }
            filters
            if ledgerShown { entries }
            else {
                if !inActivityPeriod { historyGoalsBanner }
                goalList(goals)
            }
        }
        .sheet(item: $entryEditor) { item in
            SpendEntryEditor(item: item, cards: creditCards, suggestedMonth: month,
                             suggestedCard: cardID ?? lastCard, suggestedChannel: group.map {
                                 if $0 == .alipay { return .alipay }
                                 if $0 == .wechat { return .wechat }
                                 return lastChannel.group == .other ? lastChannel : .other
                             } ?? lastChannel) { edited, removing in
                try library.updateSpending { ledger in
                    if let previous = item.entry { ledger.entries.removeAll { $0.id == previous.id } }
                    if !removing { ledger.entries.append(contentsOf: edited) }
                }
                if let saved = edited.first {
                    lastCard = saved.cardID
                    lastChannel = saved.channel
                    if let cardID, cardID != saved.cardID { self.cardID = nil }
                    if let group, group != saved.channel.group { self.group = nil }
                    if let paymentFilter, paymentFilter != saved.status { self.paymentFilter = nil }
                    if let memoFilter, !memoFilter.matches(saved) { memoFilterID = nil }
                    month = SpendMonth(saved.date)
                    ledgerShown = true
                }
            }
        }
        .sheet(isPresented: Binding(get: { inspectedGoal != nil }, set: { if !$0 { inspectedGoal = nil } })) {
            if let goal = allGoals.first(where: { $0.id == inspectedGoal }) {
                goalDetails(goal)
            }
        }
        .sheet(item: $progressEditor) { item in
            if let goal = allGoals.first(where: { $0.id == item.id }) {
                SpendProgressEditor(goal: goal) { draft in
                    var preview = library.data
                    var draftLedger = preview.spending ?? SpendLedger()
                    draftLedger.setCheckpoint(draft, for: goal.progress.key)
                    preview.spending = draftLedger
                    return SpendCatalog(library: preview, month: month).goals.first { $0.id == item.id } ?? goal
                } save: { checkpoint in
                    try library.updateSpending { $0.setCheckpoint(checkpoint, for: goal.progress.key) }
                }
            }
        }
        .sheet(isPresented: $shareShown) {
            if ledgerShown {
                SpendShareSheet(report: SpendShareReport(month: month, content: .ledger,
                    entries: filteredLedger.visible, cards: creditCards))
            } else {
                SpendShareSheet(report: SpendShareReport(month: month, content: .progress(goals),
                    entries: shownEntries.filter(\.isPaid), cards: creditCards))
            }
        }
        .sheet(isPresented: $managingHiddenGoals) { hiddenGoalManager }
        .sheet(item: $goalEditor) { benefit in
            BenefitEditor(benefit: benefit, cards: creditCards,
                          newTemplateCopy: benefit.spendingRule?.replacesTemplate != nil && !library.data.benefits.contains { $0.id == benefit.id }) { updated, publish in
                try await library.saveBenefit(updated, publish: publish)
            }
        }
        .sheet(isPresented: $receiptInboxShown) {
            ReceiptInboxSheet(inbox: library.receiptInbox)
        }
        .sheet(isPresented: $billImportShown) {
            BillImportView().environmentObject(library)
        }
        .sheet(isPresented: $editingMemoFilters) {
            SpendMemoFilterEditor(filters: memoFilters) { filters in
                savedMemoFilters = try JSONEncoder().encode(filters)
                if !filters.contains(where: { $0.id == memoFilterID }) { memoFilterID = nil }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center) { heading; Spacer(minLength: 18); headerActions }
                VStack(alignment: .leading, spacing: 12) { heading; headerActions }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { monthPicker; Spacer(minLength: 0); reviewActions }
                VStack(alignment: .leading, spacing: 10) { monthPicker; reviewActions }
            }
        }
    }

    private var heading: some View {
        Text("月度消费")
            .font(.system(size: 31, weight: .bold)).tracking(-0.6)
            .accessibilityAddTraits(.isHeader)
    }

    private var headerActions: some View {
        HStack(spacing: 9) {
            Button("手机记账", systemImage: "iphone.and.arrow.forward") { receiptInboxShown = true }
                .buttonStyle(StudioActionButtonStyle())
            Button("账单导入", systemImage: "envelope.badge") { billImportShown = true }
                .buttonStyle(StudioActionButtonStyle())
                .disabled(creditCards.isEmpty)
            Button { entryEditor = .init() } label: {
                Label("记大额", systemImage: "plus").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Art.graphite).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Art.coral, in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain)
                .disabled(creditCards.isEmpty)
            moreActions
        }.controlSize(.large).fixedSize()
    }

    private var monthPicker: some View {
        let months = availableMonths
        return HStack(spacing: 7) {
            Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("上个月").disabled(month == months.first)
            Picker("月份", selection: $month) {
                ForEach(months) { Text($0.label).tag($0) }
            }.labelsHidden().frame(width: 144)
            Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("下个月").disabled(month == months.last)
            if month != .current {
                Button("本月") { month = .current }.buttonStyle(.link)
            }
        }
    }

    private func moveMonth(_ offset: Int) {
        let months = availableMonths
        guard let index = months.firstIndex(of: month), months.indices.contains(index + offset) else { return }
        month = months[index + offset]
    }

    private var reviewActions: some View {
        HStack(spacing: 9) {
            if let review {
                Button(review.isCompleted ? "已核对" : "完成本月核对",
                       systemImage: review.isCompleted ? "checkmark.circle.fill" : "circle") {
                    Task { await library.mark(review) }
                }
                .tint(review.isCompleted ? Art.jade : Art.warmInk)
                .help("完成状态与苹果提醒事项双向同步")
                .disabled(library.busy)
            }
        }.fixedSize()
    }

    private var overview: some View {
        let paid = monthEntries.filter(\.isPaid)
        let plannedCount = monthEntries.count - paid.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("本月已刷金额").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.77))
                    Text(totals(paid)).font(.system(size: 30, weight: .bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65)
                }
                Spacer(minLength: 6)
                Text(plannedCount > 0 ? "\(paid.count) 笔已刷 · \(plannedCount) 笔待刷" : "\(paid.count) 笔已刷")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.77))
            }
            let total = paid.filter { $0.currency == .cny }.total
            if total > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(SpendGroup.allCases) { part in
                            let value = paid.filter { $0.currency == .cny && $0.channel.group == part }.total
                            Rectangle().fill(channelColor(part)).frame(width: proxy.size.width * CGFloat(value) / CGFloat(total))
                        }
                    }
                }.frame(height: 5).clipShape(Capsule()).accessibilityHidden(true)
            }
            Grid(alignment: .leading, horizontalSpacing: 9) {
                GridRow {
                    ForEach(SpendGroup.allCases) { part in
                        let items = paid.filter { $0.channel.group == part }
                        Button {
                            group = group == part ? nil : part
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(part.rawValue, systemImage: part.icon).font(.caption.weight(.semibold))
                                    .foregroundStyle(group == part ? Art.color(0xFFBF9F, 0xFFBF9F) : .white.opacity(0.76))
                                Text(totals(items)).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.70)
                            }
                            .padding(.vertical, 8).padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(group == part ? Art.coral.opacity(0.22) : .white.opacity(0.095), in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(group == part ? .isSelected : [])
                    }
                }
            }
            let unassigned = paid.filter { $0.channel == .unknown || $0.grossOnly == true }
            if !unassigned.isEmpty {
                Text("\(unassigned.count) 笔待核对渠道或实付")
                    .font(.caption).foregroundStyle(.white.opacity(0.77))
            }
        }
        .foregroundStyle(.white)
        .padding(19).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 17)
            shape.fill(LinearGradient(colors: [Art.color(0x393D52, 0x34374D), Art.graphite, Art.color(0x282D40, 0x242737)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            CardContours(tint: Art.coral).clipShape(shape)
            shape.strokeBorder(.white.opacity(0.14), lineWidth: 1)
        }
    }

    private func channelColor(_ group: SpendGroup) -> Color {
        switch group {
        case .alipay: Art.color(0xBCAAF2, 0xBCAAF2)
        case .wechat: Art.color(0x78D0B9, 0x78D0B9)
        case .other: Art.coral
        }
    }

    private func totals(_ list: [SpendEntry], amount: KeyPath<SpendEntry, Int64> = \.actualAmount) -> String {
        let cny = list.filter { $0.currency == .cny }.reduce(0) { $0 + $1[keyPath: amount] }
        let hkd = list.filter { $0.currency == .hkd }.reduce(0) { $0 + $1[keyPath: amount] }
        if hkd == 0 { return SpendMoney.label(cny) }
        if cny == 0 { return SpendMoney.label(hkd, .hkd) }
        return SpendMoney.label(cny) + "  ·  " + SpendMoney.label(hkd, .hkd)
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { viewPicker; Spacer(minLength: 5); groupPicker; cardPicker; clearFilters }
            VStack(alignment: .leading, spacing: 9) {
                viewPicker
                HStack { groupPicker; cardPicker; clearFilters }
            }
        }
    }

    @ViewBuilder private var clearFilters: some View {
        if group != nil || cardID != nil {
            Button("清除筛选", systemImage: "line.3.horizontal.decrease.circle") {
                group = nil
                cardID = nil
            }.labelStyle(.iconOnly).help("清除渠道与卡片筛选")
        }
    }

    @ViewBuilder private var viewPicker: some View {
        if SpendMonth.supported.contains(month) {
            GlassSegments("视图", selection: $ledgerShown, options: [(false, "达标进度"), (true, "大额流水")])
        } else {
            GlassSegments("视图", selection: $ledgerShown, options: [(false, "活动参考"), (true, "账本明细")])
        }
    }

    private var groupPicker: some View {
        Picker("渠道", selection: $group) {
            Text("全部渠道").tag(Optional<SpendGroup>.none)
            ForEach(SpendGroup.allCases) { Text($0.rawValue).tag(Optional($0)) }
        }.labelsHidden().fixedSize()
    }

    private var cardPicker: some View {
        Picker("卡片", selection: $cardID) {
            Text("全部信用卡").tag(Optional<UUID>.none)
            ForEach(creditCards) { Text(cardLabel($0)).tag(Optional($0.id)) }
        }.labelsHidden().frame(minWidth: 112, maxWidth: 225)
    }

    private struct CardMonthSummary: Identifiable {
        let id: String
        let label: String
        let detail: String
        let amount: String
    }

    private var historyCardSummaries: [CardMonthSummary] {
        let paid = monthEntries.filter(\.isPaid)
        let byCard = Dictionary(grouping: paid) { $0.cardID }
        return byCard.compactMap { (cid, list) -> CardMonthSummary? in
            guard !list.isEmpty else { return nil }
            let card = creditCards.first { $0.id == cid } ?? library.data.cards.first { $0.id == cid }
            let base = card.map { "\(BankBrand.displayName(for: $0.bank)) · \(String($0.name.prefix(12)))" } ?? "未关联卡片"
            let tail = card?.lastFour ?? ""
            let label = [base, tail].filter { !$0.isEmpty }.joined(separator: " ")
            return CardMonthSummary(id: cid?.uuidString ?? "none", label: label, detail: "\(list.count) 笔", amount: totals(list))
        }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    private var historyLedgerBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { historyBannerText; Spacer(minLength: 10); historyBannerButtons }
                VStack(alignment: .leading, spacing: 10) { historyBannerText; historyBannerButtons }
            }
            if !historyCardSummaries.isEmpty {
                Divider()
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    ForEach(historyCardSummaries) { item in
                        HStack(spacing: 8) {
                            Text(item.label).font(.caption).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(item.detail).font(.caption2).foregroundStyle(Art.muted)
                            Text(item.amount).font(.caption.weight(.semibold)).monospacedDigit()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Art.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
        }
        .padding(16)
        .modifier(Panel())
    }

    private var historyBannerText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(month.label) · 历史消费记录").font(.headline)
            Text("按交易日汇总这个月已录的消费。下方「活动参考」按当前模板试算该月活动权益进度，切「账本明细」查看逐笔流水。历史月份不生成月度核对提醒。")
                .font(.caption).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var historyBannerButtons: some View {
        HStack(spacing: 8) {
            Button("导入账单记录", systemImage: "envelope.badge") { billImportShown = true }.buttonStyle(StudioActionButtonStyle())
            Button("记一笔", systemImage: "plus") { entryEditor = .init() }.buttonStyle(StudioActionButtonStyle()).disabled(creditCards.isEmpty)
        }.fixedSize()
    }

    private var historyGoalsBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(Art.warmInk).font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(month.label) · 活动权益进度参考").font(.subheadline.weight(.semibold)).foregroundStyle(Art.ink)
                Text("下方金额与笔数已按账本中已录的账单流水自动累计。部分银行活动按批次或季度调整规则，卡片采用当前参考模板估算，实际是否达标、报名与发奖以银行 App 当期记录为准。确认达标后可在目标卡上手填校准或在「权益与提醒」核对。")
                    .font(.caption).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private var moreActions: some View {
        Menu {
            Button("扫码分享", systemImage: "qrcode") { shareShown = true }
            Button(ledger.remindersEnabled ? "同步提醒" : "同步至提醒事项", systemImage: "bell.badge") {
                Task { await library.enableMonthlyReviews() }
            }
            .disabled(library.busy || library.previewMode)
            .help("每月 25 日 09:00 在 Credit Card 核对奖励")
            if ledger.remindersEnabled {
                Button("暂停月度提醒同步", systemImage: "bell.slash") {
                    do { try library.updateSpending { $0.remindersEnabled = false } }
                    catch { library.error = error.localizedDescription }
                }
            }
            Divider()
            if BillImportPlanner.hasUndo() {
                Button("撤销上次账单导入", systemImage: "arrow.uturn.backward.circle") {
                    do { try BillImportPlanner.undo(library: library) }
                    catch { library.error = error.localizedDescription }
                }
            }
            Button("管理隐藏活动", systemImage: "eye.slash") { managingHiddenGoals = true }
            Menu("悦卡生日月", systemImage: "birthday.cake") {
                Picker("悦卡生日月", selection: Binding(get: { ledger.birthdayMonth }, set: changeBirthday)) {
                    Text("按生日提醒取月份").tag(nil as Int?)
                    ForEach(1...12, id: \.self) { Text("\($0) 月").tag(Optional($0)) }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }.accessibilityLabel("月度消费更多操作").fixedSize()
    }

    private func setGoalHidden(_ hidden: Bool, id: String) {
        do {
            try library.updateSpending { $0.setHidden(hidden, goalID: id) }
            if inspectedGoal == id { inspectedGoal = nil }
        } catch { library.error = error.localizedDescription }
    }

    private var hiddenGoalManager: some View {
        let hidden = ledger.hiddenGoalIDs ?? []
        var names: [String: String] = [:]
        for period in [month] + SpendMonth.supported where names.count < hidden.count {
            for goal in SpendCatalog(library: library.data, month: period).availableGoals where hidden.contains(goal.id) {
                names[goal.id] = "\(goal.bank) · \(goal.title)"
            }
        }
        let ids = hidden.sorted { (names[$0] ?? $0).localizedStandardCompare(names[$1] ?? $1) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("隐藏的活动", systemImage: "eye.slash").font(.title2.bold())
                Spacer()
                Button("完成") { managingHiddenGoals = false }.keyboardShortcut(.cancelAction)
            }
            if ids.isEmpty {
                Text("当前没有隐藏活动").foregroundStyle(Art.muted)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(ids, id: \.self) { id in
                            HStack {
                                Text(names[id] ?? id)
                                Spacer()
                                Button("恢复显示") { setGoalHidden(false, id: id) }
                            }
                        }
                    }
                }
            }
        }.padding(18).frame(width: 460, height: 260, alignment: .topLeading).background(Art.sidebar)
    }

    private func changeBirthday(_ value: Int?) {
        do { try library.updateSpending { $0.birthdayMonth = value } }
        catch { library.error = error.localizedDescription }
    }

    private func goalList(_ goals: [SpendGoal]) -> some View {
        let monthly = goals.filter { !$0.carryover && !$0.meters.isEmpty }
        let crossMonth = goals.filter(\.carryover)
        let informational = goals.filter { !$0.carryover && $0.meters.isEmpty }
        let reached = monthly.filter(\.ready).count
        return VStack(alignment: .leading, spacing: 17) {
            HStack {
                Spacer()
                Button("新建达标目标", systemImage: "plus") {
                    goalEditor = Benefit(cardID: cardID, category: .spending, spendingRule: BenefitSpendingRule())
                }.controlSize(.small)
            }
            if !monthly.isEmpty {
                HStack {
                    Text("本月可达标权益").font(.title3.weight(.semibold))
                    Spacer()
                    Text("\(reached) / \(monthly.count) 项达标").font(.subheadline.monospacedDigit()).foregroundStyle(Art.jade)
                }
                if group != nil || cardID != nil {
                    Text("筛选适用权益，进度按各活动的完整范围计算。").font(.caption).foregroundStyle(Art.muted)
                }
                goalGrid(monthly)
            } else if crossMonth.isEmpty {
                Text("这个筛选下暂无已知的月度封顶目标").foregroundStyle(Art.muted)
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
            }
            if !crossMonth.isEmpty {
                Text("跨月累计").font(.title3.weight(.semibold)).padding(.top, 8)
                goalGrid(crossMonth)
            }
            if !informational.isEmpty {
                Text("基础积分和当期待核对").font(.title3.weight(.semibold)).padding(.top, 8)
                goalGrid(informational)
            }
            if let cardID, goals.isEmpty, let card = creditCards.first(where: { $0.id == cardID }) {
                Text("\(card.name) 的权益仍可在卡片详情查看，消费可照常录入。")
                    .font(.subheadline).foregroundStyle(Art.muted)
            }
        }
    }

    private func goalGrid(_ goals: [SpendGoal]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 278), spacing: 12, alignment: .top)], spacing: 12) {
            ForEach(goals) { goal in
                goalCard(goal)
            }
        }
    }

    private func goalCard(_ goal: SpendGoal) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Button { inspectedGoal = goal.id } label: {
                HStack(alignment: .top, spacing: 8) {
                    BankMark(bank: goal.bank, size: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(goal.title).font(.system(size: 14, weight: .semibold))
                        Text(goal.reward).font(.caption).foregroundStyle(Art.muted).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Art.muted)
                        .padding(.top, 4).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityHint("打开活动细则、达标进度和报名状态")
            if let plan = goal.planningAmount {
                Text(plan).font(.subheadline.weight(.semibold)).foregroundStyle(Art.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(goal.meters) { meter in progress(meter) }
            if let estimate = goal.estimate {
                Text(estimate).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Art.ink)
            } else if goal.meters.isEmpty || !goal.meters.contains(where: { if case .currency = $0.unit { return true }; return false }),
                      let amount = goal.progress.fields.first(where: { if case .money = $0.unit { return true }; return false }),
                      goal.progress.value(amount.id) > 0 {
                Text("\(amount.label) \(amount.unit.display(goal.progress.value(amount.id)))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Art.muted)
            }
            if let remainder = goal.remainingAmount {
                Text(remainder).font(.caption.monospacedDigit()).foregroundStyle(Art.muted)
            }
            HStack(spacing: 5) {
                Text(goal.stage).foregroundStyle(goal.ready ? Art.jade : Art.warmInk)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(goal.ready ? Art.jade.opacity(0.11) : Art.wash, in: Capsule())
                Spacer(minLength: 0)
                if goal.status != .confirmed { Text(goal.status.label).foregroundStyle(Art.muted) }
            }.font(.caption.weight(.medium))
            Divider().overlay(Art.stroke.opacity(0.45))
            HStack(spacing: 6) {
                if let id = goal.benefitID, let benefit = library.data.benefits.first(where: { $0.id == id }) {
                    Button("编辑目标", systemImage: "gearshape") { goalEditor = benefit }
                        .buttonStyle(StudioActionButtonStyle()).controlSize(.small)
                } else {
                    Button("自定义此目标", systemImage: "slider.horizontal.3") { customize(goal) }
                        .labelStyle(.iconOnly).buttonStyle(StudioActionButtonStyle()).controlSize(.small).help("自定义此目标")
                }
                if let checkpoint = goal.progress.checkpoint {
                    Label("手填至 \(SpendMonth.shortDay(checkpoint.through))", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(Art.jade)
                }
                Spacer(minLength: 0)
                Button(goal.progress.editAction, systemImage: "pencil") {
                    progressEditor = ProgressEdit(id: goal.id)
                }
                .buttonStyle(StudioActionButtonStyle()).controlSize(.small)
                .accessibilityLabel("\(goal.progress.editAction)，\(goal.title)")
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .topLeading).modifier(Panel(radius: 14))
        .contextMenu {
            Button("隐藏此活动", systemImage: "eye.slash") { setGoalHidden(true, id: goal.id) }
        }
    }

    private func customize(_ goal: SpendGoal) {
        let rule = goal.editableRule
        let details = [goal.rule, goal.source?.absoluteString].compactMap { $0 }.joined(separator: "\n\n")
        goalEditor = Benefit(cardID: goal.cardIDs.count == 1 ? goal.cardIDs.first : nil,
                             bank: goal.bank, title: goal.title + "（个人目标）", details: details,
                             category: .spending, spendingRule: rule)
    }

    private func progress(_ meter: SpendMeter) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(meter.label).lineLimit(1)
                Spacer(minLength: 0)
                Text(meter.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
                    .foregroundStyle(meter.met ? Art.jade : Art.muted)
            }.font(.caption).foregroundStyle(Art.muted)
            GeometryReader { proxy in
                Capsule().fill(Art.coolWash)
                    .overlay(alignment: .leading) {
                        Capsule().fill(meter.met ? Art.jade : Art.coral).frame(width: proxy.size.width * meter.fraction)
                    }
            }.frame(height: 6).accessibilityHidden(true)
        }
    }

    private func goalDetails(_ goal: SpendGoal) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BankMark(bank: goal.bank, size: 43)
                VStack(alignment: .leading, spacing: 5) {
                    Text(goal.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(goal.reward).font(.callout.weight(.semibold)).foregroundStyle(Art.warmInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("隐藏此活动", systemImage: "eye.slash") { setGoalHidden(true, id: goal.id) }
                    .labelStyle(.iconOnly).help("从所有月份隐藏；可在月度消费的更多菜单恢复")
                Button("关闭") { inspectedGoal = nil }.keyboardShortcut(.cancelAction)
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    goalScope(goal)
                    if !goal.meters.isEmpty { goalProgressPanel(goal) }
                    VStack(alignment: .leading, spacing: 9) {
                        Label("活动细则", systemImage: "list.bullet.rectangle").font(.headline)
                        BenefitRuleText(text: goal.rule)
                        if let source = goal.source {
                            Link(destination: source) {
                                Label("查看活动来源", systemImage: "arrow.up.right.square")
                            }.font(.callout).help(source.absoluteString)
                        }
                    }.padding(13).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 12))
                }.padding(18)
            }
            .frame(minHeight: 225, idealHeight: 460, maxHeight: 500)
            if goal.enroll {
                Divider()
                Toggle("本期已确认报名 / 开通", isOn: Binding(get: { goal.enrolled }, set: { value in
                    do {
                        try library.updateSpending { ledger in
                            ledger.setEnrolled(value, for: goal.enrollmentKeys)
                        }
                    } catch { library.error = error.localizedDescription }
                })).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(width: 560).background(Art.sidebar)
    }

    private func goalScope(_ goal: SpendGoal) -> some View {
        let cards = creditCards.filter { goal.cardIDs.contains($0.id) }
        let channels = SpendChannel.allCases.filter { $0 != .unknown && goal.channels.contains($0) }
        let dates = goal.progress.dates
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Label("跟踪卡片", systemImage: "creditcard")
                Text(cards.map(\.name).joined(separator: "、")).fixedSize(horizontal: false, vertical: true)
            }
            if !goal.progress.isManualOnly {
                GridRow {
                    Label("跟踪渠道", systemImage: "arrow.left.arrow.right")
                    Text(channels.count == SpendChannel.allCases.count - 1 ? "按活动细则统计" : channels.map(\.rawValue).joined(separator: "、"))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            GridRow {
                Label("统计区间", systemImage: "calendar")
                Text("\(PaymentReceipt.dateValue(dates.lowerBound)) 至 \(PaymentReceipt.dateValue(dates.upperBound))")
                    .monospacedDigit()
            }
            if goal.meters.isEmpty {
                GridRow {
                    Label("状态", systemImage: "flag")
                    Text(goal.status.label).foregroundStyle(Art.warmInk)
                }
            }
        }.font(.callout).padding(13).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 12))
    }

    private func goalProgressPanel(_ goal: SpendGoal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("达标进度", systemImage: "chart.bar.xaxis").font(.headline)
                Spacer()
                Text(goal.status.label + " · " + goal.stage).font(.caption.weight(.medium))
                    .foregroundStyle(goal.ready ? Art.jade : Art.warmInk)
            }
            if let plan = goal.planningAmount { Text(plan).font(.callout.weight(.semibold)) }
            ForEach(goal.meters) { meter in progress(meter) }
            if let remaining = goal.remainingAmount { Text(remaining).font(.caption.monospacedDigit()).foregroundStyle(Art.muted) }
            if let estimate = goal.estimate { Text(estimate).font(.subheadline.weight(.semibold)).monospacedDigit() }
            if let checkpoint = goal.progress.checkpoint {
                Label("手填截至 \(PaymentReceipt.dateValue(checkpoint.through))", systemImage: "pencil.line")
                    .font(.caption).foregroundStyle(Art.muted)
            }
            if !goal.unlockedTiers.isEmpty {
                Text("已达到 \(goal.unlockedTiers.joined(separator: "、"))").font(.callout).foregroundStyle(Art.jade)
            }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 12))
    }

    private var filteredLedger: SpendEntrySelection {
        SpendEntrySelection(entries: shownEntries, memo: memoFilter, status: paymentFilter)
    }

    private var entries: some View {
        let selection = filteredLedger
        let visible = selection.visible
        let paid = selection.matching.filter(\.isPaid)
        let planned = selection.matching.filter { $0.status == .planned }
        let cardsByID = Dictionary(creditCards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("大额流水").font(.title3.weight(.semibold))
                    Spacer(minLength: 12)
                    ledgerFilters
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("大额流水").font(.title3.weight(.semibold))
                    ledgerFilters
                }
            }
            HStack(spacing: 10) {
                ledgerSummary(.paid, count: paid.count, amount: totals(paid))
                ledgerSummary(.planned, count: planned.count, amount: totals(planned, amount: \.amount))
            }
            if visible.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("暂无符合筛选的流水").foregroundStyle(Art.muted)
                    if memoFilter != nil || paymentFilter != nil {
                        Button("清除流水筛选") {
                            memoFilterID = nil
                            paymentFilter = nil
                        }
                    } else {
                        Button("记大额", systemImage: "plus") { entryEditor = .init() }.disabled(creditCards.isEmpty)
                    }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { item in
                        let card = item.cardID.flatMap { cardsByID[$0] }
                        ledgerRow(item, card: card)
                        if item.id != visible.last?.id { Divider().padding(.leading, 51).padding(.trailing, 13) }
                    }
                }.modifier(Panel(radius: 13))
            }
        }
    }

    private var ledgerFilters: some View {
        HStack(spacing: 8) {
            styledMemoFilterMenu
            GlassSegments("流水状态", selection: $paymentFilter,
                          options: [(nil, "全部")] + SpendPaymentStatus.allCases.map { (Optional($0), $0.title) })
        }
    }

    @ViewBuilder private var styledMemoFilterMenu: some View {
        if #available(macOS 26, *) {
            memoFilterMenu
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .glassEffect(.regular.tint(memoFilter == nil ? nil : Art.coral.opacity(0.42))
                    .interactive(!reduceMotion), in: .capsule)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: memoFilterID)
        } else {
            memoFilterMenu
        }
    }

    private var memoFilterMenu: some View {
        Menu {
            Picker("按备注或收款人", selection: $memoFilterID) {
                Text("全部备注").tag(Optional<UUID>.none)
                ForEach(memoFilters) { filter in
                    Text(filter.title).tag(Optional(filter.id))
                }
            }.pickerStyle(.inline)
            Divider()
            Button("管理自定义筛选…", systemImage: "slider.horizontal.3") { editingMemoFilters = true }
        } label: {
            Label(memoFilter?.title ?? "备注筛选", systemImage: "line.3.horizontal.decrease.circle")
                .lineLimit(1)
                .frame(maxWidth: 125, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(memoFilter.map { "备注筛选，\($0.title)" } ?? "备注筛选")
        .help("按收款人或备注筛选大额流水")
    }

    private func ledgerSummary(_ status: SpendPaymentStatus, count: Int, amount: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(status.title).foregroundStyle(status == .paid ? Art.jade : Art.warmInk)
                Text("· \(count) 笔").foregroundStyle(Art.muted)
            }.font(.caption.weight(.medium))
            Text(amount).font(.headline).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(11).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 11))
    }

    private func ledgerRow(_ entry: SpendEntry, card: Card?) -> some View {
        let cardName = card.map(cardLabel)
            ?? entry.bankHint.map { "\(BankBrand.displayName(for: $0)) · 卡片待核对" } ?? "已移除卡片"
        let date = entry.hasExactDate ? SpendMonth.shortDay(entry.date) : "\(SpendMonth(entry.date).month) 月 · 日期待核对"
        let context = [entry.channel.rawValue, date, entry.recipient, entry.scene == .ordinary ? nil : entry.scene.rawValue]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 10) {
            Button {
                entryEditor = .init(entry: entry)
            } label: {
                HStack(spacing: 10) {
                    BankMark(bank: card?.bank ?? entry.bankHint ?? "", size: 31)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cardName).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(context).font(.caption).foregroundStyle(Art.muted).lineLimit(1)
                        if !entry.memo.isEmpty && entry.memo != entry.recipient {
                            Text(entry.memo).font(.caption).foregroundStyle(Art.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(SpendMoney.label(entry.amount, entry.currency)).monospacedDigit().font(.subheadline.weight(.semibold))
                        if entry.grossOnly == true {
                            Text("实付待核对").font(.caption).foregroundStyle(Art.warmInk)
                        } else if entry.isPaid && !entry.counts {
                            Text("不计奖").font(.caption).foregroundStyle(Art.muted)
                        }
                    }.fixedSize()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("编辑大额流水")
            Menu {
                ForEach(SpendPaymentStatus.allCases) { status in
                    Button(status.title) { changePaymentStatus(entry, to: status) }
                        .disabled(status == entry.status)
                }
            } label: {
                Text(entry.status.title).font(.caption.weight(.medium))
                    .foregroundStyle(entry.isPaid ? Art.jade : Art.warmInk)
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(entry.isPaid ? Art.jade.opacity(0.10) : Art.wash, in: Capsule())
            }.menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("支付状态，\(entry.status.label)")
        }.padding(.vertical, 10).padding(.horizontal, 13)
    }

    private func changePaymentStatus(_ entry: SpendEntry, to status: SpendPaymentStatus) {
        if status == .paid {
            entryEditor = .init(entry: entry, confirmingPayment: true)
            return
        }
        do {
            try library.updateSpending { ledger in
                guard let index = ledger.entries.firstIndex(where: { $0.id == entry.id }) else { return }
                ledger.entries[index].paymentStatus = status
            }
        } catch { library.error = error.localizedDescription }
    }

}

private struct ReceiptInboxSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var inbox: ReceiptInbox
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("手机记账", systemImage: "qrcode.viewfinder").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let url = inbox.url {
                HStack(spacing: 17) {
                    if let qr = makeSpendQR(url) {
                        Image(nsImage: qr).interpolation(.none).resizable().scaledToFit()
                            .frame(width: 174, height: 174).padding(12)
                            .background(.white, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("手机记账二维码")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label("正在接收", systemImage: "checkmark.circle.fill").font(.callout.weight(.semibold))
                            .foregroundStyle(Art.jade)
                        Text("用 iPhone 相机扫码").font(.headline)
                        Text("在手机网页粘贴付款截图，或从相册选择。核对后保存。")
                            .font(.callout).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(13).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 15))
                HStack {
                    Button(copied ? "已复制链接" : "复制网页链接", systemImage: "link") { copy(url) }
                    Spacer()
                    Button("更换链接") { copied = false; inbox.resetLink() }
                    Button("停止接收") { copied = false; inbox.stop() }
                }
                Text("iPhone 与 Mac 需在同一局域网，Mac 上保持 LookUp Cards 运行。")
                    .font(.caption).foregroundStyle(Art.muted)
            } else {
                Text("开启后用 iPhone 扫码，在网页粘贴付款截图或从相册选择。")
                    .foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
                if !inbox.addresses.isEmpty {
                    Picker("局域网地址", selection: $inbox.selectedAddress) {
                        ForEach(inbox.addresses) { address in Text(address.id).tag(Optional(address)) }
                    }
                } else {
                    Text("连接 Wi-Fi 或有线局域网后再检查。").foregroundStyle(Art.muted)
                }
                HStack {
                    Button("重新检查网络") { inbox.refreshAddresses() }
                    Spacer()
                    if inbox.starting { ProgressView().controlSize(.small) }
                    Button("开启接收") { inbox.start() }
                        .buttonStyle(StudioActionButtonStyle(prominent: true)).disabled(inbox.selectedAddress == nil || inbox.starting)
                }
            }
            if let issue = inbox.issue { Text(issue).font(.caption).foregroundStyle(.red) }
        }
        .padding(23).frame(width: 460).background(Art.sidebar)
        .onAppear { inbox.refreshAddresses() }
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
    }
}

private func cardLabel(_ card: Card) -> String {
    let tail = card.lastFour.isEmpty ? "" : " · \(card.lastFour)"
    return "\(card.displayBank) \(card.name)\(tail)"
}

private struct SpendEntryEditor: View {
    struct Item: Identifiable {
        let id = UUID()
        var entry: SpendEntry?
        var confirmingPayment = false
    }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    let item: Item
    let cards: [Card]
    let save: ([SpendEntry], Bool) throws -> Void
    @State private var cardID: UUID?
    @State private var amountText: String
    @State private var date: Date
    @State private var channel: SpendChannel
    @State private var scene: SpendScene
    @State private var currency: SpendCurrency
    @State private var counts: Bool
    @State private var recipient: String
    @State private var paymentStatus: SpendPaymentStatus
    @State private var memo: String
    @State private var gross: String
    @State private var unknownDate: Bool
    @State private var grossOnly: Bool
    @State private var detailsShown: Bool
    @State private var deletePrompt = false
    @State private var error: String?

    init(item: Item, cards: [Card], suggestedMonth: SpendMonth, suggestedCard: UUID?, suggestedChannel: SpendChannel,
         save: @escaping ([SpendEntry], Bool) throws -> Void) {
        self.item = item
        self.cards = cards
        self.save = save
        let original = item.entry
        let suggested = cards.first { $0.id == suggestedCard } ?? cards.first
        let selected = original == nil ? suggested?.id : original?.cardID
        _cardID = State(initialValue: selected)
        _amountText = State(initialValue: original.map { SpendMoney.editable($0.amount) } ?? "")
        let originalDate = original?.date ?? (suggestedMonth == SpendMonth(.now) ? .now : suggestedMonth.date(day: 1))
        _date = State(initialValue: item.confirmingPayment ? original?.suggestedPaymentDate() ?? originalDate : originalDate)
        _channel = State(initialValue: original?.channel ?? suggestedChannel)
        _scene = State(initialValue: original?.scene ?? .ordinary)
        _currency = State(initialValue: original?.currency ?? .preferred(for: cards.first { $0.id == selected }?.bank))
        _counts = State(initialValue: original?.counts ?? true)
        _recipient = State(initialValue: original?.recipient ?? "")
        _paymentStatus = State(initialValue: item.confirmingPayment ? .paid : original?.status ?? .paid)
        _memo = State(initialValue: original?.memo ?? "")
        _gross = State(initialValue: original?.orderAmount.map(SpendMoney.editable) ?? "")
        _unknownDate = State(initialValue: !item.confirmingPayment && original?.hasExactDate == false)
        _grossOnly = State(initialValue: original?.grossOnly == true)
        _detailsShown = State(initialValue: original.map {
            !$0.hasExactDate || $0.grossOnly == true || $0.scene != .ordinary || $0.orderAmount != nil || !$0.counts
        } ?? false)
    }

    private var title: String {
        if item.confirmingPayment { return "确认实付" }
        return item.entry == nil ? "记一笔大额" : "编辑大额流水"
    }

    private var editableDates: ClosedRange<Date> {
        let range = SpendMonth.entryDates
        guard let original = item.entry?.date else { return range }
        return min(original, range.lowerBound)...max(original, range.upperBound)
    }

    private var tokens: [String] {
        amountText.components(separatedBy: CharacterSet(charactersIn: "\n\r、；;")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(title, systemImage: "creditcard")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 11) {
                GridRow {
                    Text(grossOnly ? "券前金额" : paymentStatus == .paid ? "实际支付" : "计划金额")
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            TextField("例如 9998+8899", text: $amountText, axis: item.entry == nil ? .vertical : .horizontal)
                                .font(.system(.body, design: .monospaced)).textFieldStyle(.roundedBorder)
                                .lineLimit(1...3).focused($focused).accessibilityLabel("金额")
                            Picker("币种", selection: $currency) {
                                ForEach(SpendCurrency.allCases) { Text($0.label).tag($0) }
                            }.labelsHidden().fixedSize()
                        }
                        if item.entry == nil {
                            Text("支持算式，多笔可换行填写。")
                                .font(.caption).foregroundStyle(Art.muted)
                        }
                    }
                }
                GridRow {
                    Text("收款对象")
                    TextField("姓名、商户或 ☀️ / ☁️", text: $recipient)
                        .textFieldStyle(.roundedBorder).accessibilityLabel("收款对象")
                }
                GridRow {
                    Text("状态")
                    GlassSegments("支付状态", selection: Binding(get: { paymentStatus }, set: { newStatus in
                        if newStatus == .paid && paymentStatus == .planned, let entry = item.entry {
                            date = entry.suggestedPaymentDate()
                            unknownDate = false
                        }
                        paymentStatus = newStatus
                    }), options: SpendPaymentStatus.allCases.map { ($0, $0.title) }, width: nil)
                }
                GridRow {
                    Text("卡片")
                    Picker("卡片", selection: $cardID) {
                        if let bank = item.entry?.bankHint, item.entry?.cardID == nil {
                            Text("\(bank) · 卡片待核对").tag(Optional<UUID>.none)
                        }
                        if let cardID, !cards.contains(where: { $0.id == cardID }) { Text("原卡片").tag(Optional(cardID)) }
                        ForEach(cards) { Text(cardLabel($0)).tag(Optional($0.id)) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("支付渠道")
                    Picker("支付渠道", selection: $channel) {
                        ForEach(SpendChannel.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Text(paymentStatus == .paid ? "消费日" : "计划日")
                    DatePicker("消费日", selection: $date,
                               in: editableDates,
                               displayedComponents: .date).labelsHidden().disabled(unknownDate)
                }
            }
            DisclosureGroup("场景、券前金额和备注", isExpanded: $detailsShown) {
                details.padding(.top, 8)
            }
            if paymentStatus == .planned {
                Text("标为已刷后，合格消费会进入活动进度。")
                    .font(.caption).foregroundStyle(Art.muted)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                if item.entry != nil { Button("删除这笔", role: .destructive) { deletePrompt = true } }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(item.entry == nil && tokens.count > 1 ? "保存 \(tokens.count) 笔" : "保存") { submit() }
                    .keyboardShortcut(.defaultAction).buttonStyle(StudioActionButtonStyle(prominent: true))
                    .disabled((cardID == nil && item.entry?.bankHint == nil) || tokens.isEmpty)
            }
        }
        .padding(22).frame(width: 510)
        .background(Art.sidebar)
        .environment(\.timeZone, SpendMonth.calendar.timeZone).environment(\.calendar, SpendMonth.calendar)
        .onAppear { focused = true }
        .onChange(of: cardID) { _, selected in
            guard item.entry == nil else { return }
            currency = .preferred(for: cards.first { $0.id == selected }?.bank)
        }
        .confirmationDialog("删除这笔消费记录？", isPresented: $deletePrompt) {
            Button("删除", role: .destructive) {
                do { try save([], true); dismiss() }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            GridRow {
                Text("消费场景")
                Picker("消费场景", selection: $scene) {
                    ForEach(SpendScene.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
            }
            if channel == .wechat && tokens.count <= 1 {
                GridRow {
                    Text("券前金额")
                    TextField("可选，用于单笔券门槛", text: $gross).textFieldStyle(.roundedBorder)
                }
            }
            if item.entry?.hasExactDate == false {
                GridRow {
                    Text("日期状态")
                    Toggle("只知道消费月份", isOn: $unknownDate)
                }
            }
            if item.entry?.grossOnly == true {
                GridRow {
                    Text("金额状态")
                    Toggle("实付仍待核对", isOn: $grossOnly)
                }
            }
            GridRow {
                Text("备注")
                TextField("可选", text: $memo).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Toggle("计入合格消费", isOn: $counts)
            }
        }
    }

    private func submit() {
        guard cardID != nil || item.entry?.bankHint != nil else { return }
        let parsed = tokens.compactMap(SpendMoney.expression).filter { $0 > 0 }
        guard !parsed.isEmpty, parsed.count == tokens.count, item.entry == nil || parsed.count == 1 else {
            error = "请检查算式，每笔实付金额须大于 0。"
            return
        }
        let grossAmount = parsed.count == 1 && channel == .wechat ? SpendMoney.expression(gross) : nil
        if !gross.isEmpty && channel == .wechat && parsed.count == 1 && (grossAmount == nil || grossAmount! < parsed[0]) {
            error = "券前金额应大于或等于实际支付。"
            return
        }
        let payee = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let records = parsed.map { amount in
            SpendEntry(id: item.entry?.id ?? UUID(), cardID: cardID, amount: amount, currency: currency,
                       date: date, channel: channel, scene: scene,
                       counts: counts, memo: memo.trimmingCharacters(in: .whitespacesAndNewlines), orderAmount: grossAmount,
                       bankHint: item.entry?.bankHint, reportedBy: unknownDate ? item.entry?.reportedBy : nil,
                       grossOnly: grossOnly ? true : nil, receiptFingerprint: item.entry?.receiptFingerprint,
                       recipient: payee.isEmpty ? nil : payee, paymentStatus: paymentStatus)
        }
        do { try save(records, false); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
