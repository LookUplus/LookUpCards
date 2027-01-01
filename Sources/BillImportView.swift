import AppKit
import SwiftUI

struct BillImportView: View {
    @EnvironmentObject private var library: CardLibrary
    @Environment(\.dismiss) private var dismiss

    @AppStorage("billMailFolderName.v1") private var folderName = "Bank"

    private enum Scope: String, CaseIterable, Identifiable {
        case unimported = "未导入账单"
        case recent = "最近两期"
        case all = "全部账单"
        var id: String { rawValue }
    }

    @State private var scope: Scope = .recent
    @State private var folderDraft = "Bank"
    @State private var scanning = false
    @State private var progressText = ""
    @State private var progressFraction: Double = 0
    @State private var scanTask: Task<Void, Never>?

    @State private var statements: [BillStatement] = []
    @State private var candidates: [BillCandidateRow] = []
    @State private var plan: BillImportPlan?
    @State private var expandedIDs = Set<String>()
    @State private var processedKeys = Set<String>()
    @State private var searchText = ""

    @State private var resetMonthlyManual = true
    @State private var resetCrossPeriodManual = false
    @State private var includeInstallments = false
    @State private var fromMonthID = ""
    @State private var toMonthID = ""

    @State private var errorText: String?
    @State private var needsPermission = false
    @State private var summaryText: String?
    @State private var lastImportMessage: String?
    @State private var lastImportWarning = false
    @State private var undoAvailable = false
    @State private var undoSummary = ""
    @State private var confirmUndo = false

    @State private var goalEditorBenefit: Benefit?
    @State private var showUntrackedHelp = false

    private var creditCards: [Card] {
        library.data.cards.filter { $0.kind == .credit }.sorted {
            ($0.displayBank + $0.name + $0.lastFour).localizedStandardCompare($1.displayBank + $1.name + $1.lastFour) == .orderedAscending
        }
    }

