import AppKit
import SwiftUI

struct CreditReportView: View {
    @StateObject private var store: CreditReportStore

    @State private var section: Int
    @State private var hideAmounts = false
    private static let sectionKey = "creditReport.lastSection"
    @State private var accountFilter = 0
    @State private var bankFilter: String?
    @State private var accountSearch = ""
    @State private var queryBasis = 0
    @State private var queryFilter = 0
    @State private var querySearch = ""
    @State private var showAllQueries = false

    @State private var accountDraft: CreditAccount?
    @State private var queryDraft: CreditQuery?
    @State private var metaDraft: MetaEditorPayload?
    @State private var batchQueryOpen = false
    @State private var accountToDelete: CreditAccount?
    @State private var queryToDelete: CreditQuery?
    @State private var confirmClearAll = false
    @State private var confirmDeletePeriod = false
    @State private var feedback: String?

    private struct MetaEditorPayload: Identifiable {
        let id = UUID()
        let report: CreditReport
    }

    init(directory: URL, previewMode: Bool = false) {
        _store = StateObject(wrappedValue: CreditReportStore(directory: directory, previewMode: previewMode))
        let savedSection = UserDefaults.standard.integer(forKey: Self.sectionKey)
        _section = State(initialValue: (0...3).contains(savedSection) ? savedSection : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            headerBar

            if let error = store.errorMessage {
                noticeBanner(error, warning: true) { store.errorMessage = nil }
            }
            if let feedback {
                noticeBanner(feedback, warning: false) { self.feedback = nil }
            }

            if store.archive.reports.isEmpty {
                emptyState
            } else {
                periodSwitcherBar
                heroCard
                complianceStrip
            }

            HStack(spacing: 10) {
                GlassSegments("征信视图", selection: $section,
                              options: [(0, "银行占用"), (1, "账户明细"), (2, "查询记录"), (3, "报告概况")])
                    .accessibilityLabel("征信视图")
                Spacer(minLength: 8)
                sectionPrimaryAction
            }

            switch section {
            case 0: bankSummarySection
            case 1: accountsSection
            case 2: queriesSection
            default: reportInfoSection
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onChange(of: section) { _, newValue in
            UserDefaults.standard.set(newValue, forKey: Self.sectionKey)
        }
        .sheet(item: $accountDraft) { draft in
            CreditAccountEditor(account: draft) { updated in
                saveAccount(updated)
            }
        }
        .sheet(item: $queryDraft) { draft in
            CreditQueryEditor(query: draft) { updated in
                saveQuery(updated)
            }
        }
        .sheet(item: $metaDraft) { payload in
            CreditMetaEditor(report: payload.report) { updated in
                do { try store.save(updated) } catch { showError(error) }
            }
        }
        .sheet(isPresented: $batchQueryOpen) {
            BatchQueryPasteSheet { incoming in
                var current = store.report
                let result = CreditReportStats.deduplicatedAppend(current.queries, incoming: incoming)
                current.queries = result.merged.sorted { $0.date > $1.date }
                do {
                    try store.save(current)
                    feedback = "已新增 \(result.added) 条查询记录，自动跳过重复 \(result.skipped) 条。"
                } catch { showError(error) }
            }
        }
        .alert("删除这条账户记录？", isPresented: Binding(
            get: { accountToDelete != nil },
            set: { if !$0 { accountToDelete = nil } }
        ), presenting: accountToDelete) { account in
            Button("取消", role: .cancel) { accountToDelete = nil }
            Button("删除", role: .destructive) {
                var next = store.report
                next.accounts.removeAll { $0.id == account.id }
                persist(next)
                accountToDelete = nil
            }
        } message: { account in
            Text("\(account.bank) · \(account.accountType)（原文件会先自动备份到本地 Credit Backups）")
        }
        .alert("删除这条查询记录？", isPresented: Binding(
            get: { queryToDelete != nil },
            set: { if !$0 { queryToDelete = nil } }
        ), presenting: queryToDelete) { query in
            Button("取消", role: .cancel) { queryToDelete = nil }
            Button("删除", role: .destructive) {
                var next = store.report
                next.queries.removeAll { $0.id == query.id }
                persist(next)
                queryToDelete = nil
            }
        } message: { query in
            Text("\(query.date) · \(query.institution) · \(query.reason)")
        }
        .confirmationDialog("清空全部征信记录？", isPresented: $confirmClearAll, titleVisibility: .visible) {
            Button("清空（保留一份自动备份）", role: .destructive) {
                do { try store.saveArchive(CreditReportArchive()) } catch { showError(error) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空前会自动把全部期数的完整内容备份到本地 Credit Backups 文件夹（权限 0600），不会动你的卡片档案。")
        }
        .confirmationDialog("删除当前这一期报告？", isPresented: $confirmDeletePeriod, titleVisibility: .visible) {
            Button("删除 \(store.report.reportDate) 这一期", role: .destructive) {
                do { try store.deleteReport(id: store.report.id) } catch { showError(error) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除当前查看的这一期（共 \(store.archive.reports.count) 期），其余历史期保留；操作前会自动完整备份。")
        }
    }

    private var headerBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top) { headerTitle; Spacer(minLength: 16); headerActions }
            VStack(alignment: .leading, spacing: 12) { headerTitle; headerActions }
        }
    }

    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("个人征信").font(.system(size: 31, weight: .bold)).tracking(-0.6)
                .foregroundStyle(Art.ink)
                .accessibilityAddTraits(.isHeader)
            Text("简版个人信用报告本地档案 · 仅存本机 · 不同步 NAS")
                .font(.subheadline).foregroundStyle(Art.muted)
        }
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            Button { hideAmounts.toggle() } label: {
                Label(hideAmounts ? "已隐藏金额" : "隐藏金额",
                      systemImage: hideAmounts ? "eye.slash" : "eye")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(hideAmounts ? Art.wash : Art.coolWash, in: Capsule())
                    .foregroundStyle(hideAmounts ? Art.warmInk : Art.lavender)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(hideAmounts ? "显示征信金额" : "隐藏征信金额")

            Menu {
                Button("编辑报告概况…", systemImage: "pencil") { metaDraft = MetaEditorPayload(report: store.report) }
                Button("批量粘贴查询记录…", systemImage: "doc.on.clipboard") { batchQueryOpen = true }
                Divider()
                Button("导入 JSON 备份…", systemImage: "square.and.arrow.down") { importBackup() }
                Button("导出 JSON 备份…", systemImage: "square.and.arrow.up") { exportBackup() }
                if FileManager.default.fileExists(atPath: store.fileURL.path) {
                    Button("在 Finder 中显示本地文件", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                    }
                }
                Divider()
                Button("清空全部数据…", systemImage: "trash", role: .destructive) { confirmClearAll = true }
            } label: {
                Label("备份与管理", systemImage: "externaldrive")
            }
            .fixedSize()
        }
    }

    @ViewBuilder private var sectionPrimaryAction: some View {
        switch section {
        case 0, 1:
            Button { accountDraft = CreditAccount(bank: "", institution: "") } label: {
                Label("添加账户", systemImage: "plus")
            }
            .controlSize(.small).fixedSize()
        case 2:
            HStack(spacing: 6) {
                Button("批量粘贴") { batchQueryOpen = true }.controlSize(.small).fixedSize()
                Button { queryDraft = CreditQuery(date: CreditReportStats.isoDayString(Date.now), institution: "", reason: "信用卡审批", isSelf: false) } label: {
                    Label("添加查询", systemImage: "plus")
                }
                .controlSize(.small).fixedSize()
            }
        default:
            Button { metaDraft = MetaEditorPayload(report: store.report) } label: {
                Label("编辑概况", systemImage: "pencil")
            }
            .controlSize(.small).fixedSize()
        }
    }

    private func noticeBanner(_ text: String, warning: Bool, onClose: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            Text(text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.caption).frame(width: 18, height: 18)
            }
            .buttonStyle(.plain).accessibilityLabel("关闭提示")
        }
        .font(.callout)
        .foregroundStyle(warning ? Art.warmInk : Art.jade)
        .padding(12)
        .background(warning ? Art.wash : Art.jade.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
    }

