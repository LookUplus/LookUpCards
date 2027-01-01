import SwiftUI

struct SpendProgressEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: String?
    @State private var through: Date
    @State private var includesWeek: Bool?
    @State private var input: [String: String]
    @State private var error: String?

    let goal: SpendGoal
    let preview: (SpendCheckpoint?) -> SpendGoal
    let save: (SpendCheckpoint?) throws -> Void

    init(goal: SpendGoal, preview: @escaping (SpendCheckpoint?) -> SpendGoal,
         save: @escaping (SpendCheckpoint?) throws -> Void) {
        self.goal = goal
        self.preview = preview
        self.save = save
        let saved = goal.progress.checkpoint
        _includesWeek = State(initialValue: saved.map(\.countsCutoffWeek))
        _through = State(initialValue: saved?.through ?? goal.progress.suggestedDate)
        _input = State(initialValue: Dictionary(uniqueKeysWithValues: goal.progress.fields.compactMap { field in
            saved?.values[field.id].map { (field.id, field.unit.editable($0)) }
        }))
    }

    private var typed: [SpendProgressField] {
        goal.progress.fields.filter { input[$0.id]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
    }

    private var values: [String: Int64] {
        Dictionary(uniqueKeysWithValues: typed.compactMap { field in
            input[field.id].flatMap(field.unit.parse).map { (field.id, $0) }
        })
    }

    private var weeklyField: SpendProgressField? {
        goal.progress.fields.first { if case .weeks = $0.unit { return true }; return false }
    }

    private var previousWeeks: Int64 {
        let days = SpendMonth.calendar.dateComponents([.day], from: goal.progress.interval.start, to: through).day ?? 0
        return Int64(max(0, days) / 7)
    }

    private var countsWeek: Bool {
        guard let weeks = values["weeks"], weeks > 0 else { return false }
        if weeks > previousWeeks { return true }
        return includesWeek ?? (weeklyField?.weekQualified(through: through) == true)
    }

    private var problem: String? {
        if let field = typed.first(where: { values[$0.id] == nil }) {
            if case .money = field.unit { return "请核对「\(field.label)」的金额算式。" }
            return "「\(field.label)」请填非负整数。"
        }
        if let field = typed.first(where: { field in
            field.maximumCount.map { (values[field.id] ?? 0) > $0 } ?? false
        }), let maximum = field.maximumCount {
            return "\(field.label)最多可填 \(field.unit.display(maximum))。"
        }
        if let weeks = values["weeks"], weeklyField != nil, weeks > previousWeeks + 1 {
            return "截至所选日期，本期最多经过 \(previousWeeks + 1) 个活动周。"
        }
        if let purchases = values["purchases"], let bonus = values["bonusDays"], bonus > purchases {
            return "逢 6 或周六的达标日也要计入合格笔数。"
        }
        if let total = values["amount"], typed.contains(where: { field in
            guard field.id != "amount", case .money = field.unit else { return false }
            return (values[field.id] ?? 0) > total
        }) {
            return "指定消费金额应包含在合计金额里。"
        }
        return nil
    }

    private var checkpoint: SpendCheckpoint? {
        guard !values.isEmpty, problem == nil else { return nil }
        return SpendCheckpoint(through: SpendMonth.calendar.startOfDay(for: through), values: values,
                               includesCutoffWeek: weeklyField == nil ? nil : countsWeek)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                BankMark(bank: goal.bank, size: 39)
                VStack(alignment: .leading, spacing: 4) {
                    Text("填写\(goal.progress.inputName)").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(goal.title).font(.subheadline).foregroundStyle(Art.muted)
                }
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Text("统计截至").font(.subheadline.weight(.semibold))
                        Spacer()
                        DatePicker("统计截至", selection: $through, in: goal.progress.dates, displayedComponents: .date)
                            .labelsHidden()
                            .accessibilityLabel("统计截至日期")
                    }
                    Text(explanation).font(.caption).foregroundStyle(Art.muted)
                    ForEach(goal.progress.fields) { field in fieldEditor(field) }
                    if weeklyField != nil, let weeks = values["weeks"] {
                        Toggle("手填周数已包含截止日所在周", isOn: Binding(
                            get: { countsWeek }, set: { includesWeek = $0 }
                        ))
                        .disabled(weeks == 0 || weeks > previousWeeks)
                        .onChange(of: through) { old, new in
                            if !SpendMonth.calendar.isDate(old, equalTo: new, toGranularity: .weekOfYear) { includesWeek = nil }
                        }
                    }
                    if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(Art.warmInk) }
                    if problem == nil {
                        resultSection(checkpoint.map { preview($0) } ?? (goal.progress.checkpoint == nil ? goal : preview(nil)))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 245, maxHeight: 435)
            Divider()
            footer
        }
        .frame(width: 480)
        .background(Art.sidebar)
        .foregroundStyle(Art.ink)
        .environment(\.calendar, SpendMonth.calendar)
        .environment(\.timeZone, SpendMonth.calendar.timeZone)
        .defaultFocus($focusedField, goal.progress.fields.first?.id)
        .task { focusedField = goal.progress.fields.first?.id }
    }

    private var explanation: String {
        if goal.progress.isManualOnly {
            return "按银行显示的实际累计值填写。"
        }
        if goal.progress.fields.contains(where: \.singleCardMaximum) {
            return "填单张指定卡的累计。进度取手填累计与流水单卡最高值。"
        }
        if let field = goal.progress.fields.first, case .weeks = field.unit {
            return "每周至少 3 笔且合计满 ¥200。手填周数若未包含截止日所在周，流水达标时会自动补计该周。"
        }
        return "填截至当天的完整合格累计。该日之后的合格流水会接着累加。留空的项目继续按流水算。"
    }

    private func fieldEditor(_ field: SpendProgressField) -> some View {
        let isAmount: Bool = if case .money = field.unit { true } else { false }
        let text = Binding(get: { input[field.id] ?? "" }, set: { input[field.id] = $0 })
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(field.label).font(.subheadline.weight(.semibold))
                Spacer()
                if !field.isManualOnly {
                    Text("流水 \(field.unit.display(field.value()))")
                        .font(.caption.monospacedDigit()).foregroundStyle(Art.muted)
                }
            }
            TextField(isAmount ? "例如 9998+8899" : "输入\(field.unit.inputName)", text: text)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(field.label)
                .focused($focusedField, equals: field.id)
            if let value = values[field.id] {
                Text("= \(field.unit.display(value))").font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(Art.jade)
            }
        }
    }

    private func resultSection(_ simulated: SpendGoal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("更新后", systemImage: "chart.bar.xaxis").font(.subheadline.weight(.semibold))
            ForEach(simulated.meters) { meter in
                HStack(spacing: 6) {
                    Text(meter.label)
                    Spacer(minLength: 0)
                    Text(meter.text).monospacedDigit()
                }.font(.caption).foregroundStyle(meter.met ? Art.jade : Art.muted)
            }
            if simulated.meters.isEmpty, let amount = simulated.progress.fields.first {
                Text("\(amount.label) \(amount.unit.display(simulated.progress.value(amount.id)))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Art.muted)
            }
            if let estimate = simulated.estimate {
                Text(estimate).font(.subheadline.weight(.semibold).monospacedDigit())
            }
            if let remaining = simulated.remainingAmount { Text(remaining).font(.caption).foregroundStyle(Art.muted) }
            if simulated.progress.fields.count == 1, let field = simulated.progress.fields.first, case .money = field.unit,
               simulated.meters.contains(where: { if case .transactions = $0.unit { return true }; return false }) {
                Text("单笔门槛按已刷流水核对。").font(.caption).foregroundStyle(Art.muted)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 11))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let error { Text(error).foregroundStyle(Art.warmInk).font(.caption) }
            HStack {
                if goal.progress.checkpoint != nil {
                    Button(goal.progress.isManualOnly ? "清除手填" : "恢复按流水") { submit(nil) }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存\(goal.progress.inputName)") {
                    if let checkpoint { submit(checkpoint) }
                }
                .buttonStyle(StudioActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(checkpoint == nil)
            }
        }.padding(14)
    }

    private func submit(_ value: SpendCheckpoint?) {
        do { try save(value); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