    private var statementsByID: [String: BillStatement] {
        Dictionary(statements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var sortedStatements: [BillStatement] {
        statements.sorted { lhs, rhs in
            let l = lhs.cycleEnd ?? lhs.receivedDate ?? .distantPast
            let r = rhs.cycleEnd ?? rhs.receivedDate ?? .distantPast
            if l != r { return l > r }
            return lhs.bank.rawValue < rhs.bank.rawValue
        }
    }

    private var scopeFilteredStatements: [BillStatement] {
        let sorted = sortedStatements
        switch scope {
        case .unimported:
            return sorted.filter { st in
                if st.bank.summaryOnly { return !processedKeys.contains(st.messageKey) }
                return candidates.contains { $0.statementID == st.id && !$0.alreadyImported && !$0.duplicateInBatch }
            }
        case .recent:
            var days: [String] = []
            for st in sorted {
                let d = dayKey(st.cycleEnd ?? st.receivedDate ?? Date.distantPast)
                if !days.contains(d) { days.append(d) }
                if days.count == 2 { break }
            }
            let allowed = Set(days)
            return sorted.filter { allowed.contains(dayKey($0.cycleEnd ?? $0.receivedDate ?? Date.distantPast)) }
        case .all:
            return sorted
        }
    }

    private var visibleStatements: [BillStatement] {
        let base = scopeFilteredStatements
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { st in
            if st.subject.localizedCaseInsensitiveContains(q) || st.cycleText.localizedCaseInsensitiveContains(q) { return true }
            return candidates.contains { c in
                c.statementID == st.id && (c.row.memo.localizedCaseInsensitiveContains(q) || String(format: "%.2f", Double(c.row.amountCents) / 100).contains(q))
            }
        }
    }

    private var untrackedBenefits: [Benefit] {
        let banks = Set(statements.map(\.bank.brandName))
        guard !banks.isEmpty else { return [] }
        let keywords = ["免年费", "消费满", "月消费", "年度消费", "累计消费", "刷免", "消费金额", "满"]
        var seenTitles = Set<String>()
        var out: [Benefit] = []
        for b in library.data.visibleBenefits where !b.isCompleted && b.spendingRule == nil {
            let bBank = BankBrand.displayName(for: b.bank.isEmpty ? (creditCards.first { $0.id == b.cardID }?.bank ?? "") : b.bank)
            guard banks.contains(bBank) || bBank.isEmpty else { continue }
            guard keywords.contains(where: { b.title.contains($0) }) else { continue }
            guard seenTitles.insert(b.title).inserted else { continue }
            out.append(b)
            if out.count >= 15 { break }
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    sourcePanel
                    if let errorText { errorPanel(errorText) }
                    if let lastImportMessage { resultBanner(lastImportMessage, warning: lastImportWarning) }
                    if undoAvailable { undoPanel }
                    if !statements.isEmpty {
                        strategyPanel
                        if let plan { goalPreviewPanel(plan) }
                        if !visibleStatements.isEmpty {
                            ForEach(visibleStatements) { st in
                                statementCard(st)
                            }
                        } else {
                            emptyFilterPanel
                        }
                        if !untrackedBenefits.isEmpty { untrackedPanel() }
                    } else if !scanning {
                        guidePanel
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
            Divider()
            footerBar
        }
        .frame(minWidth: 960, idealWidth: 1080, minHeight: 660, idealHeight: 780)
        .background(Art.canvas)
        .onAppear {
            folderDraft = folderName
            refreshLocalFlags()
        }
        .onChange(of: folderDraft) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { folderName = trimmed }
        }
        .onChange(of: resetMonthlyManual) { _, _ in recomputePlan() }
        .onChange(of: resetCrossPeriodManual) { _, _ in recomputePlan() }
        .sheet(item: $goalEditorBenefit) { benefit in
            BenefitEditor(benefit: benefit, cards: creditCards, newTemplateCopy: false) { updated, publish in
                try await library.saveBenefit(updated, publish: publish)
                await MainActor.run { recomputePlan() }
            }
        }
        .confirmationDialog("撤销上次账单导入？", isPresented: $confirmUndo, titleVisibility: .visible) {
            Button("撤销并还原手填校准", role: .destructive) { performUndo() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将移除上次导入新增的流水，并把当时清除的手填校准恢复原值（导入后你再次手改过的项目会保留当前值）。")
        }
    }

    private func dayKey(_ date: Date) -> String {
        let c = SpendMonth.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "envelope.badge.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Art.warmInk)
                .frame(width: 43, height: 43)
                .background(Art.wash, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text("从邮件 App 导入账单").font(.system(size: 22, weight: .semibold)).foregroundStyle(Art.ink)
                Text("只读读取邮件文件夹，自动平账核对与归属活动；确认后才写入消费流水，可随时撤销")
                    .font(.caption).foregroundStyle(Art.muted)
            }
            Spacer()
            if undoAvailable {
                Button("撤销上次导入", systemImage: "arrow.uturn.backward.circle") { confirmUndo = true }
                    .buttonStyle(StudioActionButtonStyle())
                    .tint(Art.warmInk)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Art.surface)
    }

    private var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("邮件 App 文件夹").font(.subheadline.weight(.medium))
                TextField("Bank", text: $folderDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
                    .disabled(scanning)
                Button {
                    startScan(forceAll: false)
                } label: {
                    Label("从邮件 App 读取新账单", systemImage: "tray.and.arrow.down.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(StudioActionButtonStyle(prominent: true))
                .tint(Art.coral)
                .disabled(scanning)
                Menu("其他扫描方式") {
                    Button("完整重新读取全部账单（含已处理邮件，靠流水指纹防重）") { startScan(forceAll: true) }
                    Button("只读最近 30 天账单邮件") { startScan(forceAll: false, onlyRecentDays: 30) }
                }
                .disabled(scanning)
                if scanning {
                    ProgressView().controlSize(.small)
                    Text(progressText).font(.caption).foregroundStyle(Art.muted).lineLimit(1)
                    Button("取消") { cancelScan() }.buttonStyle(.link)
                }
                Spacer()
            }
            Text("只读访问，不标已读、不移动或删除邮件。支持兴业、农行、招行、广发、平安、建行、工行的正文逐笔明细（PDF 附件暂跳过）；中信提供按卡毛新增对账；其他银行邮件自动忽略。")
                .font(.caption).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
            if let summaryText {
                Text(summaryText).font(.caption.weight(.medium)).foregroundStyle(Art.jade).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .modifier(Panel())
    }

    private func errorPanel(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Art.warmInk)
                Text(text).font(.subheadline).foregroundStyle(Art.ink).fixedSize(horizontal: false, vertical: true)
            }
            if needsPermission {
                Button("打开「自动化」系统设置", systemImage: "gearshape") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(StudioActionButtonStyle())
            }
        }
        .padding(14)
        .modifier(Panel())
    }

    private func resultBanner(_ text: String, warning: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: warning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(warning ? Art.warmInk : Art.jade)
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Art.ink).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(12)
        .background((warning ? Art.wash : Art.coolWash).opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
    }

    private var undoPanel: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath").font(.title3).foregroundStyle(Art.lavender)
            VStack(alignment: .leading, spacing: 2) {
                Text("上次账单导入可撤销").font(.subheadline.weight(.semibold))
                Text(undoSummary.isEmpty ? "可还原本次导入新增的流水与手填校准" : undoSummary).font(.caption).foregroundStyle(Art.muted)
            }
            Spacer()
            Button("撤销上次导入") { confirmUndo = true }.buttonStyle(StudioActionButtonStyle())
        }
        .padding(14)
        .modifier(Panel())
    }

