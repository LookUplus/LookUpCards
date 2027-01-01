import SwiftUI

struct CardEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Card
    @State private var limitDraft: String
    @State private var cardNumber = ""
    @State private var numberAction: NumberAction = .keep
    @State private var error: String?
    @State private var saving = false
    @State private var choosingArtwork = false
    @FocusState private var focus: Field?

    private let existing: Bool
    private let canEditTail: Bool
    private let savedCards: [Card]
    private let onSave: (Card, String?) async throws -> Void

    private enum Field { case name, number, tail }
    private enum NumberAction { case keep, replace, clear }

    init(card: Card, savedCards: [Card], onSave: @escaping (Card, String?) async throws -> Void) {
        var draft = card
        draft.bank = BankBrand.displayName(for: card.bank)
        _draft = State(initialValue: draft)
        _limitDraft = State(initialValue: card.limit ?? "")
        existing = !card.name.isEmpty
        canEditTail = card.lastFour.isEmpty || card.tailOnly == true
        self.savedCards = savedCards
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            EditorHeader(title: "\(existing ? "编辑" : "添加")\(draft.kind.title)", symbol: draft.kind.icon)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    EditorField(title: "卡片名称") {
                        TextField(draft.kind == .credit ? "例如 尊享白金卡" : "例如 工资卡", text: $draft.name)
                            .accessibilityLabel("卡片名称")
                            .focused($focus, equals: .name)
                    }
                    HStack(spacing: 14) {
                        EditorField(title: "发卡行") {
                            BankField(name: $draft.bank, label: "发卡行")
                        }
                        EditorField(title: "卡组织") {
                            TextField("例如 银联", text: $draft.network)
                                .accessibilityLabel("卡组织")
                        }
                    }
                    numberAndExpiry
                    EditorField(title: draft.kind.limitTitle) {
                        TextField(draft.kind == .credit ? "例如 30,000 元" : "例如 1 万元", text: $limitDraft)
                            .accessibilityLabel(draft.kind.limitTitle)
                    }
                    cardArtwork
                    EditorField(title: "年费") {
                        TextEditor(text: $draft.annualFee)
                            .font(.body)
                            .frame(height: 80)
                            .accessibilityLabel("年费")
                            .editorTextArea()
                        if draft.kind == .credit {
                            Text("可以记录金额、刷免条件、扣费月份和积分抵扣规则。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .textFieldStyle(.roundedBorder)
                .padding(24)
                .disabled(saving)
            }
            Divider()
            EditorFooter(error: error, saving: saving, cancel: { dismiss() }, save: save)
        }
        .frame(width: 560, height: 570)
        .background(Art.sidebar)
        .task { if !existing { focus = .name } }
        .sheet(isPresented: $choosingArtwork) {
            CardArtworkChooser(card: draft, savedCards: savedCards, apply: applyArtwork)
        }
    }

    private var numberAndExpiry: some View {
        HStack(alignment: .top, spacing: 14) {
            EditorField(title: "卡号") {
                switch numberAction {
                case .keep:
                    if canEditTail {
                        HStack {
                            TextField("仅尾号（可选）", text: $draft.lastFour)
                                .accessibilityLabel("卡号尾号")
                                .focused($focus, equals: .tail)
                            Button("完整卡号…", action: prepareNumber).fixedSize()
                        }
                    } else {
                        HStack {
                            Text("••••  \(draft.lastFour)")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Menu("卡号操作") {
                                Button("更换卡号…", action: prepareNumber)
                                Button("清除卡号", role: .destructive) { numberAction = .clear }
                            }
                            .fixedSize()
                        }
                    }
                case .replace:
                    HStack {
                        SecureField("输入完整卡号", text: $cardNumber)
                            .accessibilityLabel("输入完整卡号")
                            .focused($focus, equals: .number)
                        Button("撤销", action: resetNumber)
                    }
                case .clear:
                    HStack {
                        Text("保存后清除卡号")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("撤销", action: resetNumber)
                    }
                }
                Text("完整卡号保存在 Mac 钥匙串。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            EditorField(title: "有效期") {
                TextField("例如 12/28", text: $draft.expiry)
                    .accessibilityLabel("有效期")
            }
            .frame(width: 130)
        }
    }

    private var cardArtwork: some View {
        let custom = draft.customArtwork.flatMap(NSImage.init(data:))
        let builtIn = custom == nil ? CardArtwork.matching(draft) : nil
        let title = custom != nil ? (draft.customArtworkSource == .cardentify ? "Cardentify 卡面" : "自定义卡面")
            : builtIn?.name ?? "通用卡面"
        return EditorField(title: "卡面") {
            HStack(spacing: 11) {
                Group {
                    if let image = custom ?? builtIn?.image {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "creditcard").font(.title3).foregroundStyle(Art.muted)
                    }
                }
                .frame(width: 78, height: 49).background(Art.canvas, in: RoundedRectangle(cornerRadius: 7))
                .clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 6)
                Button("选择卡面…", systemImage: "photo.on.rectangle") { choosingArtwork = true }
            }
        }
    }

    private func applyArtwork(_ selection: CardArtworkSelection) {
        switch selection {
        case .builtIn(let id):
            draft.artworkID = id
            draft.customArtwork = nil
            draft.customArtworkSource = nil
        case .image(let data, let source):
            draft.artworkID = nil
            draft.customArtwork = data
            draft.customArtworkSource = source
        }
    }

    private func prepareNumber() {
        numberAction = .replace
        focus = .number
    }

    private func resetNumber() {
        cardNumber = ""
        numberAction = .keep
    }

    private func save() {
        var card = draft
        card.name = card.name.editorTrimmed
        card.bank = BankBrand.displayName(for: card.bank)
        card.network = card.network.editorTrimmed
        card.expiry = card.expiry.editorTrimmed
        card.annualFee = card.annualFee.editorTrimmed
        let limit = limitDraft.editorTrimmed
        card.limit = limit.isEmpty ? nil : limit
        if let selection = card.artworkID, selection != CardArtwork.genericID,
           !CardArtwork.choices(for: card).contains(where: { $0.id == selection }) {
            card.artworkID = nil
        }
        guard !card.name.isEmpty else {
            error = "请输入卡片名称。"
            focus = .name
            return
        }
        let replacement: String?
        switch numberAction {
        case .keep:
            replacement = nil
            if canEditTail {
                let entered = card.lastFour.editorTrimmed.folding(options: .widthInsensitive, locale: nil)
                guard entered.isEmpty || entered.count == 4 && entered.allSatisfy({ ("0"..."9").contains($0) }) else {
                    error = "尾号需要 4 位数字。"
                    focus = .tail
                    return
                }
                card.lastFour = entered
                card.tailOnly = entered.isEmpty ? nil : true
            }
        case .clear:
            replacement = ""
            card.lastFour = ""
        case .replace:
            let entered = cardNumber.folding(options: .widthInsensitive, locale: nil)
                .filter { !$0.isWhitespace && $0 != "-" }
            guard (12...19).contains(entered.count), entered.allSatisfy({ ("0"..."9").contains($0) }) else {
                error = "卡号需要 12–19 位数字。"
                focus = .number
                return
            }
            replacement = entered
            card.lastFour = String(entered.suffix(4))
        }
        error = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                try await onSave(card, replacement)
                resetNumber()
                dismiss()
            } catch let failure {
                error = failure.localizedDescription
            }
        }
    }
}