    private var sortedPeriods: [CreditReport] { store.archive.sortedReports }

    private var currentPeriodIndex: Int {
        sortedPeriods.firstIndex(where: { $0.id == store.report.id }) ?? max(0, sortedPeriods.count - 1)
    }

    private var periodSwitcherBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { periodPickerGroup; Spacer(minLength: 8); deletePeriodButton }
                VStack(alignment: .leading, spacing: 8) { periodPickerGroup; deletePeriodButton }
            }
            Text("切换查看期只影响屏幕显示、不改档案；在界面里编辑账户、查询或概况时，只保存到当前选中的这一期。")
                .font(.caption2).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel(radius: 13))
    }

    private var periodPickerGroup: some View {
        HStack(spacing: 8) {
            smallTag("共 \(sortedPeriods.count) 期", tint: Art.lavender, bg: Art.coolWash)
            Picker("报告期", selection: Binding(
                get: { store.report.id },
                set: { store.selectReport(id: $0) }
            )) {
                ForEach(sortedPeriods.reversed(), id: \.id) { period in
                    Text("\(period.reportDate)\(period.id == sortedPeriods.last?.id ? "（最新）" : "")").tag(period.id)
                }
            }
            .labelsHidden()
            .frame(minWidth: 150, maxWidth: 215)
            HStack(spacing: 4) {
                Button { stepPeriod(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 24)
                }
                .help("查看更早一期").disabled(currentPeriodIndex <= 0)
                Button { stepPeriod(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 24, height: 24)
                }
                .help("查看更新一期").disabled(currentPeriodIndex >= sortedPeriods.count - 1)
            }
            .buttonStyle(StudioActionButtonStyle()).controlSize(.small).fixedSize()
        }
    }

    private var deletePeriodButton: some View {
        Button("删除本期…", role: .destructive) { confirmDeletePeriod = true }
            .controlSize(.small).fixedSize()
    }

    private func stepPeriod(_ delta: Int) {
        let nextIndex = currentPeriodIndex + delta
        guard sortedPeriods.indices.contains(nextIndex) else { return }
        store.selectReport(id: sortedPeriods[nextIndex].id)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("还没有录入个人征信报告", systemImage: "doc.text.magnifyingglass")
                .font(.title3.weight(.semibold)).foregroundStyle(Art.ink)
            Text("把简版征信里的各行占用、信用卡/贷款账户和机构查询记录录进来，自动帮你算每行估算占用率与 1/3/6/12 月滚动查询窗口。所有数据仅保存在这台 Mac 的独立私密文件里。")
                .font(.callout).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("手动添加账户") { accountDraft = CreditAccount(bank: "", institution: "") }
                    .buttonStyle(StudioActionButtonStyle(prominent: true))
                Button("填写报告概况") { metaDraft = MetaEditorPayload(report: store.report) }
                Button("导入 JSON 备份") { importBackup() }
                Button("先看示例数据") {
                    do { try store.loadSample(); feedback = "已载入合成示例数据，熟悉后可清空并录入你自己的报告。" }
                    catch { showError(error) }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel())
    }

    private var activeCreditCards: [CreditAccount] {
        store.report.accounts.filter { $0.isCreditCard && $0.isActive }
    }

    private var bankSummaries: [CreditBankSummary] {
        CreditReportStats.bankSummaries(store.report.accounts)
    }

    private var heroCard: some View {
        let summaries = bankSummaries
        let totalLimit = summaries.reduce(0.0) { $0 + $1.maxLimit }
        let totalBalance = summaries.reduce(0.0) { $0 + $1.totalBalance }
        let utilization = totalLimit > 0 ? totalBalance / totalLimit : nil
        let rmbCount = activeCreditCards.filter { $0.currency == "人民币" }.count
        let foreignCount = activeCreditCards.count - rmbCount

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("报告生成日期").font(.caption).foregroundStyle(.white.opacity(0.72))
                    Text(store.report.reportDate.isEmpty ? "未填写" : store.report.reportDate)
                        .font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                }
                Spacer()
                Text(store.report.id == sortedPeriods.last?.id ? "最新一期" : "历史期快照").font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(.white.opacity(0.12), in: Capsule())
                    .foregroundStyle(.white.opacity(0.9))
            }
            if !store.report.sourceLabel.isEmpty {
                Text(store.report.sourceLabel).font(.caption).foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                heroMetric("未销户信用卡", "\(activeCreditCards.count) 户", sub: "人民币 \(rmbCount) · 外币 \(foreignCount)")
                heroMetric("各行最高额度合计", moneyLabel(totalLimit, hasValue: !summaries.isEmpty), sub: "按行去重估算，勿逐户相加")
                heroMetric("报送余额合计", moneyLabel(totalBalance, hasValue: !summaries.isEmpty), sub: "各未销户账户余额加总")
                heroMetric("整体估算占用", percentLabel(utilization), sub: "估算口径，非官方负债率")
            }
        }
        .foregroundStyle(.white)
        .padding(19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 18)
            shape.fill(LinearGradient(colors: [Art.color(0x393D52, 0x34374D), Art.graphite, Art.color(0x282D40, 0x242737)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            CardContours(tint: Art.coral).clipShape(shape)
            shape.strokeBorder(.white.opacity(0.14), lineWidth: 1)
        }
    }

    private func heroMetric(_ title: String, _ value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.72))
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 11))
    }

    @ViewBuilder private var complianceStrip: some View {
        if !store.report.overdueSummary.isEmpty || !store.report.publicRecordNote.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !store.report.overdueSummary.isEmpty {
                    Label(store.report.overdueSummary, systemImage: "checkmark.shield")
                        .font(.callout).foregroundStyle(Art.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !store.report.publicRecordNote.isEmpty {
                    Label(store.report.publicRecordNote, systemImage: "doc.text")
                        .font(.callout).foregroundStyle(Art.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 13))
        }
    }

    private var bankSummarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if bankSummaries.isEmpty {
                hintCard("暂无未销户信用卡账户汇总。在「账户明细」添加状态为「正常」的信用卡账户后，这里会自动按银行汇总。")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], spacing: 12) {
                    ForEach(bankSummaries) { summary in
                        bankSummaryCard(summary)
                    }
                }
            }
            hintCard("口径说明：简版报告同一卡的多币种账户会重复列示额度，所以「各行最高额度」取该行未销户账户中的最高信用额度，不逐户相加；占用率 = 该行未销户余额合计 ÷ 该行最高额度（余额已按报告折算人民币）。点击卡片可跳到该行账户明细。")
        }
    }

    private func bankSummaryCard(_ summary: CreditBankSummary) -> some View {
        let ratio = summary.utilization
        let barColor: Color = {
            guard let r = ratio else { return Art.muted }
            if r >= 0.9 { return Art.warmInk }
            if r >= 0.6 { return Art.coral }
            return Art.jade
        }()
        return Button {
            bankFilter = summary.bank
            accountFilter = 0
            accountSearch = ""
            section = 1
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    BankMark(bank: summary.bank, size: 28)
                    Text(summary.bank).font(.headline).foregroundStyle(Art.ink)
                    Spacer(minLength: 4)
                    Text("\(summary.accountCount) 户").font(.caption).foregroundStyle(Art.muted)
                }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("报送余额合计").font(.caption2).foregroundStyle(Art.muted)
                        Text(moneyLabel(summary.totalBalance, hasValue: true))
                            .font(.system(size: 19, weight: .bold)).monospacedDigit().foregroundStyle(Art.ink)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("最高列示额度").font(.caption2).foregroundStyle(Art.muted)
                        Text(moneyLabel(summary.maxLimit, hasValue: summary.maxLimit > 0))
                            .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Art.ink)
                    }
                }
                HStack(spacing: 10) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Art.coolWash)
                            Capsule().fill(barColor)
                                .frame(width: max(0, min(ratio ?? 0, 1)) * geo.size.width)
                        }
                    }
                    .frame(height: 7)
                    Text(percentLabel(ratio))
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(barColor).fixedSize()
                }
                HStack {
                    Text("人民币 \(summary.rmbCount) 户 · 外币 \(summary.foreignCount) 户")
                        .font(.caption2).foregroundStyle(Art.muted)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Art.muted)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 14))
        }
        .buttonStyle(.plain)
    }

    private var filteredAccounts: [CreditAccount] {
        store.report.accounts.filter { account in
            let filterOK: Bool
            switch accountFilter {
            case 0: filterOK = account.isActive && !account.isLoan
            case 1: filterOK = account.status == "已销户"
            case 2: filterOK = account.isLoan
            default: filterOK = true
            }
            guard filterOK else { return false }
            if let bankFilter, account.bank != bankFilter { return false }
            let needle = accountSearch.trimmingCharacters(in: .whitespaces).lowercased()
            if needle.isEmpty { return true }
            return account.bank.lowercased().contains(needle)
                || account.institution.lowercased().contains(needle)
                || account.lastFour.lowercased().contains(needle)
                || account.note.lowercased().contains(needle)
        }
        .sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.openedAt > rhs.openedAt
        }
    }

    private var allBanksInAccounts: [String] {
        Array(Set(store.report.accounts.map(\.bank))).filter { !$0.isEmpty }.sorted()
    }

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        accountFilterSegments
                        Spacer(minLength: 8)
                        accountFilterControls
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        accountFilterSegments
                        accountFilterControls
                    }
                }
                HStack {
                    Text("显示 \(filteredAccounts.count) 个账户（全部共 \(store.report.accounts.count) 个）")
                        .font(.caption).foregroundStyle(Art.muted)
                    Spacer()
                    if bankFilter != nil || !accountSearch.isEmpty {
                        Button("清除筛选") { bankFilter = nil; accountSearch = "" }
                            .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(Art.lavender)
                    }
                }
            }

            if filteredAccounts.isEmpty {
                hintCard("当前筛选下没有账户记录。可点右上角「添加账户」新增，或清除筛选条件。")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredAccounts) { account in
                        accountCard(account)
                    }
                }
            }
        }
    }

    private var accountFilterSegments: some View {
        GlassSegments("账户筛选", selection: $accountFilter,
                      options: [(0, "未销户"), (1, "已销户"), (2, "贷款"), (3, "全部")])
            .accessibilityLabel("账户状态筛选")
    }

    private var accountFilterControls: some View {
        HStack(spacing: 8) {
            Picker("银行", selection: $bankFilter) {
                Text("全部银行").tag(nil as String?)
                ForEach(allBanksInAccounts, id: \.self) { bank in
                    Text(bank).tag(Optional(bank))
                }
            }
            .labelsHidden().fixedSize()
            TextField("搜索机构 / 尾号", text: $accountSearch)
                .textFieldStyle(.roundedBorder).frame(width: 135)
        }
    }

    private func accountCard(_ account: CreditAccount) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(account.bank.isEmpty ? "未命名银行" : account.bank)
                    .font(.headline).foregroundStyle(Art.ink)
                if !account.lastFour.isEmpty {
                    smallTag("尾号 \(account.lastFour)", tint: Art.lavender, bg: Art.coolWash)
                }
                if account.currency != "人民币" {
                    smallTag(account.currency, tint: Art.warmInk, bg: Art.wash)
                }
                smallTag(account.status, tint: statusTint(account.status), bg: statusTint(account.status).opacity(0.12))
                Spacer(minLength: 8)
                Button("编辑") { accountDraft = account }.controlSize(.small)
                Button("删除", role: .destructive) { accountToDelete = account }.controlSize(.small)
            }
            if !account.institution.isEmpty && account.institution != account.bank {
                Text(account.institution).font(.caption).foregroundStyle(Art.muted)
                    .lineLimit(1).help(account.institution)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], alignment: .leading, spacing: 8) {
                detailMetric("信用额度", moneyLabel(account.creditLimit, hasValue: account.creditLimit != nil))
                detailMetric(account.isLoan ? "剩余余额" : "已用 / 余额", moneyLabel(account.balance, hasValue: account.balance != nil))
                detailMetric("开立日期", account.openedAt.isEmpty ? "—" : account.openedAt)
                if !account.isActive {
                    detailMetric(account.status == "已结清" ? "结清年月" : "销户年月", account.closedAt.isEmpty ? "—" : account.closedAt)
                } else {
                    detailMetric("最近报送月", account.lastReportMonth.isEmpty ? "—" : account.lastReportMonth)
                }
                detailMetric("逾期次数", "\(account.overdueCount) 次", highlight: account.overdueCount > 0)
            }
            if !account.note.isEmpty {
                Text(account.note).font(.caption).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel(radius: 14))
    }

    private func trendMetric(_ title: String, _ value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Art.muted)
            Text(value).font(.callout.weight(.bold)).foregroundStyle(Art.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(sub).font(.caption2).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Art.canvas, in: RoundedRectangle(cornerRadius: 10))
    }

    private func detailMetric(_ title: String, _ value: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(Art.muted)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(highlight ? Art.warmInk : Art.ink).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusTint(_ status: String) -> Color {
        switch status {
        case "正常": return Art.jade
        case "未激活": return Art.warmInk
        case "已结清": return Art.lavender
        default: return Art.muted
        }
    }

    private func smallTag(_ text: String, tint: Color, bg: Color) -> some View {
        Text(text).font(.caption2.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(bg, in: Capsule())
            .foregroundStyle(tint).fixedSize()
    }

    private var basisDay: String {
        if queryBasis == 1 { return CreditReportStats.isoDayString(Date.now) }
        let d = store.report.reportDate.trimmingCharacters(in: .whitespaces)
        if d.count >= 10 { return String(d.prefix(10)) }
        return CreditReportStats.isoDayString(Date.now)
    }

    private var filteredQueries: [CreditQuery] {
        store.report.queries.filter { q in
            let filterOK: Bool
            switch queryFilter {
            case 0: filterOK = !q.isSelf
            case 1: filterOK = !q.isSelf && (q.reason == "信用卡审批" || q.reason == "贷款审批")
            case 2: filterOK = !q.isSelf && q.reason == "贷后管理"
            default: filterOK = q.isSelf
            }
            guard filterOK else { return false }
            let needle = querySearch.trimmingCharacters(in: .whitespaces).lowercased()
            if needle.isEmpty { return true }
            return q.institution.lowercased().contains(needle)
                || CreditReportStats.institutionShortLabel(q.institution).lowercased().contains(needle)
                || q.reason.lowercased().contains(needle)
        }
        .sorted { $0.date > $1.date }
    }

    private var queriesSection: some View {
        let windows = CreditReportStats.queryWindows(queries: store.report.queries, asOf: basisDay)
        let selfCount = store.report.queries.filter(\.isSelf).count
        let list = filteredQueries
        let visible = showAllQueries ? list : Array(list.prefix(20))

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text("机构查询滚动窗口").font(.headline).foregroundStyle(Art.ink).fixedSize()
                        Spacer(minLength: 10)
                        basisSegments
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("机构查询滚动窗口").font(.headline).foregroundStyle(Art.ink)
                        basisSegments
                    }
                }
                Text("基准日期 \(basisDay) · 按录入的查询明细自动滚动统计（不含 \(selfCount) 条本人查询）")
                    .font(.caption).foregroundStyle(Art.muted)

                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        Text("统计区间").frame(width: 115, alignment: .leading)
                        Text("信用卡审批").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("贷款审批").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("审批合计").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("贷后管理").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(Art.muted)
                    .padding(.bottom, 8)

                    ForEach(Array(windows.enumerated()), id: \.element.label) { index, window in
                        if index > 0 { Divider().opacity(0.45).padding(.vertical, 7) }
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(window.label).font(.callout.weight(.semibold)).foregroundStyle(Art.ink)
                                    .fixedSize(horizontal: true, vertical: false)
                                Text(window.startDate + " 起").font(.caption2).foregroundStyle(Art.muted).monospacedDigit()
                            }
                            .frame(width: 115, alignment: .leading)
                            Text("\(window.cardApprovals)").frame(maxWidth: .infinity, alignment: .trailing)
                            Text("\(window.loanApprovals)").frame(maxWidth: .infinity, alignment: .trailing)
                            HStack(spacing: 0) {
                                Spacer(minLength: 4)
                                Text("\(window.totalApprovals)").fontWeight(.semibold).foregroundStyle(Art.lavender)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Art.coolWash.opacity(0.6), in: Capsule())
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            Text("\(window.postLoan)").frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(.callout).monospacedDigit().foregroundStyle(Art.ink)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .background(Art.canvas, in: RoundedRectangle(cornerRadius: 11))

                Text("区间含起始日；晚于基准日期的记录不计入。个人查询不会推高机构查询次数；统计仅为养征信节奏参考，不是银行统一红线。")
                    .font(.caption2).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 14))

            VStack(alignment: .leading, spacing: 11) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        queryFilterSegments
                        Spacer(minLength: 8)
                        querySearchField
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        queryFilterSegments
                        querySearchField
                    }
                }
                Text("共 \(list.count) 条匹配记录" + (list.count > 20 && !showAllQueries ? "（先显示最近 20 条）" : ""))
                    .font(.caption).foregroundStyle(Art.muted)

                if visible.isEmpty {
                    Text("当前筛选下没有查询记录。").font(.caption).foregroundStyle(Art.muted)
                } else {
                    LazyVStack(spacing: 7) {
                        ForEach(visible) { query in
                            queryRow(query)
                        }
                    }
                    if list.count > 20 {
                        Button(showAllQueries ? "收起列表（只看最近 20 条）" : "展开全部 \(list.count) 条查询记录") {
                            showAllQueries.toggle()
                        }
                        .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(Art.warmInk)
                        .frame(maxWidth: .infinity).padding(.top, 4)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 14))
        }
    }

    private var basisSegments: some View {
        GlassSegments("统计基准", selection: $queryBasis,
                      options: [(0, "按报告日"), (1, "按今天")])
            .accessibilityLabel("查询窗口统计基准日")
    }

    private var queryFilterSegments: some View {
        GlassSegments("查询筛选", selection: $queryFilter,
                      options: [(0, "机构查询"), (1, "仅审批"), (2, "贷后管理"), (3, "本人查询")])
            .accessibilityLabel("查询记录筛选")
    }

    private var querySearchField: some View {
        TextField("搜索机构名称", text: $querySearch)
            .textFieldStyle(.roundedBorder).frame(width: 150)
    }

    private func queryRow(_ query: CreditQuery) -> some View {
        HStack(spacing: 10) {
            Text(query.date).font(.caption.monospacedDigit()).foregroundStyle(Art.muted).fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                Text(query.isSelf ? "本人查询" : CreditReportStats.institutionShortLabel(query.institution))
                    .font(.callout.weight(.medium)).foregroundStyle(Art.ink)
                    .lineLimit(1).help(query.institution)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            smallTag(query.isSelf ? "本人查询" : query.reason,
                     tint: queryTint(query), bg: queryTint(query).opacity(0.12))
            HStack(spacing: 2) {
                Button { queryDraft = query } label: {
                    Image(systemName: "pencil").font(.caption).frame(width: 24, height: 24)
                }
                .buttonStyle(.plain).foregroundStyle(Art.muted).help("编辑查询记录")
                Button { queryToDelete = query } label: {
                    Image(systemName: "trash").font(.caption).frame(width: 24, height: 24)
                }
                .buttonStyle(.plain).foregroundStyle(Art.muted).help("删除查询记录")
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .background(Art.canvas, in: RoundedRectangle(cornerRadius: 9))
    }

    private func queryTint(_ query: CreditQuery) -> Color {
        if query.isSelf { return Art.muted }
        switch query.reason {
        case "信用卡审批": return Art.coral
        case "贷款审批": return Art.lavender
        default: return Art.jade
        }
    }

    private var previousPeriod: CreditReport? {
        let idx = currentPeriodIndex
        guard sortedPeriods.count > 1, idx > 0, idx < sortedPeriods.count else { return nil }
        return sortedPeriods[idx - 1]
    }

    private func signedMoneyDelta(_ value: Double) -> String {
        if hideAmounts { return "¥ ••••" }
        let absLabel = moneyLabel(abs(value), hasValue: true)
        if abs(value) < 0.005 { return moneyLabel(0, hasValue: true) }
        return (value > 0 ? "+" : "−") + absLabel
    }

    private var reportInfoSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let prev = previousPeriod {
                let d = CreditReportStats.diff(older: prev, newer: store.report)
                VStack(alignment: .leading, spacing: 12) {
                    Text("与上一期对比（\(d.olderDate) → \(d.newerDate)）")
                        .font(.headline).foregroundStyle(Art.ink)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], alignment: .leading, spacing: 10) {
                        trendMetric("新开户账户", "+\(d.newlyOpened.count) 户", sub: "报告间新出现")
                        trendMetric("销户 / 结清", "\(d.newlyClosed.count) 户", sub: "期间状态变更")
                        trendMetric("期间新增机构查询", "\(d.institutionQueriesAdded) 次", sub: "两期报告日之间")
                        trendMetric("最高额度合计变化", signedMoneyDelta(d.maxLimitDelta), sub: "余额合计变化 \(signedMoneyDelta(d.balanceDelta))")
                    }
                    if !d.newlyOpened.isEmpty {
                        Text("新开户：" + d.newlyOpened.prefix(5).map { "\($0.openedAt) \($0.bank)\($0.currency == "人民币" ? "" : "（\($0.currency)）")" }.joined(separator: "；") + (d.newlyOpened.count > 5 ? " 等" : ""))
                            .font(.caption).foregroundStyle(Art.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !d.newlyClosed.isEmpty {
                        Text("销户/结清：" + d.newlyClosed.prefix(5).map { "\($0.bank)\($0.closedAt.isEmpty ? "" : "（\($0.closedAt)）")" }.joined(separator: "；") + (d.newlyClosed.count > 5 ? " 等" : ""))
                            .font(.caption).foregroundStyle(Art.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(Panel(radius: 14))
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("各期档案趋势一览（共 \(sortedPeriods.count) 期）").font(.headline).foregroundStyle(Art.ink)
                Text("按报告日期排列；点任意一期可切到该期的「银行占用」查看。").font(.caption).foregroundStyle(Art.muted)
                VStack(spacing: 8) {
                    ForEach(sortedPeriods.reversed(), id: \.id) { period in
                        let sums = CreditReportStats.bankSummaries(period.accounts)
                        let activeCC = period.accounts.filter { $0.isCreditCard && $0.isActive }.count
                        let lim = sums.reduce(0.0) { $0 + $1.maxLimit }
                        let bal = sums.reduce(0.0) { $0 + $1.totalBalance }
                        let isCurrent = period.id == store.report.id
                        Button {
                            store.selectReport(id: period.id)
                            section = 0
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(period.reportDate).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Art.ink)
                                        if period.id == sortedPeriods.last?.id { smallTag("最新", tint: Art.jade, bg: Art.jade.opacity(0.12)) }
                                        if isCurrent { smallTag("查看中", tint: Art.lavender, bg: Art.coolWash) }
                                    }
                                    Text("未销户信用卡 \(activeCC) 户").font(.caption2).foregroundStyle(Art.muted)
                                }
                                Spacer(minLength: 8)
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text("额度 \(moneyLabel(lim, hasValue: lim > 0))").font(.caption.weight(.medium)).foregroundStyle(Art.ink)
                                    Text("余额 \(moneyLabel(bal, hasValue: true))").font(.caption2).foregroundStyle(Art.muted)
                                }
                            }
                            .padding(11)
                            .background(isCurrent ? Art.wash.opacity(0.45) : Art.canvas, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 14))

            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("报告基本信息与备注").font(.headline).foregroundStyle(Art.ink)
                    Spacer()
                    Button("编辑概况") { metaDraft = MetaEditorPayload(report: store.report) }.controlSize(.small)
                }
                infoRow("报告生成日期", store.report.reportDate)
                Divider()
                infoRow("来源与口径说明", store.report.sourceLabel)
                Divider()
                infoRow("履约与逾期概况", store.report.overdueSummary)
                Divider()
                infoRow("公共信息记录", store.report.publicRecordNote)
                Divider()
                infoRow("个人备注与使用边界", store.report.notes)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 14))

            VStack(alignment: .leading, spacing: 11) {
                Label("本地存储与隐私保护", systemImage: "lock.shield")
                    .font(.headline).foregroundStyle(Art.jade)
                Text("征信数据单独保存在 Mac 本机的独立文件 credit-report.json（权限 0600，仅本人系统账户可读写），不写入卡片档案 library.json，不参与 NAS 同步，不写入 Apple 提醒事项或备忘录。数据结构不记录身份证号、完整姓名或征信报告编号。")
                    .font(.caption).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(store.fileURL.path)
                    .font(.caption2.monospaced()).foregroundStyle(Art.muted)
                    .textSelection(.enabled).lineLimit(2)
                Text("全部历史期一起保存在同一个文件里；每次修改前会自动备份全部期数到同目录 Credit Backups 文件夹（保留最近 10 份，当前已有 \(store.backupCount()) 份）。「隐藏金额」只作用于屏幕显示，导出备份文件仍包含完整数值，请妥善保管导出的文件。")
                    .font(.caption2).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("导出 JSON 备份…") { exportBackup() }.controlSize(.small)
                    Button("导入 JSON 备份…") { importBackup() }.controlSize(.small)
                    if FileManager.default.fileExists(atPath: store.fileURL.path) {
                        Button("在 Finder 中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                        }.controlSize(.small)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 14))
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(Art.muted)
            Text(value.isEmpty ? "（未填写）" : value)
                .font(.callout).foregroundStyle(value.isEmpty ? Art.muted : Art.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hintCard(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(Art.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Panel(radius: 12))
    }

    private func moneyLabel(_ value: Double?, hasValue: Bool) -> String {
        guard hasValue, let value, value.isFinite else { return "—" }
        if hideAmounts { return "¥ ••••" }
        if abs(value - value.rounded()) < 0.001, abs(value) < 1e15 {
            return "¥" + Int64(value.rounded()).formatted(.number)
        }
        return "¥" + Decimal(value).formatted(.number.precision(.fractionLength(2)))
    }

    private func percentLabel(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite else { return "—" }
        if hideAmounts { return "••%" }
        return ratio.formatted(.percent.precision(.fractionLength(1)))
    }

    private func persist(_ next: CreditReport) {
        do { try store.save(next) } catch { showError(error) }
    }

    private func showError(_ error: Error) {
        store.errorMessage = error.localizedDescription
    }

    private func saveAccount(_ updated: CreditAccount) {
        var next = store.report
        var clean = updated
        if clean.status == "正常" { clean.closedAt = "" }
        if let idx = next.accounts.firstIndex(where: { $0.id == clean.id }) {
            next.accounts[idx] = clean
        } else {
            next.accounts.append(clean)
        }
        persist(next)
    }

    private func saveQuery(_ updated: CreditQuery) {
        var next = store.report
        if let idx = next.queries.firstIndex(where: { $0.id == updated.id }) {
            next.queries[idx] = updated
        } else {
            next.queries.append(updated)
        }
        next.queries.sort { $0.date > $1.date }
        persist(next)
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.title = "导出征信数据备份"
        panel.nameFieldStringValue = "credit-report-\(store.report.reportDate.isEmpty ? "backup" : store.report.reportDate).json"
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    try store.export(to: url)
                    feedback = "已导出备份到 \(url.lastPathComponent)。"
                } catch { showError(error) }
            }
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.title = "选择征信备份 JSON 文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    feedback = try store.importFile(from: url)
                } catch {
                    store.errorMessage = "导入失败：文件不是有效的征信备份 JSON（原数据未改动）。\(error.localizedDescription)"
                }
            }
        }
    }
}