    private var strategyPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("导入范围（只导入范围内已勾选的行）").font(.headline)
                Spacer()
                GlassSegments("导入范围", selection: $scope,
                              options: Scope.allCases.map { ($0, $0.rawValue) }, width: nil)
            }
            .onChange(of: scope) { _, _ in recomputePlan() }
            HStack(spacing: 8) {
                Text("交易月份区间").font(.subheadline.weight(.medium))
                Picker("", selection: $fromMonthID) {
                    Text("起始不限").tag("")
                    ForEach(transactionMonthOptions) { Text($0.label).tag($0.id) }
                }.labelsHidden().frame(width: 124).onChange(of: fromMonthID) { _, _ in recomputePlan() }
                Text("至").font(.caption).foregroundStyle(Art.muted)
                Picker("", selection: $toMonthID) {
                    Text("截止不限").tag("")
                    ForEach(transactionMonthOptions) { Text($0.label).tag($0.id) }
                }.labelsHidden().frame(width: 124).onChange(of: toMonthID) { _, _ in recomputePlan() }
                Button("今年下半年（7–12 月）") { setSecondHalfRange() }
                    .buttonStyle(StudioActionButtonStyle()).controlSize(.small)
                if !fromMonthID.isEmpty || !toMonthID.isEmpty {
                    Button("不限月份") {
                        fromMonthID = ""
                        toMonthID = ""
                        recomputePlan()
                    }.buttonStyle(.link).font(.caption)
                }
                Spacer()
            }
            Toggle("月度目标以账单流水为准：清除相关目标当月的手填估算，改由导入流水累计（保留手填积分/已兑里程字段）", isOn: $resetMonthlyManual)
                .font(.subheadline)
            Toggle("跨月/年度目标也清除手填估算（只有确认本年历史账单都已导入时才建议开启，否则保留基数防进度回落）", isOn: $resetCrossPeriodManual)
                .font(.caption).foregroundStyle(Art.muted)
            HStack(spacing: 10) {
                Button("按推荐重勾") { applyRecommendedSelection() }
                Button("勾选分期扣款") { setInstallmentSelection(true) }
                Button("取消分期勾选") { setInstallmentSelection(false) }
                Button("清空全部勾选") {
                    for i in candidates.indices { candidates[i].selected = false }
                    recomputePlan()
                }
                Spacer()
                TextField("搜索商户、金额、活动", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                    .help("仅筛选显示，不改变导入范围")
            }
            .buttonStyle(StudioActionButtonStyle())
            .controlSize(.small)
            Text("默认不勾选：同批已退款对冲、与 App 已有同日同额流水相似、未通过平账核对的账单、分期扣款、外币美元结算及已导入过的行。渠道认不准的标「渠道待核对」仍会按普通流水入账（计入不限渠道目标，不计入微信/支付宝专属目标）。")
                .font(.caption2).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .modifier(Panel())
    }

    private func goalPreviewPanel(_ plan: BillImportPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("导入后进度试算").font(.headline)
                Text("由现有达标规则实时计算").font(.caption).foregroundStyle(Art.muted)
                Spacer()
                Text("\(plan.goalDeltas.count) 个目标有变化").font(.caption).foregroundStyle(Art.muted)
            }
            if plan.goalDeltas.isEmpty {
                Text(plan.selectedCount == 0 ? "尚未勾选要导入的流水。" : "按当前勾选，各达标卡进度数值不变（可能只补充未匹配活动的基础流水）。")
                    .font(.caption).foregroundStyle(Art.muted)
            } else {
                ForEach(plan.goalDeltas.prefix(12)) { delta in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("\(delta.bank) · \(delta.title)").font(.subheadline.weight(.medium)).lineLimit(1)
                            if delta.clearedManual {
                                Text("改按流水").font(.caption2).foregroundStyle(Art.warmInk)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Art.wash, in: Capsule())
                            }
                            Spacer()
                            if delta.readyAfter && !delta.readyBefore {
                                Text("预计达标").font(.caption2.weight(.semibold)).foregroundStyle(Art.jade)
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(Art.coolWash, in: Capsule())
                            }
                            Text(delta.monthLabel).font(.caption2).foregroundStyle(Art.muted)
                        }
                        ForEach(delta.lines, id: \.self) { line in
                            Text(line).font(.caption).foregroundStyle(Art.muted)
                        }
                    }
                    .padding(.vertical, 3)
                    Divider().opacity(0.5)
                }
                if plan.goalDeltas.count > 12 {
                    Text("另有 \(plan.goalDeltas.count - 12) 项目标也有变化，导入后可在「月度消费」查看完整进度。")
                        .font(.caption2).foregroundStyle(Art.muted)
                }
            }
        }
        .padding(16)
        .modifier(Panel())
    }

    private func statementCard(_ st: BillStatement) -> some View {
        let expanded = expandedIDs.contains(st.id)
        let stCandidates = candidates.indices.filter { candidates[$0].statementID == st.id }
        let selectedCount = stCandidates.reduce(0) { $0 + (candidates[$1].selected && candidates[$1].canSelect ? 1 : 0) }
        let mainTotal = stCandidates.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BankMark(bank: st.bank.brandName, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("\(st.bank.shortName) · \(st.cycleText)").font(.subheadline.weight(.semibold))
                        if st.bank.summaryOnly {
                            Text("按卡对账").font(.caption2).foregroundStyle(Art.lavender)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(Art.coolWash, in: Capsule())
                        }
                    }
                    HStack(spacing: 8) {
                        if let due = st.dueText { Text("到期还款 \(due)").font(.caption).foregroundStyle(Art.muted) }
                        Text("\(st.subject)").font(.caption2).foregroundStyle(Art.muted).lineLimit(1)
                    }
                }
                Spacer()
                reconBadge(st.reconciliation)
                if !st.bank.summaryOnly && mainTotal > 0 {
                    Text("已勾 \(selectedCount)/\(mainTotal)").font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Art.ink)
                }
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(Art.muted)
                    .frame(width: 24, height: 24)
            }
            .padding(14)
            .contentShape(Rectangle())
            .onTapGesture {
                if expanded { expandedIDs.remove(st.id) } else { expandedIDs.insert(st.id) }
            }

            if expanded {
                Divider().padding(.horizontal, 14)
                if let notice = st.notice {
                    Text(notice).font(.caption).foregroundStyle(st.bank.summaryOnly ? Art.muted : Art.warmInk)
                        .padding(.horizontal, 14).padding(.top, 10).fixedSize(horizontal: false, vertical: true)
                }
                if st.reconciliation.state == .mismatch || st.reconciliation.state == .unverified {
                    Text(st.reconciliation.detail + "（该份账单默认未勾选，核对无误后可手动勾选）")
                        .font(.caption).foregroundStyle(Art.warmInk)
                        .padding(.horizontal, 14).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
                }
                if st.bank.summaryOnly {
                    citicSummaryContent(st)
                } else {
                    HStack(spacing: 8) {
                        Button("本组按推荐勾选") {
                            for i in candidates.indices where candidates[i].statementID == st.id && !st.bank.summaryOnly {
                                candidates[i].selected = candidates[i].recommendedSelected(includeInstallments: includeInstallments)
                            }
                            recomputePlan()
                        }
                        Button("清空本组勾选") {
                            for i in candidates.indices where candidates[i].statementID == st.id { candidates[i].selected = false }
                            recomputePlan()
                        }
                        Spacer()
                    }
                    .buttonStyle(.link).font(.caption)
                    .padding(.horizontal, 14).padding(.top, 6)

                    let indices = filteredCandidateIndices(for: st.id)
                    if indices.isEmpty {
                        Text("本组在当前搜索条件下没有匹配的消费候选行。").font(.caption).foregroundStyle(Art.muted).padding(14)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(indices, id: \.self) { idx in
                                candidateRow(idx: idx)
                                if idx != indices.last { Divider().padding(.leading, 38).opacity(0.5) }
                            }
                        }
                    }
                    excludedSummaryText(st)
                }
            }
        }
        .modifier(Panel())
    }

    private func filteredCandidateIndices(for statementID: String) -> [Int] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return candidates.indices.filter { i in
            let c = candidates[i]
            guard c.statementID == statementID else { return false }
            if q.isEmpty { return true }
            return c.row.memo.localizedCaseInsensitiveContains(q) || c.row.rawDescription.localizedCaseInsensitiveContains(q)
                || String(format: "%.2f", Double(c.row.amountCents) / 100).contains(q)
                || (plan?.rowGoalTags[c.uid] ?? []).joined(separator: " ").localizedCaseInsensitiveContains(q)
        }
    }

    private func candidateRow(idx: Int) -> some View {
        let c = candidates[idx]
        let cards = BillImportPlanner.creditCards(for: c.bank, in: library.data)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { candidates.indices.contains(idx) ? candidates[idx].selected : false },
                    set: { newVal in
                        guard candidates.indices.contains(idx) else { return }
                        candidates[idx].selected = newVal
                        recomputePlan()
                    }))
                .labelsHidden()
                .disabled(!c.canSelect)
                .help(c.hardBlockReason ?? "勾选后计入导入")

                Text(SpendMonth.shortDay(c.row.transDate)).font(.subheadline.monospacedDigit()).foregroundStyle(Art.ink).frame(width: 42, alignment: .leading)
                    .help("交易日 \(SpendMonth.shortDay(c.row.transDate))" + (c.row.postDate.map { " · 入账日 " + SpendMonth.shortDay($0) } ?? ""))

                Picker("", selection: Binding<UUID?>(
                    get: { candidates[idx].cardID },
                    set: { newVal in
                        guard candidates.indices.contains(idx) else { return }
                        candidates[idx].cardID = newVal
                        recomputePlan()
                    })) {
                    Text("未关联卡").tag(Optional<UUID>.none)
                    ForEach(cards) { card in
                        Text("\(String(card.name.prefix(10))) \(card.lastFour)").tag(Optional(card.id))
                    }
                }
                .labelsHidden().frame(width: 175)

                Text(SpendMoney.label(c.row.amountCents, c.row.currency))
                    .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Art.ink)

                Spacer(minLength: 8)

                Picker("", selection: Binding<SpendChannel>(
                    get: { candidates[idx].channel },
                    set: { newVal in
                        guard candidates.indices.contains(idx) else { return }
                        candidates[idx].channel = newVal
                        candidates[idx].userEditedChannel = true
                        recomputePlan()
                    })) {
                    ForEach(SpendChannel.allCases) { ch in Text(ch.rawValue).tag(ch) }
                }
                .labelsHidden().frame(width: 136)
                .disabled(!c.canSelect)

                Picker("", selection: Binding<SpendScene>(
                    get: { candidates[idx].scene },
                    set: { newVal in
                        guard candidates.indices.contains(idx) else { return }
                        candidates[idx].scene = newVal
                        recomputePlan()
                    })) {
                    ForEach(SpendScene.allCases) { sc in Text(sc.rawValue).tag(sc) }
                }
                .labelsHidden().frame(width: 118)
                .disabled(!c.canSelect)
            }

            HStack(spacing: 8) {
                Text(c.row.memo.isEmpty ? c.row.rawDescription : c.row.memo)
                    .font(.caption).foregroundStyle(c.canSelect ? Art.ink : Art.muted).lineLimit(1)
                if !c.row.origAmountText.isEmpty && c.row.origAmountText != String(format: "%.2f", Double(c.row.amountCents) / 100) && !c.row.supportedCurrency {
                    Text("原/交易金额：\(c.row.origAmountText)").font(.caption2).foregroundStyle(Art.warmInk).lineLimit(1)
                }
                Spacer(minLength: 6)
                if c.row.kind == .installment { badge("分期扣款", color: Art.lavender, bg: Art.coolWash) }
                if c.bankAppHint { badge("银行 App 内支付", color: Art.lavender, bg: Art.coolWash) }
                if c.row.personalPayeeHint { badge("疑似个人收款，请核对", color: Art.warmInk, bg: Art.wash) }
                if c.channel == .unknown && c.isMainListItem { badge("渠道待核对", color: Art.warmInk, bg: Art.wash) }
            }
            .padding(.leading, 28)

            let tags = plan?.rowGoalTags[c.uid] ?? []
            let note = c.hardBlockReason ?? c.pairedRefundText ?? c.similarExistingText
            if let note {
                Text(note).font(.caption2).foregroundStyle(c.hardBlockReason != nil ? Art.muted : Art.warmInk)
                    .padding(.leading, 28).lineLimit(1)
            } else if c.selected && !tags.isEmpty {
                Text("计入/关联活动参考：" + tags.prefix(3).joined(separator: "；") + (tags.count > 3 ? " 等" : ""))
                    .font(.caption2).foregroundStyle(Art.jade).padding(.leading, 28).lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .opacity(c.canSelect ? 1 : 0.72)
    }

    private func badge(_ text: String, color: Color, bg: Color) -> some View {
        Text(text).font(.caption2).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(bg.opacity(0.7), in: Capsule())
    }

    private func reconBadge(_ recon: BillReconciliation) -> some View {
        switch recon.state {
        case .balanced:
            return badge("平账一致 ✓", color: Art.jade, bg: Art.coolWash)
        case .mismatch:
            return badge("对账差额", color: Art.warmInk, bg: Art.wash)
        case .unverified:
            return badge("未核对汇总", color: Art.muted, bg: Art.coolWash)
        case .noDetail:
            return badge("无内嵌明细", color: Art.muted, bg: Art.coolWash)
        }
    }

    private func excludedSummaryText(_ st: BillStatement) -> some View {
        let rows = st.rows.filter { $0.kind != .purchase && $0.kind != .installment }
        guard !rows.isEmpty else { return AnyView(EmptyView()) }
        var counts: [BillTxnKind: (Int, Int64)] = [:]
        for r in rows {
            let prev = counts[r.kind] ?? (0, 0)
            counts[r.kind] = (prev.0 + 1, prev.1 + r.amountCents)
        }
        let order: [BillTxnKind] = [.refund, .repayment, .cashback, .fee, .transfer, .other]
        let text = order.compactMap { k -> String? in
            guard let v = counts[k] else { return nil }
            return "\(k.label) \(v.0) 笔（¥\(NSDecimalNumber(decimal: Decimal(v.1) / 100).stringValue)）"
        }.joined(separator: " · ")
        return AnyView(
            Text("已自动排除非消费项：" + text + "（不生成正消费流水）")
                .font(.caption2).foregroundStyle(Art.muted)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .fixedSize(horizontal: false, vertical: true)
        )
    }

    private func citicSummaryContent(_ st: BillStatement) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let checked = processedKeys.contains(st.messageKey)
            HStack {
                Text(st.reconciliation.detail).font(.caption).foregroundStyle(Art.jade)
                Spacer()
                if let total = st.citicTotalDueCents { Text("本期应还合计 \(SpendMoney.label(total))").font(.caption.weight(.medium)) }
                Button(checked ? "已核对（点此取消标记）" : "标记已核对（不再提示）") {
                    toggleCiticChecked(st)
                }
                .buttonStyle(StudioActionButtonStyle()).controlSize(.small)
            }
            ForEach(st.citicRows.indices, id: \.self) { i in
                let r = st.citicRows[i]
                let card = citicMatch(masked: r.maskedCard, code: r.currencyCode)
                HStack(spacing: 10) {
                    Text(card.map { "\(String($0.name.prefix(10))) \($0.lastFour)" } ?? "卡掩码 \(maskedTailLabel(r.maskedCard))")
                        .font(.subheadline.weight(.medium)).frame(width: 190, alignment: .leading).lineLimit(1)
                    Text("毛新增 \(SpendMoney.label(r.newChargeCents))").font(.caption).monospacedDigit()
                    Text("账单金额 \(SpendMoney.label(r.balanceCents))").font(.caption).monospacedDigit().foregroundStyle(Art.muted)
                    Text("最低 \(SpendMoney.label(r.minPaymentCents))").font(.caption).monospacedDigit().foregroundStyle(Art.muted)
                    Spacer()
                    if r.formulaValid {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Art.jade).font(.caption)
                    } else {
                        Text("公式不符").font(.caption2).foregroundStyle(Art.warmInk)
                    }
                }
            }
            if let total = st.citicTotalDueCents, let minD = st.citicMinDueCents {
                Text("总账：本期应还 \(SpendMoney.label(total))，最低还款 \(SpendMoney.label(minD))。毛新增含分期与费用、未扣退货调整，不等同于活动合格消费。")
                    .font(.caption2).foregroundStyle(Art.muted)
            }
        }
        .padding(14)
    }

    private func maskedTailLabel(_ masked: String) -> String {
        let clean = masked.filter { $0.isNumber || $0 == "*" }
        return String(clean.suffix(4))
    }

    private func citicMatch(masked: String, code: String) -> Card? {
        BillImportPlanner.citicSummaryCard(masked: masked, code: code, library: library.data)
    }

    private func untrackedPanel() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation { showUntrackedHelp.toggle() }
            } label: {
                HStack {
                    Text("这些消费类提醒还没有自动进度（点开展开配置）").font(.subheadline.weight(.medium)).foregroundStyle(Art.ink)
                    Spacer()
                    Text("\(untrackedBenefits.count) 项").font(.caption).foregroundStyle(Art.muted)
                    Image(systemName: showUntrackedHelp ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(Art.muted)
                }
            }
            .buttonStyle(.plain)
            if showUntrackedHelp {
                Text("下面是没有挂「月度消费达标规则」的提醒。点「配置自动进度」可在熟悉的编辑器里设好金额/笔数门槛与渠道，保存为月度目标后，账单导入就能自动算进它们（默认只存本机，不改提醒）。")
                    .font(.caption).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(untrackedBenefits) { b in
                    HStack {
                        Text(b.title).font(.caption).lineLimit(2)
                        Spacer()
                        Button("配置自动进度") { openGoalEditor(for: b) }.buttonStyle(StudioActionButtonStyle()).controlSize(.small)
                    }
                }
            }
        }
        .padding(14)
        .modifier(Panel())
    }

    private func openGoalEditor(for benefit: Benefit) {
        var draft = benefit
        if let cid = benefit.cardID, let card = library.data.cards.first(where: { $0.id == cid }), card.kind != .credit {
            draft.cardID = nil
        }
        var rule = BenefitSpendingRule()
        rule.period = benefit.title.contains("年") ? .yearly : .monthly
        rule.currency = .cny
        draft.spendingRule = rule
        goalEditorBenefit = draft
    }

    private var emptyFilterPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(scope == .unimported ? "当前范围内没有待导入的新账单。" : "当前筛选条件下没有账单。").font(.subheadline.weight(.medium))
            Text("可以切换右上角范围为「最近两期」或「全部账单」，或用「完整重新读取全部账单」重新载入邮件。")
                .font(.caption).foregroundStyle(Art.muted)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private var guidePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("怎么用").font(.headline)
            Text("1. 点上方「从邮件 App 读取新账单」。首次读取 macOS 会弹「LookUp Cards 想控制邮件 App」，请点「允许」。\n2. 已放入邮件 App「Bank」文件夹的账单会自动识别归属卡和支付渠道，并与账单自身的加减公式做对账（平账亮绿灯）。\n3. 默认只勾推荐项：同批退款对冲、与 App 已有流水疑似重复、分期扣款和未平账账单都先不勾，你可以逐行改卡、改渠道或改场景。下方会实时试算每个活动进度会变成多少。\n4. 点「确认导入」后写入本机消费流水并正常走 NAS 同步；手填估算的清除也支持一键「撤销上次导入」完整还原。")
                .font(.subheadline).foregroundStyle(Art.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .modifier(Panel())
    }

    private var footerBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                if let plan {
                    let hkText = plan.hkdCents > 0 ? " ＋ \(SpendMoney.label(plan.hkdCents, .hkd))" : ""
                    Text("已勾选 \(plan.selectedCount) 笔 · 合计 \(SpendMoney.label(plan.cnyCents))\(hkText)")
                        .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Art.ink)
                    Text(monthRangeFooterNote)
                        .font(.caption2).foregroundStyle(Art.muted)
                } else {
                    Text("尚未读取账单").font(.subheadline).foregroundStyle(Art.muted)
                }
            }
            Spacer(minLength: 12)
            Button("关闭") { cancelScan(); dismiss() }.keyboardShortcut(.cancelAction)
            Button {
                performImport()
            } label: {
                Label(plan?.selectedCount ?? 0 > 0 ? "确认导入 \(plan?.selectedCount ?? 0) 笔" : "确认导入",
                      systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(StudioActionButtonStyle(prominent: true))
            .tint(Art.coral)
            .keyboardShortcut(.defaultAction)
            .disabled((plan?.selectedCount ?? 0) == 0 || scanning)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 13)
        .background(Art.surface)
    }

    // MARK: - Actions

    private func refreshLocalFlags() {
        processedKeys = BillImportPlanner.loadProcessedMessageKeys()
        let undo = BillImportPlanner.loadUndo()
        undoAvailable = undo != nil
        undoSummary = undo.map { "\($0.summary)" } ?? ""
    }

    private func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        scanning = false
    }

    private func startScan(forceAll: Bool, onlyRecentDays: Int? = nil) {
        cancelScan()
        let folder = folderDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Bank" : folderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        folderName = folder
        scanning = true
        errorText = nil
        needsPermission = false
        lastImportMessage = nil
        progressFraction = 0
        progressText = "正在列出邮件 App「\(folder)」邮件…"

        scanTask = Task { @MainActor in
            defer {
                scanning = false
                scanTask = nil
            }
            do {
                let list = try BillMailReader.list(folderName: folder)
                let knownProcessed = forceAll ? Set<String>() : processedKeys
                var targets = list.items.filter { BillBank.detect(sender: $0.sender, subject: $0.subject) != nil }
                if let days = onlyRecentDays {
                    let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
                    targets = targets.filter { parseListDate($0.dateText) >= cutoff }
                }
                targets.sort { parseListDate($0.dateText) > parseListDate($1.dateText) }
                let toFetch = forceAll ? targets : targets.filter { !knownProcessed.contains($0.messageKey) }

                let ignoredCount = max(0, list.totalInFolder - targets.count)
                if toFetch.isEmpty {
                    summaryText = "邮件「\(folder)」共 \(list.totalInFolder) 封：目标银行账单均已处理过，没有新账单（可点「其他扫描方式 → 完整重新读取」重读旧账单）。"
                    return
                }

                var fetched: [BillStatement] = []
                var skippedCount = 0
                var index = 0
                let total = toFetch.count
                while index < total {
                    if Task.isCancelled {
                        summaryText = "已取消本次读取（已解析 \(fetched.count) 份账单保留在下方，可正常勾选导入）。"
                        break
                    }
                    let batch = Array(toFetch[index..<min(total, index + 12)])
                    let bodies = try BillMailReader.read(ids: batch.map(\.id), folderName: folder)
                    let parsed: [BillStatement?] = await Task.detached(priority: .userInitiated) {
                        batch.map { item -> BillStatement? in
                            guard let raw = bodies[item.id], !raw.isEmpty else { return nil }
                            return BillStatementParser.parse(raw: raw, mailID: item.id, senderHint: item.sender, subjectHint: item.subject)
                        }
                    }.value
                    for s in parsed {
                        if let s { fetched.append(s) } else { skippedCount += 1 }
                    }
                    index += batch.count
                    progressFraction = Double(index) / Double(max(1, total))
                    progressText = "已读取 \(index) / \(total) 封账单邮件…"
                    try? await Task.sleep(for: .milliseconds(12))
                }

                statements = fetched.sorted { ($0.cycleEnd ?? $0.receivedDate ?? .distantPast) > ($1.cycleEnd ?? $1.receivedDate ?? .distantPast) }
                candidates = BillImportPlanner.buildCandidates(statements: statements, library: library.data, defaults: .standard, includeInstallments: includeInstallments)
                recomputePlan()
                scope = .recent
                // Expand first few statement groups that have default-selected rows
                var expand = Set<String>()
                for st in visibleStatements {
                    let hasNew = candidates.contains { $0.statementID == st.id && $0.selected }
                    if hasNew { expand.insert(st.id) }
                    if expand.count >= 4 { break }
                }
                if expand.isEmpty, let first = visibleStatements.first { expand.insert(first.id) }
                expandedIDs = expand

                summaryText = "邮件「\(folder)」共 \(list.totalInFolder) 封；本次读取目标账单 \(fetched.count) 份（其中 \(skippedCount) 份无可解析逐笔明细或为附件已跳过），自动忽略非目标银行邮件约 \(ignoredCount) 封。可导流水请核对下方分组预览。"
                _ = ignoredCount
            } catch let e as BillMailError {
                errorText = e.localizedDescription
                if case .permissionDenied = e { needsPermission = true }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func parseListDate(_ s: String) -> Date {
        // Format from script: yyyy-MM-dd HH:mm
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s) ?? .distantPast
    }

    private var scopeStatementIDs: Set<String> { Set(scopeFilteredStatements.map(\.id)) }

    private var transactionMonthOptions: [SpendMonth] {
        let months = statements.flatMap { $0.rows.map { SpendMonth($0.transDate) } }
        guard let lo = months.min(), let hi = months.max() else { return [] }
        var out: [SpendMonth] = []
        var cursor = lo
        while cursor <= hi && out.count < 60 {
            out.append(cursor)
            cursor = cursor.nextMonth
        }
        return out
    }

    private var monthRangeFooterNote: String {
        if fromMonthID.isEmpty && toMonthID.isEmpty {
            return "导入范围：\(scope.rawValue) · 搜索不影响范围 · 不改提醒完成状态"
        }
        return "交易月 \(fromMonthID.isEmpty ? "最早" : fromMonthID) 至 \(toMonthID.isEmpty ? "最新" : toMonthID) · 已自动跳过此前已导入流水"
    }

    private func passesMonthRange(_ date: Date) -> Bool {
        let m = SpendMonth(date)
        if let from = SpendMonth.fromID(fromMonthID), m < from { return false }
        if let to = SpendMonth.fromID(toMonthID), m > to { return false }
        return true
    }

    private func scopedCandidates() -> [BillCandidateRow] {
        let ids = scopeStatementIDs
        return candidates.filter { ids.contains($0.statementID) && passesMonthRange($0.row.transDate) }
    }

    private func scopedStatements() -> [BillStatement] {
        let ids = scopeStatementIDs
        return statements.filter { ids.contains($0.id) }.map { st in st.filteringRows { passesMonthRange($0.transDate) } }
    }

    private func setSecondHalfRange() {
        let year = SpendMonth.current.year
        fromMonthID = String(format: "%04d.07", year)
        toMonthID = String(format: "%04d.12", year)
        scope = .all
        for i in candidates.indices where !candidates[i].selected {
            if candidates[i].canSelect, passesMonthRange(candidates[i].row.transDate), candidates[i].recommendedSelected(includeInstallments: includeInstallments) {
                candidates[i].selected = true
            }
        }
        recomputePlan()
        var expand = Set<String>()
        for st in visibleStatements {
            if candidates.contains(where: { $0.statementID == st.id && $0.selected && $0.canSelect }) { expand.insert(st.id) }
            if expand.count >= 5 { break }
        }
        expandedIDs = expand
    }

    private func recomputePlan() {
        guard !statements.isEmpty else { plan = nil; return }
        plan = BillImportPlanner.makePlan(library: library.data, candidates: scopedCandidates(), statements: scopedStatements(),
                                          resetMonthlyManual: resetMonthlyManual, resetCrossPeriodManual: resetCrossPeriodManual)
    }

    private func applyRecommendedSelection() {
        for i in candidates.indices {
            candidates[i].selected = candidates[i].recommendedSelected(includeInstallments: includeInstallments)
        }
        recomputePlan()
    }

    private func setInstallmentSelection(_ on: Bool) {
        includeInstallments = on
        for i in candidates.indices where candidates[i].row.kind == .installment {
            candidates[i].selected = on && candidates[i].canSelect && candidates[i].statementBalanced
        }
        recomputePlan()
    }

    private func toggleCiticChecked(_ st: BillStatement) {
        var keys = BillImportPlanner.loadProcessedMessageKeys()
        if keys.contains(st.messageKey) { keys.remove(st.messageKey) } else { keys.insert(st.messageKey) }
        if let data = try? JSONEncoder().encode(keys.sorted()) {
            UserDefaults.standard.set(data, forKey: BillStoreKeys.importedMessages)
        }
        processedKeys = keys
    }

    private func performImport() {
        do {
            let result = try BillImportPlanner.commit(library: library, candidates: scopedCandidates(), statements: scopedStatements(),
                                                      resetMonthlyManual: resetMonthlyManual, resetCrossPeriodManual: resetCrossPeriodManual)
            lastImportWarning = result.skippedCheckpoints > 0
            lastImportMessage = result.message
            processedKeys = BillImportPlanner.loadProcessedMessageKeys()
            refreshLocalFlags()
            // Rebuild candidates against updated library so just-imported rows become "已导入" and unchecked
            candidates = BillImportPlanner.buildCandidates(statements: statements, library: library.data, defaults: .standard,
                                                           includeInstallments: includeInstallments)
            scope = .recent
            recomputePlan()
        } catch {
            lastImportWarning = true
            lastImportMessage = "导入未完成：\(error.localizedDescription)"
        }
    }

    private func performUndo() {
        do {
            let r = try BillImportPlanner.undo(library: library)
            lastImportWarning = r.skippedCheckpoints > 0
            lastImportMessage = r.message
            refreshLocalFlags()
            candidates = BillImportPlanner.buildCandidates(statements: statements, library: library.data, defaults: .standard,
                                                           includeInstallments: includeInstallments)
            recomputePlan()
        } catch {
            lastImportWarning = true
            lastImportMessage = "撤销失败：\(error.localizedDescription)"
        }
    }
}