struct BenefitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Benefit
    @State private var scheduled: Bool
    @State private var firstDate: Date
    @State private var repeats: [EditableRepeat]
    @State private var hasProgress: Bool
    @State private var progressText: String
    @State private var targetText: String
    @State private var automatic: Bool
    @State private var replaceTemplate: Bool
    @State private var spendingRule: BenefitSpendingRule
    @State private var goalAmount: String
    @State private var goalPurchases: String
    @State private var goalMinimum: String
    @State private var goalPoints: String
    @State private var showRenewal: Bool
    @State private var renewal: RenewalReview
    @State private var renewalLinks: String
    @State private var publish = false
    @State private var error: String?
    @State private var saving = false
    @FocusState private var titleFocused: Bool

    private let originalSchedule: Schedule
    private let existing: Bool
    private let cards: [Card]
    private let onSave: (Benefit, Bool) async throws -> Void

    private struct EditableRepeat: Identifiable {
        let id = UUID()
        var rule: RepeatRule
    }

    init(benefit: Benefit, cards: [Card], newTemplateCopy: Bool = false, onSave: @escaping (Benefit, Bool) async throws -> Void) {
        var draft = benefit
        draft.bank = BankBrand.displayName(for: benefit.bank)
        _draft = State(initialValue: draft)
        _scheduled = State(initialValue: benefit.schedule.date != nil)
        existing = !benefit.title.isEmpty && !newTemplateCopy
        originalSchedule = benefit.schedule
        let defaultDate = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0,
            of: Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()) ?? Date()
        _firstDate = State(initialValue: benefit.schedule.date ?? defaultDate)
        _repeats = State(initialValue: benefit.schedule.repeatRules.map { EditableRepeat(rule: $0) })
        _hasProgress = State(initialValue: benefit.target != nil || benefit.progress != nil)
        _progressText = State(initialValue: benefit.progress.map { String($0) } ?? "")
        _targetText = State(initialValue: benefit.target.map { String($0) } ?? "")
        let rule = benefit.spendingRule ?? BenefitSpendingRule()
        _replaceTemplate = State(initialValue: !newTemplateCopy)
        _automatic = State(initialValue: benefit.spendingRule != nil)
        _spendingRule = State(initialValue: rule)
        _goalAmount = State(initialValue: rule.amount.map(SpendMoney.editable) ?? "")
        _goalPurchases = State(initialValue: rule.purchases.map { String($0) } ?? "")
        _goalMinimum = State(initialValue: rule.minimumPurchase.map(SpendMoney.editable) ?? "")
        _goalPoints = State(initialValue: rule.points.map { String($0) } ?? "")
        _showRenewal = State(initialValue: benefit.renewal != nil)
        _renewal = State(initialValue: benefit.renewal ?? RenewalReview(year: Calendar.current.component(.year, from: .now) + 1,
                                                                     status: .provisional, summary: ""))
        _renewalLinks = State(initialValue: benefit.renewal?.sources.map(\.absoluteString).joined(separator: "\n") ?? "")
        self.cards = cards
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            EditorHeader(title: existing ? "编辑权益" : "添加权益", symbol: draft.category.icon)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    overview
                    Divider()
                    progressSection
                    Divider()
                    automaticSection
                    Divider()
                    renewalSection
                    Divider()
                    scheduleSection
                    Divider()
                    appleRemindersSection
                }
                .textFieldStyle(.roundedBorder)
                .padding(24)
                .disabled(saving)
            }
            Divider()
            EditorFooter(error: error, saving: saving, cancel: { dismiss() }, save: save)
        }
        .frame(width: 640, height: 680)
        .background(Art.sidebar)
        .task { if !existing { titleFocused = true } }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $hasProgress) {
                Label("记录达标进度", systemImage: "chart.bar.xaxis")
                    .font(.headline)
            }
            if hasProgress {
                HStack(alignment: .top, spacing: 14) {
                    EditorField(title: "当前") {
                        TextField("0", text: $progressText).accessibilityLabel("当前进度")
                    }
                    EditorField(title: "目标") {
                        TextField("例如 10000", text: $targetText).accessibilityLabel("达标目标")
                    }
                    EditorField(title: "单位") {
                        TextField("元 / 笔 / 积分", text: $draft.progressUnit).accessibilityLabel("进度单位")
                    }
                }
            }
        }
    }

    private var automaticSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle(isOn: $automatic) {
                Label("加入月度消费达标进度", systemImage: "chart.bar.xaxis").font(.headline)
            }
            if automatic {
                HStack {
                    Picker("统计周期", selection: $spendingRule.period) {
                        ForEach(BenefitSpendingRule.Period.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("币种", selection: $spendingRule.currency) {
                        ForEach(SpendCurrency.allCases) { Text($0.label).tag($0) }
                    }
                }
                if spendingRule.period == .fixed {
                    HStack {
                        DatePicker("开始", selection: $spendingRule.starts, displayedComponents: .date)
                        DatePicker("结束", selection: $spendingRule.ends, displayedComponents: .date)
                    }
                }
                HStack {
                    EditorField(title: "消费金额") { TextField("选填", text: $goalAmount).accessibilityLabel("目标消费金额") }
                    EditorField(title: "消费笔数") { TextField("选填", text: $goalPurchases).accessibilityLabel("目标消费笔数") }
                    EditorField(title: "单笔最低金额") { TextField("选填", text: $goalMinimum).accessibilityLabel("单笔最低金额") }
                    EditorField(title: "积分目标") { TextField("选填", text: $goalPoints).accessibilityLabel("积分目标") }
                }
                HStack {
                    Menu(spendingRule.channels.isEmpty ? "全部渠道" : "已选 \(spendingRule.channels.count) 个渠道") {
                        Button("全部渠道") { spendingRule.channels.removeAll() }
                        Divider()
                        ForEach(SpendChannel.allCases) { channel in
                            Toggle(channel.rawValue, isOn: Binding(get: { spendingRule.channels.contains(channel) }, set: { enabled in
                                if enabled { spendingRule.channels.insert(channel) } else { spendingRule.channels.remove(channel) }
                            }))
                        }
                    }.accessibilityLabel("达标渠道")
                    Toggle("需要报名", isOn: $spendingRule.requiresEnrollment)
                    Spacer()
                }
                if [goalAmount, goalPurchases, goalPoints].filter({ !$0.editorTrimmed.isEmpty }).count > 1 {
                    Picker("达标条件", selection: Binding(get: { spendingRule.anyTargetSuffices == true },
                                                    set: { spendingRule.anyTargetSuffices = $0 ? true : nil })) {
                        Text("全部满足").tag(false)
                        Text("满足任一项").tag(true)
                    }
                }
                if !goalMinimum.editorTrimmed.isEmpty && !goalAmount.editorTrimmed.isEmpty && !goalPurchases.editorTrimmed.isEmpty {
                    Toggle("单笔最低金额仅用于统计笔数", isOn: Binding(get: { spendingRule.minimumForCountOnly == true },
                        set: { spendingRule.minimumForCountOnly = $0 ? true : nil }))
                }
                EditorField(title: "达标奖励") {
                    TextField("例如 100 元券或 50,000 积分", text: $spendingRule.reward).accessibilityLabel("达标奖励")
                }
                Text("填写至少一项目标。金额和笔数会累计合格流水，积分可填银行实际发放值。")
                    .font(.caption).foregroundStyle(Art.muted)
                if spendingRule.replacesTemplate != nil {
                    Toggle("用此目标替换内置活动", isOn: $replaceTemplate)
                    Text(replaceTemplate ? "适用月份将按上方条件计算。请核对活动是否另有分档或指定商户要求。" : "个人目标单独统计，内置活动继续按原规则计算。")
                        .font(.caption).foregroundStyle(Art.muted)
                }
            }
        }
    }

    private var renewalSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle(isOn: $showRenewal) {
                Label("活动续期核对", systemImage: "calendar.badge.checkmark").font(.headline)
            }
            if showRenewal {
                HStack {
                    TextField("年份", value: $renewal.year, format: .number.grouping(.never))
                        .frame(width: 67).accessibilityLabel("续期年份")
                    Picker("续期状态", selection: $renewal.status) {
                        ForEach(RenewalReview.Status.allCases) { Text($0.label).tag($0) }
                    }
                }
                EditorField(title: "核对说明") {
                    TextEditor(text: $renewal.summary).frame(height: 57).editorTextArea().accessibilityLabel("续期核对说明")
                }
                EditorField(title: "来源链接（每行一个）") {
                    TextEditor(text: $renewalLinks).frame(height: 55).editorTextArea().accessibilityLabel("续期来源链接")
                }
            }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 14) {
            EditorField(title: "简洁标题") {
                TextField("例如 大山白 · 本月消费达标", text: $draft.title)
                    .accessibilityLabel("简洁标题")
                    .focused($titleFocused)
            }
            HStack(alignment: .top, spacing: 14) {
                EditorField(title: "关联卡片") {
                    Picker("关联卡片", selection: $draft.cardID) {
                        Text("银行通用 / 无关联").tag(nil as UUID?)
                        if let id = draft.cardID, !cards.contains(where: { $0.id == id }) {
                            Text("原卡片").tag(Optional(id))
                        }
                        ForEach(cards) { card in
                            Text([card.bank, card.name, card.network, card.lastFour.isEmpty ? "" : "•••• \(card.lastFour)"]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .tag(Optional(card.id))
                        }
                    }
                    .labelsHidden()
                }
                EditorField(title: "分类") {
                    Picker("分类", selection: $draft.category) {
                        ForEach(BenefitKind.allCases, id: \.self) { kind in
                            Label(kind.rawValue, systemImage: kind.icon).tag(kind)
                        }
                    }
                    .labelsHidden()
                }
                .frame(width: 148)
            }
            if draft.cardID == nil {
                EditorField(title: "发卡行 / 分区") {
                    BankField(name: $draft.bank, label: "发卡行 / 分区")
                }
            }
            EditorField(title: "权益细则") {
                TextEditor(text: $draft.details)
                    .font(.body)
                    .frame(minHeight: 95, idealHeight: 110)
                    .accessibilityLabel("权益细则")
                    .editorTextArea()
                Text("可填写达标口径、渠道、领取方式、有效期和参考链接。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("提醒时间", systemImage: "calendar.badge.clock")
                .font(.headline)
            Toggle("设置提醒日期", isOn: $scheduled)
            if scheduled {
                HStack(alignment: .firstTextBaseline) {
                    DatePicker("提醒日期", selection: $firstDate,
                               displayedComponents: draft.schedule.hasTime ? [.date, .hourAndMinute] : .date)
                    Spacer()
                    Toggle("指定时间", isOn: $draft.schedule.hasTime)
                }
                if repeats.isEmpty {
                    Text("单次提醒")
                        .foregroundStyle(.secondary)
                }
                ForEach($repeats) { $entry in
                    let id = entry.id
                    RepeatEditor(rule: $entry.rule, firstDate: firstDate) {
                        repeats.removeAll { $0.id == id }
                    }
                }
                if repeats.isEmpty {
                    Button {
                        repeats.append(EditableRepeat(rule: RepeatRule(frequency: .weekly)))
                    } label: {
                        Label("添加重复规则", systemImage: "plus.circle")
                    }
                }
                Text("每条 Apple 提醒事项支持一套重复规则。需要每周和每月各提醒一次时，可在同一张卡下分别建立。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var appleRemindersSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle(draft.reminderID == nil ? "同步到 Apple 提醒事项" : "同时更新 Apple 提醒事项", isOn: $publish)
            Text("同步简洁标题、日期和重复设置，提醒链接可打开此应用查看细则。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func save() {
        var benefit = draft
        benefit.title = benefit.title.editorTrimmed
        benefit.bank = BankBrand.displayName(for: benefit.bank)
        guard !benefit.title.isEmpty else {
            error = "请输入提醒标题。"
            titleFocused = true
            return
        }
        if let card = cards.first(where: { $0.id == benefit.cardID }) {
            benefit.bank = card.bank
        }
        if automatic {
            var rule = spendingRule
            rule.amount = SpendMoney.expression(goalAmount.editorTrimmed)
            rule.purchases = Int64(goalPurchases.editorTrimmed)
            rule.minimumPurchase = SpendMoney.expression(goalMinimum.editorTrimmed)
            rule.points = Int64(goalPoints.editorTrimmed)
            let fields = [(goalAmount, rule.amount), (goalPurchases, rule.purchases),
                          (goalMinimum, rule.minimumPurchase), (goalPoints, rule.points)]
            guard fields.allSatisfy({ $0.0.editorTrimmed.isEmpty || ($0.1 ?? 0) > 0 }),
                  rule.amount != nil || rule.purchases != nil || rule.points != nil else {
                error = "请填写有效的金额、笔数或积分目标。"
                return
            }
            guard benefit.cardID != nil || !benefit.bank.isEmpty else {
                error = "请为达标目标关联卡片或选择发卡行。"
                return
            }
            let calendar = SpendMonth.calendar
            guard rule.period != .fixed || calendar.startOfDay(for: rule.starts) <= calendar.startOfDay(for: rule.ends) else {
                error = "活动结束日期应与开始日期同日或更晚。"
                return
            }
            if !replaceTemplate { rule.replacesTemplate = nil }
            if rule.purchases == nil { rule.minimumForCountOnly = nil }
            rule.reward = rule.reward.editorTrimmed
            benefit.spendingRule = rule
        } else { benefit.spendingRule = nil }
        if showRenewal {
            var review = renewal
            let addresses = renewalLinks.split(whereSeparator: \.isNewline).map { String($0).editorTrimmed }.filter { !$0.isEmpty }
            review.sources = addresses.compactMap { address in
                guard let url = URL(string: address), url.host != nil,
                      ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
                return url
            }
            guard (2000...2200).contains(review.year), review.sources.count == addresses.count else {
                error = "请核对续期年份和来源链接。"
                return
            }
            review.summary = review.summary.editorTrimmed
            benefit.renewal = review
        } else { benefit.renewal = nil }
        if hasProgress {
            let current = progressText.editorTrimmed
            guard let progress = current.isEmpty ? 0 : parseAmount(current), progress >= 0,
                  let target = parseAmount(targetText), target > 0 else {
                error = "请输入非负的当前进度和大于零的目标。"
                return
            }
            benefit.progress = progress
            benefit.target = target
            benefit.progressUnit = benefit.progressUnit.editorTrimmed
        } else {
            benefit.progress = nil
            benefit.target = nil
        }
        benefit.schedule.date = scheduled ? firstDate : nil
        // An imported reminder may have repeat rules but no due date.
        if scheduled || originalSchedule.date != nil {
            benefit.schedule.repeatRules = scheduled ? repeats.map(\.rule) : []
        }
        if scheduled, benefit.schedule != originalSchedule,
           let end = repeats.compactMap(\.rule.end).min(),
           Calendar.current.startOfDay(for: end) < Calendar.current.startOfDay(for: firstDate) {
            error = "重复结束日期需要与提醒日期同日或更晚。"
            return
        }
        error = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                try await onSave(benefit, publish)
                dismiss()
            } catch let failure {
                error = failure.localizedDescription
            }
        }
    }

    private func parseAmount(_ text: String) -> Double? {
        let cleaned = text.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: ",", with: "")
            .editorTrimmed
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }
}

private struct RepeatEditor: View {
    @Binding var rule: RepeatRule
    let firstDate: Date
    let remove: () -> Void

    private enum End: String, CaseIterable { case never = "不结束", date = "指定日期", count = "指定次数" }
    private let weekdays = [(2, "周一"), (3, "周二"), (4, "周三"), (5, "周四"), (6, "周五"), (7, "周六"), (1, "周日")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("重复", selection: frequency) {
                    Text("按天").tag(Frequency.daily)
                    Text("按周").tag(Frequency.weekly)
                    Text("按月").tag(Frequency.monthly)
                    Text("按年").tag(Frequency.yearly)
                }
                Stepper("每 \(rule.interval) \(unit)", value: $rule.interval, in: 1...999)
                    .fixedSize()
                Spacer()
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("移除此规则")
                .accessibilityLabel("移除此重复规则")
            }
            if rule.frequency == .weekly {
                HStack(spacing: 5) {
                    ForEach(weekdays, id: \.0) { number, label in
                        choice(label, value: number, selection: weeklyDays)
                    }
                }
                defaultHint(ifEmpty: rule.weekdays, text: "未选择时使用提醒日期所在的星期。")
            }
            if rule.frequency == .monthly {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 8), spacing: 5) {
                    ForEach(1...31, id: \.self) { day in
                        choice("\(day)", value: day, selection: $rule.monthDays, label: "每月 \(day) 日")
                    }
                    choice("月底", value: -1, selection: $rule.monthDays)
                }
                defaultHint(ifEmpty: rule.monthDays, text: "未选择时使用提醒日期对应的每月日期。")
            }
            if hasAdvancedDays {
                Text(rule.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Picker("结束", selection: endMode) {
                    ForEach(End.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }
                if rule.end != nil {
                    DatePicker("重复结束日期", selection: Binding(
                        get: { rule.end ?? firstDate }, set: { rule.end = $0 }
                    ), displayedComponents: .date)
                    .labelsHidden()
                } else if rule.count != nil {
                    Stepper("\(rule.count ?? 1) 次", value: Binding(
                        get: { rule.count ?? 1 }, set: { rule.count = $0 }
                    ), in: 1...9999)
                    .fixedSize()
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(Art.coolWash, in: RoundedRectangle(cornerRadius: 10))
    }

    private var frequency: Binding<Frequency> {
        Binding(get: { rule.frequency }, set: { newValue in
            guard newValue != rule.frequency else { return }
            rule = RepeatRule(frequency: newValue, interval: rule.interval, end: rule.end, count: rule.count)
        })
    }

    private var unit: String {
        switch rule.frequency {
        case .daily: "天"
        case .weekly: "周"
        case .monthly: "个月"
        case .yearly: "年"
        }
    }

    private var weeklyDays: Binding<[Int]> {
        Binding(get: { rule.weekdays }, set: { selection in
            let preserved = rule.weekdays.enumerated().compactMap { index, day -> (Int, Int)? in
                guard selection.contains(day) else { return nil }
                return (day, rule.weekdayOrdinals.indices.contains(index) ? rule.weekdayOrdinals[index] : 0)
            }
            let added = selection.filter { !rule.weekdays.contains($0) }.map { ($0, 0) }
            rule.weekdays = (preserved + added).map(\.0)
            rule.weekdayOrdinals = (preserved + added).map(\.1)
        })
    }

    private var hasAdvancedDays: Bool {
        rule.weekdayOrdinals.contains(where: { $0 != 0 }) || !rule.months.isEmpty
            || !rule.weekOfYear.isEmpty || !rule.dayOfYear.isEmpty || !rule.positions.isEmpty
            || rule.monthDays.contains(where: { $0 < -1 })
    }

    private var endMode: Binding<End> {
        Binding(get: {
            if rule.end != nil { return .date }
            return rule.count == nil ? .never : .count
        }, set: { choice in
            switch choice {
            case .never: rule.end = nil; rule.count = nil
            case .date: rule.end = firstDate; rule.count = nil
            case .count: rule.end = nil; rule.count = 12
            }
        })
    }

    private func choice(_ title: String, value: Int, selection: Binding<[Int]>, label: String? = nil) -> some View {
        Toggle(title, isOn: Binding(
            get: { selection.wrappedValue.contains(value) },
            set: { selected in
                var values = Set(selection.wrappedValue)
                if selected { values.insert(value) } else { values.remove(value) }
                selection.wrappedValue = values.sorted()
            }
        ))
        .toggleStyle(.button)
        .controlSize(.small)
        .accessibilityLabel(label ?? title)
    }

    @ViewBuilder
    private func defaultHint(ifEmpty values: [Int], text: String) -> some View {
        if values.isEmpty {
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct BankField: View {
    @Environment(\.bankProfiles) private var profiles
    @Binding var name: String
    let label: String

    var body: some View {
        HStack(spacing: 7) {
            BankMark(bank: name, size: 28)
            TextField("例如 建设银行", text: $name)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(label)
            Menu {
                ForEach(BankBrand.all) { bank in Button(bank.name) { name = bank.name } }
                if profiles.contains(where: { BankBrand.match($0.name) == nil }) {
                    Divider()
                    ForEach(profiles.filter { BankBrand.match($0.name) == nil }) { profile in
                        Button(profile.name) { name = profile.name }
                    }
                }
            } label: {
                Image(systemName: "list.bullet")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("选择银行")
            .help("选择已内置图标的银行")
        }
    }
}

struct BankProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: BankProfile
    @State private var website = ""
    @State private var error: String?
    let onSave: (BankProfile) throws -> Void

    var body: some View {
        VStack(spacing: 0) {
            EditorHeader(title: draft.name.isEmpty ? "添加银行" : "银行资料", symbol: "building.columns")
            Divider()
            VStack(alignment: .leading, spacing: 17) {
                EditorField(title: "银行名称") {
                    BankField(name: $draft.name, label: "银行名称")
                    Text("可选预置银行，也可输入自定义名称。")
                        .font(.caption).foregroundStyle(Art.muted)
                }
                EditorField(title: "银行标识") {
                    ArtworkPicker(artwork: $draft.logo, label: "自定义 Logo", maxDimension: 256)
                }
                EditorField(title: "官网（可选）") {
                    TextField("https://", text: $website).accessibilityLabel("银行官网")
                }
                EditorField(title: "备注") {
                    TextEditor(text: $draft.notes).frame(height: 85).editorTextArea()
                        .accessibilityLabel("银行备注")
                }
            }.padding(24).textFieldStyle(.roundedBorder)
            Divider()
            EditorFooter(error: error, saving: false, cancel: { dismiss() }, save: save)
        }
        .frame(width: 510).background(Art.sidebar)
        .onAppear { website = draft.website?.absoluteString ?? "" }
    }

    private func save() {
        let address = website.editorTrimmed
        let url = URL(string: address)
        if !address.isEmpty, url?.host == nil || !["http", "https"].contains(url?.scheme?.lowercased() ?? "") {
            error = "请输入完整的官网地址。"
            return
        }
        var profile = draft
        profile.website = address.isEmpty ? nil : url
        profile.notes = profile.notes.editorTrimmed
        do { try onSave(profile); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

struct EditorHeader: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Art.warmInk)
                .frame(width: 43, height: 43)
                .background(Art.wash, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Art.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 17)
    }
}

struct EditorField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct EditorFooter: View {
    let error: String?
    let saving: Bool
    let cancel: () -> Void
    let save: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
            Spacer(minLength: 10)
            if saving { ProgressView().controlSize(.small) }
            Button("取消", action: cancel)
                .keyboardShortcut(.cancelAction)
                .disabled(saving)
            Button("保存", action: save)
                .buttonStyle(StudioActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(saving)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

private extension View {
    func editorTextArea() -> some View {
        scrollContentBackground(.hidden)
            .padding(5)
            .background(Art.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Art.stroke))
    }
}

private extension String {
    var editorTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