private struct CreditMetaEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reportDate: String
    @State private var sourceLabel: String
    @State private var overdueSummary: String
    @State private var publicRecordNote: String
    @State private var notes: String
    private let original: CreditReport
    let onSave: (CreditReport) -> Void

    init(report: CreditReport, onSave: @escaping (CreditReport) -> Void) {
        self.original = report
        self.onSave = onSave
        _reportDate = State(initialValue: report.reportDate)
        _sourceLabel = State(initialValue: report.sourceLabel)
        _overdueSummary = State(initialValue: report.overdueSummary)
        _publicRecordNote = State(initialValue: report.publicRecordNote)
        _notes = State(initialValue: report.notes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("编辑报告概况").font(.title3.weight(.semibold)).foregroundStyle(Art.ink)
            VStack(alignment: .leading, spacing: 10) {
                field("报告生成日期（YYYY-MM-DD）") {
                    TextField("如 2026-12-06", text: $reportDate).textFieldStyle(.roundedBorder)
                }
                field("来源与口径说明") {
                    TextField("如：个人信用报告（本人查询简版）", text: $sourceLabel).textFieldStyle(.roundedBorder)
                }
                field("履约与逾期概况") {
                    TextField("如：信用卡与贷款均无逾期记录", text: $overdueSummary, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(2...4)
                }
                field("公共信息记录") {
                    TextField("如：近 5 年无公共信息记录", text: $publicRecordNote, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(2...3)
                }
                field("个人备注与使用边界") {
                    TextField("可写个人口径提醒、复核计划等", text: $notes, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(3...7)
                }
            }
            if !trimmedDate.isEmpty && !CreditReportStats.isValidDayString(trimmedDate) {
                Text("报告生成日期请按 YYYY-MM-DD 格式填写（如 2026-12-06），用于「按报告日」滚动统计。")
                    .font(.caption).foregroundStyle(Art.warmInk)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    var next = original
                    next.reportDate = trimmedDate
                    next.sourceLabel = sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                    next.overdueSummary = overdueSummary.trimmingCharacters(in: .whitespacesAndNewlines)
                    next.publicRecordNote = publicRecordNote.trimmingCharacters(in: .whitespacesAndNewlines)
                    next.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(next)
                    dismiss()
                }
                .buttonStyle(StudioActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!trimmedDate.isEmpty && !CreditReportStats.isValidDayString(trimmedDate))
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private var trimmedDate: String { reportDate.trimmingCharacters(in: .whitespaces) }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(Art.muted)
            content()
        }
    }
}

private struct CreditAccountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var bank: String
    @State private var institution: String
    @State private var accountType: String
    @State private var currency: String
    @State private var lastFour: String
    @State private var openedAt: String
    @State private var status: String
    @State private var closedAt: String
    @State private var limitText: String
    @State private var balanceText: String
    @State private var lastReportMonth: String
    @State private var overdueText: String
    @State private var note: String
    private let originalID: String
    private let onSave: (CreditAccount) -> Void

    init(account: CreditAccount, onSave: @escaping (CreditAccount) -> Void) {
        self.originalID = account.id
        self.onSave = onSave
        _bank = State(initialValue: account.bank)
        _institution = State(initialValue: account.institution)
        _accountType = State(initialValue: account.accountType)
        _currency = State(initialValue: account.currency)
        _lastFour = State(initialValue: account.lastFour)
        _openedAt = State(initialValue: account.openedAt)
        _status = State(initialValue: account.status)
        _closedAt = State(initialValue: account.closedAt)
        _limitText = State(initialValue: account.creditLimit.map(Self.numText) ?? "")
        _balanceText = State(initialValue: account.balance.map(Self.numText) ?? "")
        _lastReportMonth = State(initialValue: account.lastReportMonth)
        _overdueText = State(initialValue: String(account.overdueCount))
        _note = State(initialValue: account.note)
    }

    private static func numText(_ value: Double) -> String {
        value.rounded() == value ? String(Int64(value)) : String(value)
    }

    private var validationProblem: String? {
        if bank.trimmingCharacters(in: .whitespaces).isEmpty { return "请填写银行或机构简称。" }
        let od = openedAt.trimmingCharacters(in: .whitespaces)
        if !od.isEmpty && !CreditReportStats.isValidDayString(od) { return "开立日期请用 YYYY-MM-DD 格式，或留空。" }
        if parseAmount(limitText) == .invalid || parseAmount(balanceText) == .invalid {
            return "额度与余额请填不小于 0 的数字（元），或留空。"
        }
        let l4 = lastFour.trimmingCharacters(in: .whitespaces)
        if !l4.isEmpty && (!l4.allSatisfy(\.isNumber) || l4.count > 4) { return "卡片尾号只能填 4 位以内数字，或留空。" }
        if (Int(overdueText.trimmingCharacters(in: .whitespaces)) ?? -1) < 0 { return "逾期次数需填不小于 0 的整数。" }
        return nil
    }

    private enum AmountParse: Equatable { case value(Double?), invalid }

    private func parseAmount(_ text: String) -> AmountParse {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "，", with: "")
            .trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty { return .value(nil) }
        guard let value = Double(cleaned), value.isFinite, value >= 0 else { return .invalid }
        return .value(value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("账户信息").font(.title3.weight(.semibold)).foregroundStyle(Art.ink)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)],
                      alignment: .leading, spacing: 11) {
                editorField("银行简称（用于分组）") {
                    TextField("如：招商银行", text: $bank).textFieldStyle(.roundedBorder)
                        .onChange(of: bank) { _, newValue in
                            if institution.trimmingCharacters(in: .whitespaces).isEmpty {
                                institution = newValue
                            }
                        }
                }
                editorField("开立日期（YYYY-MM-DD）") {
                    TextField("如 2025-01-01", text: $openedAt).textFieldStyle(.roundedBorder)
                }
                editorField("机构全称（报告原文）") {
                    TextField("如：某银行股份有限公司信用卡中心", text: $institution).textFieldStyle(.roundedBorder)
                }
                editorField("账户状态") {
                    Picker("账户状态", selection: $status) {
                        ForEach(creditAccountStatuses, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden()
                }
                editorField("账户类型") {
                    Picker("账户类型", selection: $accountType) {
                        ForEach(creditAccountTypes, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden()
                }
                editorField("销户 / 结清年月（可空）") {
                    TextField("如 2026-08，正常留空", text: $closedAt).textFieldStyle(.roundedBorder)
                }
                editorField("币种") {
                    Picker("币种", selection: $currency) {
                        ForEach(creditCurrencies, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden()
                }
                editorField("最近报送月份（可空）") {
                    TextField("如 2026-11", text: $lastReportMonth).textFieldStyle(.roundedBorder)
                }
                editorField("信用额度（元，可空）") {
                    TextField("折算人民币数值", text: $limitText).textFieldStyle(.roundedBorder)
                }
                editorField("已用 / 余额（元，可空）") {
                    TextField("折算人民币数值", text: $balanceText).textFieldStyle(.roundedBorder)
                }
                editorField("卡片尾号（可空）") {
                    TextField("仅尾号 4 位", text: $lastFour).textFieldStyle(.roundedBorder)
                }
                editorField("历史逾期次数") {
                    TextField("0", text: $overdueText).textFieldStyle(.roundedBorder)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("备注（如分期、额度共享等说明）").font(.caption).foregroundStyle(Art.muted)
                TextField("可空", text: $note, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...4)
            }
            Text("金额单位为元（报告已把外币账户折算人民币）；状态为「正常」时保存会自动清空销户/结清年月。各行汇总按未销户账户自动计算，无需重复填汇总表。")
                .font(.caption2).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let problem = validationProblem {
                Text(problem).font(.caption).foregroundStyle(Art.warmInk)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    guard case .value(let limitValue) = parseAmount(limitText),
                          case .value(let balanceValue) = parseAmount(balanceText) else { return }
                    let trimmedBank = bank.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedInst = institution.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(CreditAccount(
                        id: originalID, bank: trimmedBank,
                        institution: trimmedInst.isEmpty ? trimmedBank : trimmedInst,
                        accountType: accountType, currency: currency,
                        lastFour: lastFour.trimmingCharacters(in: .whitespaces),
                        openedAt: openedAt.trimmingCharacters(in: .whitespaces),
                        closedAt: closedAt.trimmingCharacters(in: .whitespaces),
                        creditLimit: limitValue, balance: balanceValue,
                        status: status,
                        lastReportMonth: lastReportMonth.trimmingCharacters(in: .whitespaces),
                        overdueCount: Int(overdueText.trimmingCharacters(in: .whitespaces)) ?? 0,
                        note: note.trimmingCharacters(in: .whitespacesAndNewlines)
                    ))
                    dismiss()
                }
                .buttonStyle(StudioActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(validationProblem != nil)
            }
        }
        .padding(24)
        .frame(width: 660)
    }

    private func editorField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Art.muted)
            content()
        }
    }
}

private struct CreditQueryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var date: String
    @State private var institution: String
    @State private var reason: String
    @State private var isSelf: Bool
    private let originalID: String
    let onSave: (CreditQuery) -> Void

    init(query: CreditQuery, onSave: @escaping (CreditQuery) -> Void) {
        self.originalID = query.id
        self.onSave = onSave
        _date = State(initialValue: query.date)
        _institution = State(initialValue: query.institution)
        _reason = State(initialValue: query.reason)
        _isSelf = State(initialValue: query.isSelf)
    }

    private var valid: Bool {
        CreditReportStats.isValidDayString(date) && !institution.trimmingCharacters(in: .whitespaces).isEmpty && !reason.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("查询记录").font(.title3.weight(.semibold)).foregroundStyle(Art.ink)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("查询日期（YYYY-MM-DD）").font(.caption).foregroundStyle(Art.muted)
                    HStack {
                        TextField("2026-11-24", text: $date).textFieldStyle(.roundedBorder)
                        Button("今天") { date = CreditReportStats.isoDayString(Date.now) }.controlSize(.small)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("查询机构（报告原文或简称）").font(.caption).foregroundStyle(Art.muted)
                    TextField("机构名称", text: $institution).textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("查询原因").font(.caption).foregroundStyle(Art.muted)
                    TextField("查询原因", text: $reason).textFieldStyle(.roundedBorder)
                    HStack(spacing: 6) {
                        ForEach(["信用卡审批", "贷款审批", "贷后管理", "本人查询"], id: \.self) { preset in
                            Button(preset) {
                                if preset == "本人查询" {
                                    reason = "本人查询"
                                    institution = "本人"
                                    isSelf = true
                                } else {
                                    reason = preset
                                    if isSelf { isSelf = false; if institution == "本人" { institution = "" } }
                                }
                            }
                            .buttonStyle(.plain).font(.caption2.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(reason == preset ? Art.wash : Art.canvas, in: Capsule())
                            .foregroundStyle(reason == preset ? Art.warmInk : Art.ink)
                        }
                    }
                }
                Toggle("这是本人查询（不计入机构审批与贷后统计）", isOn: Binding(
                    get: { isSelf },
                    set: { newValue in
                        isSelf = newValue
                        if newValue {
                            institution = "本人"
                            if !reason.hasPrefix("本人查询") { reason = "本人查询" }
                        }
                    }
                ))
                .tint(Art.coral).font(.callout)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    onSave(CreditQuery(id: originalID,
                                       date: date.trimmingCharacters(in: .whitespaces),
                                       institution: institution.trimmingCharacters(in: .whitespacesAndNewlines),
                                       reason: reason.trimmingCharacters(in: .whitespacesAndNewlines),
                                       isSelf: isSelf))
                    dismiss()
                }
                .buttonStyle(StudioActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
            }
        }
        .padding(24)
        .frame(width: 470)
    }
}

private struct BatchQueryPasteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    let onAdd: ([CreditQuery]) -> Void

    private var result: ([CreditQuery], Int) {
        let r = CreditReportStats.parseBatchQueries(text)
        return (r.parsed, r.skipped)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("批量粘贴查询记录").font(.title3.weight(.semibold)).foregroundStyle(Art.ink)
            Text("每行一条，支持「2026-11-24 招商银行 信用卡审批」「2026年11月24日 招商银行 信用卡审批」等格式；本人查询可写「2026-09-06 本人 本人查询」。相同的日期 + 机构 + 原因会自动去重。")
                .font(.caption).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.body)
                .frame(minHeight: 200, maxHeight: 300)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Art.surface, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Art.stroke) }

            HStack {
                Text("已识别 \(result.0.count) 条" + (result.1 > 0 ? " · 跳过无法识别 \(result.1) 行" : ""))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(result.1 > 0 ? Art.warmInk : Art.muted)
                Spacer()
            }
            if let first = result.0.first {
                Text("首条预览：\(first.date) · \(first.institution) · \(first.reason)")
                    .font(.caption2).foregroundStyle(Art.muted)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("添加记录") {
                    onAdd(result.0)
                    dismiss()
                }
                .buttonStyle(StudioActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(result.0.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}
