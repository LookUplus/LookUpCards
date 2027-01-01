import AppKit
import SwiftUI

enum Art {
    static let coral = color(0xEF8354, 0xEF8354)
    static let canvas = color(0xF2F1F6, 0x1F2230)
    static let sidebar = color(0xF8F7FB, 0x252837)
    static let surface = color(0xFFFFFF, 0x2D3142)
    static let stroke = color(0xE2DFE9, 0x44485B)
    static let ink = color(0x2D3142, 0xF2F1F6)
    static let muted = color(0x585967, 0xC6C8D8)
    static let wash = color(0xFCE6DD, 0x503A3B)
    static let warmInk = color(0x864128, 0xFFB496)
    static let jade = color(0x256B58, 0x8DDBC2)
    static let graphite = color(0x2D3142, 0x2D3142)
    static let lavender = color(0x5B4D88, 0xCABAF3)
    static let coolWash = color(0xECE9F2, 0x3B4055)
    static let logoStroke = Color.black.opacity(0.055)

    static func color(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((value >> 16) & 255) / 255,
                           green: Double((value >> 8) & 255) / 255,
                           blue: Double(value & 255) / 255, alpha: 1)
        })
    }
}

struct SidebarSyncRow: View {
    let title: String
    let subtitle: String
    let icon: String
    let actionIcon: String
    let warning: Bool
    var cool = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 29, height: 29)
                .background(cool && !warning ? Art.coolWash : Art.wash, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(cool && !warning ? Art.lavender : Art.warmInk)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(Art.ink)
                Text(subtitle).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(warning ? Art.warmInk : Art.muted)
            }
            .lineLimit(1)
            Spacer(minLength: 2)
            Image(systemName: actionIcon).font(.caption).foregroundStyle(Art.muted).frame(width: 14)
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

struct Panel: ViewModifier {
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content.background(Art.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Art.stroke, lineWidth: 1).allowsHitTesting(false) }
    }
}

struct StudioActionButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let small = controlSize == .small
        let shape = RoundedRectangle(cornerRadius: small ? 8 : 10, style: .continuous)
        configuration.label
            .font(.system(size: small ? 12 : 13, weight: .semibold))
            .foregroundStyle(prominent ? Art.graphite : Art.ink)
            .padding(.horizontal, small ? 9 : 12)
            .padding(.vertical, small ? 4 : 5.5)
            .background(prominent ? Art.coral : Art.surface, in: shape)
            .overlay { shape.strokeBorder(prominent ? Color.clear : Art.stroke, lineWidth: 1).allowsHitTesting(false) }
            .opacity(!isEnabled ? 0.46 : (configuration.isPressed ? 0.8 : 1))
            .contentShape(shape)
    }
}

struct CardContours: View {
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.91, y: size.height * 1.02)
            let diameter = max(size.height * 1.85, size.width * 0.49)
            for index in 0..<6 {
                let offset = CGFloat(index) * 15
                let ring = CGRect(x: center.x - diameter / 2 - offset, y: center.y - diameter / 2 - offset,
                                  width: diameter + offset * 2, height: diameter + offset * 2)
                context.stroke(Path(ellipseIn: ring), with: .color(tint.opacity(0.19 - Double(index) * 0.019)), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct CardFace: View {
    let card: Card
    var selected = false

    private var brandTint: Color {
        let color = BankBrand.match(card.bank)?.tint ?? 0xEF8354
        return Art.color(color, color)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                BankMark(bank: card.bank, size: 30)
                Text(BankBrand.displayName(for: card.bank))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Art.muted)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Group {
                    if let image = card.customArtwork.flatMap(NSImage.init(data:)) {
                        Image(nsImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true)
                    } else if let artwork = CardArtwork.matching(card), artwork.image != nil {
                        CardArtworkImage(artwork: artwork)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .accessibilityHidden(true)
                    } else {
                        CardNetworkBadge(card: card)
                    }
                }
                .frame(width: 72, height: 44, alignment: .trailing)
            }
            Text(card.name)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 40, alignment: .topLeading)
                .help(card.name)
            if let limit = card.limit {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.kind.limitTitle)
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(Art.muted)
                    Text(limit).font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.82)
                }
                .padding(.leading, 7)
                .overlay(alignment: .leading) {
                    Capsule().fill(Art.coral).frame(width: 2)
                }
                .help(limit)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                Text(card.lastFour.isEmpty ? "••••" : "••••  " + card.lastFour)
                    .font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1)
                Spacer(minLength: 0)
                if !card.expiry.isEmpty {
                    Text(card.expiry).font(.caption.monospacedDigit())
                }
            }
            .foregroundStyle(Art.muted)
        }
        .foregroundStyle(Art.ink)
        .padding(14)
        .frame(height: 180)
        .background {
            ZStack {
                shape.fill(Art.surface)
                shape.fill(LinearGradient(colors: [.clear, brandTint.opacity(0.115)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                CardContours(tint: brandTint).clipShape(shape)
                shape.strokeBorder(selected ? Art.coral : Art.stroke, lineWidth: selected ? 1.6 : 1)
            }
        }
    }
}

private struct CardNetworkBadge: View {
    let card: Card
    var expanded = false

    var body: some View {
        if let network = CardNetwork.match(card.network), let logo = network.logo {
            CardNetworkMark(network: network, image: logo, expanded: expanded)
        } else if !card.network.isEmpty {
            Text(card.network).lineLimit(1)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Art.muted)
        } else if expanded {
            Image(systemName: card.kind.icon).font(.title2).foregroundStyle(Art.muted)
                .accessibilityHidden(true)
        }
    }
}

enum WorkspacePage: Hashable {
    static let mileageHubDefault: WorkspacePage = .mileageCompare

    case overview, cards, spending, creditReport, mileage, mileageCompare, benefits, history, bank(String)

    var title: String {
        switch self {
        case .overview: "权益总览"
        case .cards: "我的卡片"
        case .spending: "月度消费"
        case .creditReport: "个人征信"
        case .mileage: "里程测算"
        case .mileageCompare: "里程对比"
        case .benefits: "权益与提醒"
        case .history: "已完成"
        case .bank(let bank): bank
        }
    }
}

enum ReminderFilter: String, CaseIterable {
    case all = "全部"
    case week = "近 7 天"
    case repeating = "循环"
    case renewal = "续期待核"
    case missing = "原提醒缺失"
}

enum CardFilter: String, CaseIterable {
    case all = "全部"
    case credit = "信用卡"
    case debit = "储蓄卡"

    var kind: CardKind? {
        switch self {
        case .all: nil
        case .credit: .credit
        case .debit: .debit
        }
    }
}

enum EditSheet: Identifiable {
    case card(Card), benefit(Benefit), bank(BankProfile), agentBatch
    private static let agentBatchID = UUID()
    var id: UUID {
        switch self {
        case .card(let card): card.id
        case .benefit(let benefit): benefit.id
        case .bank(let profile): profile.id
        case .agentBatch: Self.agentBatchID
        }
    }
}

#if !LOOKUP_CARDS_TESTS
@main
#endif
struct LookUpCardsApp: App {
    @StateObject private var library = CardLibrary()
    @AppStorage("cardAppearance") private var appearance = "system"

    var body: some Scene {
        Window("LookUp Cards", id: "library") {
            Dashboard()
                .environmentObject(library)
                .environment(\.bankProfiles, library.data.bankProfiles ?? [])
                .preferredColorScheme(appearance == "dark" ? .dark : (appearance == "light" ? .light : nil))
                .tint(Art.coral)
                .frame(minWidth: 910, minHeight: 610)
                .onOpenURL { library.open($0) }
                .task {
                    library.startReminderSync()
                    library.receiptInbox.resume()
                    if library.canUseNAS { library.nasSync.start() }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    library.queueReminderRefresh()
                    if library.canUseNAS { library.nasSync.poll(force: true) }
                }
        }
        .defaultSize(width: 1220, height: 790)
        .commands {
            CommandMenu("信用卡") {
                Button("导入 Credit Card 提醒") { Task { await library.importReminders() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(library.busy || library.previewMode)
                Button("从 1Password 导入卡片") { Task { await library.importCards() } }
                    .disabled(library.busy || library.previewMode)
                Button("检查 1Password 连接") { Task { await library.checkCardConnection() } }
                    .disabled(library.busy || library.previewMode)
            }
            CommandMenu("外观") {
                Picker("界面模式", selection: $appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色模式").tag("light")
                    Text("深色模式").tag("dark")
                }
                .pickerStyle(.inline)
            }
        }
    }
}

struct Dashboard: View {
    @EnvironmentObject private var library: CardLibrary
    @State private var page: WorkspacePage = .overview
    @State private var selectedCard: UUID?
    @State private var selectedBenefit: UUID?
    @State private var search = ""
    @State private var cardFilter: CardFilter = .all
    @State private var category: BenefitKind?
    @State private var reminderFilter = ReminderFilter.all
    @State private var sheet: EditSheet?
    @State private var confirm: Benefit?
    @State private var pendingDeletion: Benefit?
    @State private var revealedNumber: String?
    @State private var confirmationShown = false
    @State private var batchPrompt = false
    @State private var spendMonth = SpendMonth.current
    @State private var spendCardID: UUID?
    @FocusState private var searchFocused: Bool

    private var cards: [Card] { library.data.cards }
    private var benefits: [Benefit] { library.data.visibleBenefits }
    private var agenda: ReminderAgenda { library.reminderAgenda }
    private var upcoming: [Benefit] { agenda.upcoming }
    private var showingSearch: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var banks: [String] {
        Set((cards.map(\.bank) + benefits.map(\.bank) + (library.data.bankProfiles ?? []).map(\.name)).map(BankBrand.displayName(for:)))
            .filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    private var comingWeek: [Benefit] {
        let today = Calendar.current.startOfDay(for: .now)
        let followingWeek = Calendar.current.date(byAdding: .day, value: 7, to: today) ?? today
        return upcoming.filter { benefit in
            guard let date = benefit.schedule.date else { return false }
            return today <= date && date < followingWeek
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                toolbar
                Divider()
                HStack(spacing: 0) {
                    ScrollView {
                        mainContent
                            .padding(.horizontal, 32)
                            .padding(.vertical, 24)
                            .frame(maxWidth: 1100, alignment: .topLeading)
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                    .scrollIndicators(.automatic)
                    .id(showingSearch ? "search-results" : hubScrollIdentity)
                    if let benefit = benefits.first(where: { $0.id == selectedBenefit }) {
                        Divider()
                        benefitInspector(benefit).frame(width: 330)
                    } else if let card = cards.first(where: { $0.id == selectedCard }) {
                        Divider()
                        cardInspector(card).frame(width: 310)
                    }
                }
            }
        }
        .background(Art.canvas)
        .foregroundStyle(Art.ink)
        .sheet(item: $sheet) { item in
            switch item {
            case .agentBatch:
                AgentBatchEditor()
            case .card(let card):
                CardEditor(card: card, savedCards: cards) { updated, number in
                    try await library.saveCard(updated, number: number)
                    showCard(updated)
                }
            case .benefit(let benefit):
                BenefitEditor(benefit: benefit, cards: cards) { updated, publish in
                    try await library.saveBenefit(updated, publish: publish)
                    selectedBenefit = updated.id
                }
            case .bank(let profile):
                BankProfileEditor(draft: profile) { updated in
                    try library.saveBank(updated)
                    navigate(.bank(BankBrand.displayName(for: updated.name)))
                }
            }
        }
        .sheet(item: $library.cardImportIssue) { issue in
            CardImportHelp(issue: issue) {
                library.cardImportIssue = nil
                Task { await library.importCards() }
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("好", role: .cancel) { library.error = nil }
        } message: { Text(library.error ?? "") }
        .alert("精简这条提醒？", isPresented: $confirmationShown, presenting: confirm) { benefit in
            Button("精简提醒") { Task { await library.simplify(benefit) } }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("完整备注保存在 LookUp Cards。Apple 提醒事项会显示简短标题和 App 链接，原定日期、循环和提醒时间照常执行。")
        }
        .alert("批量精简带备注的待办？", isPresented: $batchPrompt) {
            Button("精简待办") { Task { await library.simplifyAll() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("完整文字和原题目保存在本机。Apple 提醒事项显示摘要和详情链接。每条权益都可以把原备注写回去。")
        }
        .alert("删除这条权益提醒？", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { benefit in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task {
                    do {
                        try await library.deleteBenefit(benefit)
                        if selectedBenefit == benefit.id { selectedBenefit = nil }
                    } catch { library.error = error.localizedDescription }
                }
            }
        } message: { benefit in
            Text(deletionDescription(benefit))
        }
        .onChange(of: library.deepLink) { _, id in
            guard let id else { return }
            if let month = SpendMonth.fromReview(id) {
                spendMonth = month
                navigate(.spending)
            } else if let found = benefits.first(where: { $0.id == id }) {
                navigate(found.isCompleted ? .history : .benefits)
                if !found.isCompleted && found.sourceUnavailable == true { reminderFilter = .missing }
                selectedBenefit = id
            } else {
                library.error = "本机没有这条权益记录。"
            }
            library.deepLink = nil
        }
        .onChange(of: selectedCard) { _, _ in revealedNumber = nil }
        .onChange(of: sheet?.id) { _, _ in revealedNumber = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in revealedNumber = nil }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Art.graphite)
                    .frame(width: 39, height: 39)
                    .background(Art.coral, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("LookUp Cards").font(.system(size: 17, weight: .bold)).lineLimit(1)
                    Text("卡片 · 里程 · 征信").font(.system(size: 11)).foregroundStyle(Art.muted)
                }
            }
            .padding(.horizontal, 17).padding(.top, 21).padding(.bottom, 23)

            nav(.overview, icon: "rectangle.grid.2x2", count: upcoming.count)
            nav(.cards, icon: "creditcard", count: cards.count)
            nav(.spending, icon: "chart.bar.xaxis")
            nav(.creditReport, icon: "person.text.rectangle")
            nav(WorkspacePage.mileageHubDefault, title: "里程测算", icon: "airplane")
            if !banks.isEmpty {
                Rectangle().fill(Art.stroke).frame(height: 1)
                    .padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 13)
                Text("银行").font(.system(size: 11, weight: .semibold)).foregroundStyle(Art.muted)
                    .padding(.horizontal, 20).padding(.bottom, 6)
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(banks, id: \.self) { bank in
                            nav(.bank(bank), icon: "building.columns")
                        }
                    }
                }.scrollIndicators(.hidden)
            } else { Spacer() }
            if let notice = library.notice {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: notice.warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .accessibilityHidden(true)
                    Text(notice.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { library.notice = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                            .frame(width: 16, height: 16).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("关闭提示")
                }
                .font(.caption)
                .foregroundStyle(notice.warning ? Art.warmInk : Art.jade)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(notice.warning ? Art.wash : Art.jade.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .task(id: notice.id) {
                    guard !notice.warning else { return }
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled && notice.id == library.notice?.id { library.notice = nil }
                }
            }
            if library.canUseNAS {
                Rectangle().fill(Art.stroke).frame(height: 1).padding(.horizontal, 15)
                if library.reminderState != .inactive {
                    reminderSyncButton
                    Rectangle().fill(Art.stroke).frame(height: 1).padding(.leading, 53).padding(.trailing, 15)
                }
                NASSidebarButton(sync: library.nasSync)
            } else {
                Label(library.previewMode ? "示例数据" : "本机档案不可用", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(Art.muted).padding(14)
            }
        }
        .frame(width: 201)
        .background(Art.sidebar)
    }

    private func isSidebarSelected(_ destination: WorkspacePage) -> Bool {
        switch destination {
        case .overview: return [.overview, .benefits, .history].contains(page)
        case .mileage, .mileageCompare: return [.mileage, .mileageCompare].contains(page)
        default: return page == destination
        }
    }

    private var hubScrollIdentity: String {
        switch page {
        case .overview, .benefits, .history: return "hub-benefits"
        case .mileage, .mileageCompare: return "hub-mileage"
        case .cards: return "page-cards"
        case .spending: return "page-spending"
        case .creditReport: return "page-credit"
        case .bank(let bank): return "page-bank-\(bank)"
        }
    }

    private func nav(_ destination: WorkspacePage, title: String? = nil, icon: String, count: Int? = nil) -> some View {
        let selected = isSidebarSelected(destination) && !showingSearch
        return Button { navigate(destination) } label: {
            HStack(spacing: 9) {
                Group {
                    if case .bank(let bank) = destination {
                        BankMark(bank: bank, size: 23)
                    } else {
                        Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 23)
                    }
                }
                Text(title ?? destination.title).lineLimit(1)
                Spacer()
                if let count, count > 0 {
                    Text(count.formatted()).monospacedDigit().font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(selected ? Art.warmInk : Art.muted)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(selected ? Art.surface.opacity(0.5) : Art.coolWash, in: Capsule())
                }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? Art.warmInk : Art.ink)
            .frame(height: 38)
            .padding(.horizontal, 9)
            .background(selected ? Art.wash : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 10)
        .accessibilityValue(selected ? "当前页面" : "")
    }

    private var reminderSyncButton: some View {
        let state = library.reminderState
        let counts = "\(library.data.activeImported) 条待办、\(library.data.completeImported) 条已完成"
        return Button {
            Task { await library.importReminders() }
        } label: {
            SidebarSyncRow(title: "Apple 提醒事项", subtitle: state.summary,
                           icon: state.needsAttention ? "exclamationmark.triangle" : "checklist",
                           actionIcon: "arrow.clockwise", warning: state.needsAttention, cool: true)
        }
        .buttonStyle(.plain)
        .disabled(library.busy)
        .accessibilityLabel("同步 Apple 提醒事项")
        .accessibilityValue(state.summary)
        .help(state.needsAttention ? state.help : "\(state.help)\n上次读取 \(counts)")
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 12)
            if library.busy { ProgressView().controlSize(.small).accessibilityLabel("正在同步") }
            HStack(spacing: 8) {
                Button("搜索", systemImage: "magnifyingglass") { searchFocused = true }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Art.muted)
                    .keyboardShortcut("f", modifiers: .command).help("搜索 · ⌘F")
                TextField("搜索卡片或权益", text: $search)
                    .help("可组合银行简称、卡名、尾号或权益，例如「建行 年费」")
                    .textFieldStyle(.plain).frame(minWidth: 126, idealWidth: 166, maxWidth: 196)
                    .focused($searchFocused)
                    .onExitCommand { search = ""; searchFocused = false }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(Art.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Art.stroke, lineWidth: 1).allowsHitTesting(false) }
            Menu {
                Button("导入 Credit Card 提醒", systemImage: "bell.badge") { Task { await library.importReminders() } }
                    .disabled(library.previewMode)
                Button("从 1Password 导入卡片", systemImage: "key") { Task { await library.importCards() } }
                    .disabled(library.previewMode)
                Button("检查 1Password 连接", systemImage: "stethoscope") { Task { await library.checkCardConnection() } }
                    .disabled(library.previewMode)
                Divider()
                Button("批量编辑资料…", systemImage: "document.on.document") { sheet = .agentBatch }
                if upcoming.contains(where: { !$0.isCondensed && $0.source?.notes.isEmpty == false }) {
                    Divider()
                    Button("批量精简待办备注…", systemImage: "text.alignleft") { batchPrompt = true }
                }
                if let date = library.data.lastImport {
                    Text("上次读取 " + Dates.label(date, time: true))
                }
            } label: { Label("导入", systemImage: "arrow.trianglehead.clockwise").foregroundStyle(Art.ink) }
            .menuStyle(.borderlessButton).tint(Art.ink)
            .fixedSize()
            .foregroundStyle(Art.ink)
            .padding(.horizontal, 12).padding(.vertical, 5.5)
            .background(Art.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Art.stroke).allowsHitTesting(false) }
            .disabled(library.busy)
            Menu {
                cardCreationOptions(bank: currentBank)
                Divider()
                Button("添加权益或提醒", systemImage: "bell") { newBenefit() }
                Button("添加银行", systemImage: "building.columns") { sheet = .bank(BankProfile()) }
            } label: { Label("新建", systemImage: "plus").foregroundStyle(Art.ink) }
            .fixedSize().menuStyle(.borderlessButton).tint(Art.ink).foregroundStyle(Art.ink)
            .padding(.horizontal, 12).padding(.vertical, 5.5)
            .background(Art.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Art.stroke).allowsHitTesting(false) }
            .disabled(library.busy)
        }
        .padding(.horizontal, 19).frame(height: 52).background(Art.sidebar)
    }

    private var currentBank: String {
        if case .bank(let bank) = page { return bank }
        return ""
    }

    @ViewBuilder private var mainContent: some View {
        if showingSearch {
            searchResults
        } else {
            switch page {
            case .overview, .benefits, .history: benefitsHub
            case .cards: cardPage
            case .spending: SpendingView(month: $spendMonth, cardID: $spendCardID)
            case .mileage, .mileageCompare: mileageHub
            case .creditReport: CreditReportView(directory: library.creditStorageDirectory, previewMode: library.previewMode)
            case .bank(let bank): bankPage(bank)
            }
        }
    }

    private func bankPage(_ bank: String) -> some View {
        let bankCards = cards.filter { BankBrand.displayName(for: $0.bank) == bank }
        let bankBenefits = upcoming.filter { BankBrand.displayName(for: $0.bank) == bank }
        let profile = library.data.bankProfiles?.first { $0.name == bank }
        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                BankMark(bank: bank, size: 54)
                header(bank, detail: "\(bankCards.count) 张卡片 · \(bankBenefits.count) 条待办")
                Spacer(minLength: 4)
                Button("银行资料", systemImage: "pencil") { sheet = .bank(profile ?? BankProfile(name: bank)) }
                    .buttonStyle(StudioActionButtonStyle())
                Menu {
                    cardCreationOptions(bank: bank)
                } label: {
                    Label("添加卡片", systemImage: "plus").foregroundStyle(Art.ink)
                }
                .menuStyle(.borderlessButton).tint(Art.ink).fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 5.5)
                .background(Art.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Art.stroke).allowsHitTesting(false) }
                .disabled(library.busy)
            }
            if let profile, profile.website != nil || !profile.notes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if let website = profile.website { Link("打开银行官网", destination: website) }
                    if !profile.notes.isEmpty { BenefitRuleText(text: profile.notes) }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 13))
            }
            if !bankCards.isEmpty { cardGrid(bankCards) }
            sectionTitle("权益与提醒")
            rows(bankBenefits, empty: "这个银行没有待办")
        }
    }

    private var benefitsSegmentIndex: Binding<Int> {
        Binding(
            get: {
                switch page {
                case .benefits: return 1
                case .history: return 2
                default: return 0
                }
            },
            set: { index in
                let target: WorkspacePage = index == 1 ? .benefits : (index == 2 ? .history : .overview)
                if page != target { page = target }
            }
        )
    }

    private var benefitsHub: some View {
        let tab = benefitsSegmentIndex.wrappedValue
        let detail: String = switch tab {
        case 1: "待办与提醒同步 · 点选条目在右侧查看或编辑"
        case 2: "已完成的权益与提醒历史记录"
        default: Date.now.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).year().month().day().weekday(.wide))
        }
        return VStack(alignment: .leading, spacing: 18) {
            header("权益总览", detail: detail)
            HStack(spacing: 10) {
                GlassSegments("权益视图", selection: benefitsSegmentIndex,
                              options: [(0, "概览"), (1, "待办提醒"), (2, "已完成")])
                Spacer(minLength: 8)
                Button("添加权益或提醒", systemImage: "plus") { newBenefit() }
                    .buttonStyle(StudioActionButtonStyle()).controlSize(.small).fixedSize().disabled(library.busy)
            }
            switch tab {
            case 1: benefitPageBody(completed: false)
            case 2: benefitPageBody(completed: true)
            default: overviewBody
            }
        }
    }

    private var mileageSegmentIndex: Binding<Int> {
        Binding(
            get: { page == .mileageCompare ? 1 : 0 },
            set: { page = ($0 == 1 ? .mileageCompare : .mileage) }
        )
    }

    private var mileageHub: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("里程测算").font(.system(size: 31, weight: .bold)).tracking(-0.6)
                    .accessibilityAddTraits(.isHeader)
                Text("按年测算卡片组合回本，或快速对比正价现金买票与里程换票。")
                    .font(.system(size: 13)).foregroundStyle(Art.muted)
            }
            GlassSegments("里程视图", selection: mileageSegmentIndex,
                          options: [(1, "里程对比"), (0, "里程回本")])
            if mileageSegmentIndex.wrappedValue == 1 {
                MileageCompareView(embedded: true)
            } else {
                MileageComparisonView(embedded: true)
            }
        }
    }

    private var overviewBody: some View {
        VStack(alignment: .leading, spacing: 19) {
            if benefits.isEmpty && cards.isEmpty {
                onboarding
            } else {
                if let next = upcoming.first {
                    hero(next)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                    metric("近 7 天", value: comingWeek.count, icon: "calendar") {
                        navigate(.benefits)
                        reminderFilter = .week
                    }
                    let firstOccurrences = agenda.seriesByFirstID
                    metric("持续循环", value: upcoming.count {
                        !$0.schedule.repeatRules.isEmpty || firstOccurrences[$0.id] != nil
                    }, icon: "repeat") {
                        navigate(.benefits)
                        reminderFilter = .repeating
                    }
                    metric("信用卡", value: cards.filter { $0.kind == .credit }.count, icon: "creditcard") {
                        navigate(.cards)
                        cardFilter = .credit
                    }
                    let monthly = SpendCatalog(library: library.data, month: .current).goals
                        .filter { !$0.carryover && !$0.meters.isEmpty }
                    metric("本月达标", value: monthly.filter(\.ready).count, icon: "chart.bar.xaxis") {
                        navigate(.spending)
                        spendMonth = .current
                        spendCardID = nil
                    }
                }
                HStack {
                    sectionTitle("待办提醒")
                    Spacer()
                    Button { navigate(.benefits) } label: {
                        HStack(spacing: 5) {
                            Text("查看全部")
                            Image(systemName: "arrow.right").font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(Art.warmInk)
                }
                .padding(.top, 3)
                rows(Array(upcoming.prefix(12)), empty: "当前没有待办提醒")
            }
        }
    }

    private var onboarding: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "rectangle.stack.badge.plus")
                .font(.system(size: 32, weight: .medium)).foregroundStyle(Art.warmInk)
            VStack(alignment: .leading, spacing: 7) {
                Text("把卡片和权益放在一起").font(.system(size: 26, weight: .bold))
                Text("读取 Apple 提醒事项中的 Credit Card 清单，保留日期、重复和备注。也可以从 1Password 导入，或手动添加卡片。")
                    .font(.callout).foregroundStyle(Art.muted).lineSpacing(4)
            }
            HStack {
                Button("导入 Credit Card 提醒") { Task { await library.importReminders() } }
                    .buttonStyle(StudioActionButtonStyle(prominent: true))
                Button("从 1Password 导入卡片") { Task { await library.importCards() } }.buttonStyle(.bordered)
                Menu("手动添加") { cardCreationOptions() }
            }
            .disabled(library.busy)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(26).modifier(Panel())
    }

    private func header(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 31, weight: .bold)).tracking(-0.6)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13)).foregroundStyle(Art.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func hero(_ benefit: Benefit) -> some View {
        Button { select(benefit) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "bell").font(.system(size: 11, weight: .semibold))
                    Text("下一项提醒").font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.11), in: Circle())
                }
                .foregroundStyle(Art.color(0xFFC6AC, 0xFFC6AC))
                HStack(spacing: 7) {
                    benefitMarks(benefit, bankSize: 38, categorySize: 32)
                    Text(taskTitle(benefit))
                        .font(.system(size: 20, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.leading, 3)
                }
                Label(benefit.schedule.dateLabel, systemImage: "calendar")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.87))
            }
            .padding(.horizontal, 18).padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background {
                let shape = RoundedRectangle(cornerRadius: 21)
                ZStack {
                    shape.fill(LinearGradient(colors: [Art.color(0x272B3E, 0x272B3E), Art.color(0x453847, 0x453847)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    CardContours(tint: Art.coral).clipShape(shape)
                    shape.strokeBorder(.white.opacity(0.10), lineWidth: 1)
                }
            }
        }.buttonStyle(.plain)
            .accessibilityLabel("下一项提醒，\(benefit.title)，\(benefit.schedule.dateLabel)")
    }

    private func metric(_ label: String, value: Int, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(Art.warmInk)
                    .frame(width: 34, height: 34).background(Art.wash, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(value.formatted()).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Art.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Art.muted)
                    .accessibilityHidden(true)
            }
            .padding(11).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 14))
        }.buttonStyle(.plain).frame(maxWidth: .infinity)
    }

    private var cardPage: some View {
        let kind = cardFilter.kind
        let shown = kind.map { type in cards.filter { $0.kind == type } } ?? cards
        return VStack(alignment: .leading, spacing: 19) {
            header("我的卡片", detail: "\(shown.count) 张\(kind?.title ?? "卡片")")
            HStack {
                GlassSegments("卡片类型", selection: $cardFilter,
                              options: CardFilter.allCases.map { ($0, $0.rawValue) })
                Spacer(minLength: 8)
                cardCreationMenu(for: kind)
                    .disabled(library.busy)
            }
            .onChange(of: cardFilter) { _, filter in
                if let type = filter.kind, cards.first(where: { $0.id == selectedCard })?.kind != type {
                    selectedCard = nil
                }
            }
            if shown.isEmpty {
                empty("还没有\(kind?.title ?? "卡片")", icon: kind?.icon ?? "creditcard") {
                    Button("从 1Password 导入卡片") { Task { await library.importCards() } }
                        .disabled(library.busy || library.previewMode)
                }
            } else { cardGrid(shown) }
        }
    }

    @ViewBuilder private func cardCreationMenu(for kind: CardKind?) -> some View {
        if let kind {
            Button("添加\(kind.title)", systemImage: "plus") { newCard(kind) }
                .buttonStyle(StudioActionButtonStyle())
        } else {
            Menu {
                cardCreationOptions()
            } label: {
                Label("添加卡片", systemImage: "plus").foregroundStyle(Art.ink)
            }
            .menuStyle(.borderlessButton).tint(Art.ink).fixedSize()
            .padding(.horizontal, 12).padding(.vertical, 5.5)
            .background(Art.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Art.stroke).allowsHitTesting(false) }
        }
    }

    private func cardCreationOptions(bank: String = "") -> some View {
        ForEach(CardKind.allCases, id: \.self) { kind in
            Button("添加\(kind.title)", systemImage: kind.icon) { newCard(kind, bank: bank) }
        }
    }

    private func newCard(_ kind: CardKind, bank: String = "") {
        sheet = .card(Card(bank: bank, type: kind))
    }

    private func cardGrid(_ cards: [Card]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 213, maximum: 370), spacing: 14)], alignment: .leading, spacing: 14) {
            ForEach(cards.sorted { ($0.bank + $0.name) < ($1.bank + $1.name) }) { card in
                Button {
                    selectedBenefit = nil
                    selectedCard = card.id
                } label: {
                    CardFace(card: card, selected: selectedCard == card.id)
                }.buttonStyle(.plain)
            }
        }
    }

    private func benefitPageBody(completed: Bool) -> some View {
        let showingMissing = !completed && reminderFilter == .missing
        let all = completed ? benefits.filter(\.isCompleted).sorted {
            ($0.source?.completionDate ?? $0.schedule.date ?? .distantPast) > ($1.source?.completionDate ?? $1.schedule.date ?? .distantPast)
        } : (showingMissing ? agenda.missingSources : upcoming)
        let filtered: [Benefit]
        if completed || showingMissing || reminderFilter == .all { filtered = all }
        else if reminderFilter == .week { filtered = comingWeek }
        else if reminderFilter == .renewal { filtered = all.filter { $0.renewal?.status == .provisional } }
        else {
            let firstOccurrences = agenda.seriesByFirstID
            filtered = all.filter { !$0.schedule.repeatRules.isEmpty || firstOccurrences[$0.id] != nil }
        }
        let shown = category.map { kind in filtered.filter { $0.category == kind } } ?? filtered
        return VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 8) {
                Text("\(shown.count) 条\(completed || showingMissing ? "记录" : "待办")")
                    .font(.caption).foregroundStyle(Art.muted)
                Spacer()
            }
            HStack {
                if !completed {
                    let filters = ReminderFilter.allCases.filter { $0 != .missing || showingMissing || !agenda.missingSources.isEmpty }
                    ViewThatFits(in: .horizontal) {
                        GlassSegments("提醒筛选", selection: $reminderFilter,
                                      options: filters.map { ($0, $0.rawValue) })
                        Picker("提醒筛选", selection: $reminderFilter) {
                            ForEach(filters, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().pickerStyle(.menu).fixedSize()
                    }
                }
                Spacer(minLength: 8)
                Picker("权益类型", selection: $category) {
                    Text("全部类型").tag(nil as BenefitKind?)
                    ForEach(BenefitKind.allCases) { kind in
                        Label(kind.rawValue, systemImage: kind.icon).tag(Optional(kind))
                    }
                }.labelsHidden().pickerStyle(.menu).fixedSize()
            }
            if shown.isEmpty, !all.isEmpty {
                empty("当前筛选下没有提醒", icon: "line.3.horizontal.decrease.circle") {
                    Button("清除筛选") {
                        reminderFilter = .all
                        category = nil
                    }
                }
            } else {
                rows(shown, empty: completed ? "暂无已完成事项" : (showingMissing ? "暂无缺失的原提醒" : "暂无待办提醒"))
            }
        }
    }

    private var searchResults: some View {
        let results = library.searchIndex.results(for: search)
        let found = results.cards
        let hits = results.benefits.sorted {
            if ($0.sourceUnavailable == true) != ($1.sourceUnavailable == true) { return $0.sourceUnavailable != true }
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            return dueFirst($0, $1)
        }
        return VStack(alignment: .leading, spacing: 18) {
            header("搜索结果", detail: "\(hits.count) 条权益 · \(found.count) 张卡片")
            if !found.isEmpty {
                sectionTitle("卡片")
                cardGrid(found)
            }
            if !hits.isEmpty {
                sectionTitle("权益与提醒")
                rows(hits, empty: "暂无匹配权益")
            }
            if hits.isEmpty && found.isEmpty {
                empty("没有找到匹配的卡片或权益", icon: "magnifyingglass") {
                    Button("清除搜索") { search = ""; searchFocused = true }
                }
            }
        }
    }

    @ViewBuilder private func rows(_ benefits: [Benefit], empty message: String) -> some View {
        if benefits.isEmpty {
            empty(message, icon: "bell") { EmptyView() }
        } else {
            let firstOccurrences = agenda.seriesByFirstID
            LazyVStack(spacing: 0) {
                ForEach(benefits) { benefit in
                    let series = firstOccurrences[benefit.id]
                    let repetition = series?.continuation.schedule ?? benefit.schedule
                    let isSelected = selectedBenefit == benefit.id
                        || series.map { selectedBenefit == $0.continuation.id } == true
                    Button { select(benefit) } label: {
                        HStack(spacing: 11) {
                            benefitMarks(benefit, bankSize: 32, categorySize: 27)
                            Text(taskTitle(benefit))
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 6)
                            if benefit.isCompleted {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Art.jade)
                            } else if benefit.sourceUnavailable == true {
                                Label("原提醒缺失", systemImage: "link.badge.plus")
                                    .font(.caption).foregroundStyle(Art.muted).fixedSize()
                            } else {
                                if benefit.renewal?.status == .provisional {
                                    Image(systemName: "calendar.badge.clock").foregroundStyle(Art.warmInk)
                                        .help("按 2027 续期暂排")
                                }
                                if !repetition.repeatRules.isEmpty {
                                    Image(systemName: "repeat").font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Art.muted).help(repetition.repeatLabel)
                                }
                                dueBadge(benefit.schedule)
                            }
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Art.muted)
                        }
                        .padding(.horizontal, 13).padding(.vertical, 9).contentShape(Rectangle())
                        .background(isSelected ? Art.wash.opacity(0.45) : .clear)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel([benefit.title, BankBrand.displayName(for: benefit.bank),
                                         benefit.category.rawValue,
                                         benefit.isCompleted ? "已完成" : (benefit.sourceUnavailable == true ? "原提醒缺失" : benefit.schedule.dateLabel),
                                         repetition.repeatRules.isEmpty ? "" : repetition.repeatLabel]
                        .filter { !$0.isEmpty }.joined(separator: "，"))
                    .contextMenu {
                        deleteButton(benefit, label: series == nil ? "删除…" : "删除本次…")
                        if let series {
                            deleteButton(series.continuation, label: "删除后续循环…")
                        }
                    }
                    if benefit.id != benefits.last?.id {
                        Rectangle().fill(Art.stroke).frame(height: 1).padding(.leading, 86).padding(.trailing, 13)
                    }
                }
            }.modifier(Panel(radius: 15)).clipShape(RoundedRectangle(cornerRadius: 15))
        }
    }

    private func taskTitle(_ benefit: Benefit) -> String {
        let pieces = benefit.title.split(separator: "｜", maxSplits: 1)
        guard pieces.count == 2,
              BankBrand.displayName(for: String(pieces[0])) == BankBrand.displayName(for: benefit.bank) else {
            return benefit.title
        }
        return pieces[1].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func deleteButton(_ benefit: Benefit, label: String) -> some View {
        Button(label, systemImage: "trash", role: .destructive) { pendingDeletion = benefit }
            .disabled(library.busy)
    }

    private func deletionDescription(_ benefit: Benefit) -> String {
        var lines = ["「\(benefit.title)」", benefit.schedule.dateLabel]
        if benefit.reminderID != nil && benefit.sourceUnavailable != true {
            let repeats = benefit.source?.recurrence.isEmpty == false
            lines.append(repeats
                ? "Apple 提醒事项也会删除这条重复提醒及其后续提醒。"
                : "Apple 提醒事项也会删除这条提醒。")
        } else {
            lines.append("将从 LookUp Cards 中移除这条记录。")
        }
        if let month = SpendMonth.fromReview(benefit.id) {
            lines.append("\(month.label)的核对提醒将停止生成。")
        }
        return lines.joined(separator: "\n")
    }

    private func dueBadge(_ schedule: Schedule) -> some View {
        let date = schedule.date
        let urgent = date.map { $0 < (Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: .now)) ?? .now) } ?? false
        return Text(Dates.badge(date))
            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .foregroundStyle(urgent ? Art.warmInk : Art.muted)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(urgent ? Art.wash : Art.coolWash, in: Capsule())
            .fixedSize()
            .help(schedule.dateLabel)
    }

    private func benefitMarks(_ benefit: Benefit, bankSize: CGFloat, categorySize: CGFloat) -> some View {
        HStack(spacing: 5) {
            BankMark(bank: benefit.bank, size: bankSize)
                .help(benefit.bank.isEmpty ? "未指定银行" : BankBrand.displayName(for: benefit.bank))
            categoryMark(benefit.category, size: categorySize)
        }
    }

    private func categoryMark(_ category: BenefitKind, size: CGFloat) -> some View {
        let palette: (ink: Color, fill: Color)
        switch category {
        case .annualFee, .points, .offer: palette = (Art.warmInk, Art.wash)
        case .repayment, .travel: palette = (Art.jade, Art.color(0xDDEFEA, 0x2D4545))
        default: palette = (Art.lavender, Art.coolWash)
        }
        return Image(systemName: category.icon).font(.system(size: size * 0.43, weight: .semibold))
            .foregroundStyle(palette.ink).frame(width: size, height: size)
            .background(palette.fill, in: RoundedRectangle(cornerRadius: size * 0.28))
            .help(category.rawValue)
            .accessibilityHidden(true)
    }

    private func empty<Actions: View>(_ title: String, icon: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Art.muted)
            HStack { actions() }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }

    private func navigate(_ destination: WorkspacePage) {
        page = destination
        search = ""
        searchFocused = false
        category = nil
        reminderFilter = .all
        selectedBenefit = nil
        selectedCard = nil
    }

    private func select(_ benefit: Benefit) {
        selectedCard = nil
        selectedBenefit = benefit.id
    }

    private func showCard(_ card: Card) {
        navigate(.cards)
        if let kind = cardFilter.kind, kind != card.kind { cardFilter = .all }
        selectedCard = card.id
    }

    private func newBenefit(card: Card? = nil) {
        sheet = .benefit(Benefit(cardID: card?.id, bank: card?.bank ?? currentBank))
    }
}

private struct CardImportHelp: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let issue: CardImport.ImportError
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("1Password 导入", systemImage: "key.horizontal")
                .font(.system(size: 20, weight: .semibold))
            Text(issue.errorDescription ?? "").font(.body)
                .fixedSize(horizontal: false, vertical: true)

            if issue.offerPrivacySettings {
                Text("如果 CLI 集成已经开启，在「隐私与安全性 → 文件与文件夹」里检查 LookUp Cards 是否允许访问 1Password 共享的数据。")
                    .font(.callout).foregroundStyle(Art.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("打开文件与文件夹设置", systemImage: "gear") {
                    openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                }
            }

            HStack(spacing: 10) {
                Link("官方排查说明", destination: URL(string: "https://www.1password.dev/cli/app-integration#troubleshooting")!)
                    .font(.callout)
                Spacer(minLength: 8)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("重试导入", action: retry).buttonStyle(StudioActionButtonStyle(prominent: true))
            }
            .padding(.top, 6)
        }
        .padding(22)
        .frame(width: 440)
        .foregroundStyle(Art.ink)
        .background(Art.sidebar)
    }
}

extension Dashboard {
    fileprivate func benefitInspector(_ benefit: Benefit) -> some View {
        let series = agenda.seriesByFirstID[benefit.id]
        return VStack(spacing: 0) {
            inspectorBar("权益详情") { selectedBenefit = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    HStack(spacing: 9) {
                        benefitMarks(benefit, bankSize: 39, categorySize: 32)
                        if !benefit.bank.isEmpty {
                            Text(BankBrand.displayName(for: benefit.bank))
                                .font(.callout.weight(.medium)).foregroundStyle(Art.muted).lineLimit(1)
                        }
                        Spacer()
                        if benefit.isCompleted {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Art.jade).accessibilityLabel("已完成")
                        }
                    }
                    Text(taskTitle(benefit)).font(.system(size: 23, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if let card = cards.first(where: { $0.id == benefit.cardID }) {
                        Button {
                            showCard(card)
                        } label: {
                            Label(card.name, systemImage: card.kind.icon)
                        }.buttonStyle(.plain).foregroundStyle(Art.warmInk)
                    }
                    VStack(alignment: .leading, spacing: 11) {
                        detailLine("提醒时间", value: benefit.schedule.dateLabel, icon: "calendar")
                        if let series {
                            let later = series.continuation.schedule
                            let firsts = series.firstOccurrences > 1 ? "前 \(series.firstOccurrences) 期待办逐次提醒 · " : ""
                            detailLine("后续循环", value: firsts + "\(later.dateLabel) 起 · \(later.repeatLabel)", icon: "repeat")
                            Button("编辑后续循环", systemImage: "pencil.line") { sheet = .benefit(series.continuation) }
                                .buttonStyle(.borderless)
                        } else {
                            detailLine("重复规则", value: benefit.schedule.repeatLabel, icon: "repeat")
                        }
                        if let completed = benefit.source?.completionDate, benefit.isCompleted {
                            detailLine("完成时间", value: Dates.label(completed, time: true), icon: "checkmark")
                        }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 13))
                    if let target = benefit.target, target > 0 {
                        let progress = benefit.progress ?? 0
                        VStack(alignment: .leading, spacing: 8) {
                            Text("达标进度").font(.headline)
                            ProgressView(value: min(max(progress, 0), target), total: target)
                            Text("\(progress.formatted()) / \(target.formatted()) \(benefit.progressUnit)")
                                .font(.caption.monospacedDigit()).foregroundStyle(Art.muted)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 13))
                    }
                    if !benefit.details.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("权益细则", systemImage: "list.bullet.rectangle").font(.headline)
                                Spacer()
                                if !library.previewMode {
                                    let linked = library.data.benefitNoteLinks?[benefit.source?.linkedBenefitID ?? benefit.id] != nil
                                    Button(linked ? "同步到备忘录" : "写入银行备忘录", systemImage: "note.text") {
                                        library.exportBenefitNote(benefit)
                                    }.buttonStyle(.borderless).disabled(library.writingBenefitNote)
                                }
                            }
                            Divider()
                            BenefitRuleText(text: benefit.details)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 13))
                    }
                    if let review = benefit.renewal {
                        renewalPanel(review)
                    }
                    if let url = benefit.source?.url, ["http", "https"].contains(url.scheme ?? "") {
                        Link("打开原提醒链接", destination: url)
                    }
                }
                .padding(17)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Button(series == nil ? "编辑" : "编辑本次", systemImage: "pencil") { sheet = .benefit(benefit) }
                    deleteButton(benefit, label: series == nil ? "删除…" : "删除本次…")
                    Spacer()
                    Button(benefit.isCompleted ? "重新打开" : "标记完成",
                           systemImage: benefit.isCompleted ? "arrow.uturn.backward" : "checkmark") {
                        Task { await library.mark(benefit) }
                    }.disabled(benefit.sourceUnavailable == true)
                }
                if benefit.sourceUnavailable == true {
                    Label("Apple 提醒事项中找不到这一期", systemImage: "link.badge.plus")
                        .foregroundStyle(Art.muted)
                } else if benefit.source != nil {
                    let state = library.reminderState
                    Label(state.needsAttention ? "Apple 提醒事项 · \(state.summary)" :
                          (state == .waiting || state == .inactive ? "正在核对 Apple 提醒事项" : "完成状态与 Apple 提醒事项联动"),
                          systemImage: state.needsAttention ? "exclamationmark.triangle" : "arrow.triangle.2.circlepath")
                        .font(.caption).foregroundStyle(state.needsAttention ? Art.warmInk : Art.muted)
                        .help(state.help)
                }
                if benefit.source != nil && benefit.sourceUnavailable != true && !benefit.isCompleted && !library.previewMode {
                    if benefit.isCondensed {
                        Button("把完整备注写回提醒事项", systemImage: "arrow.uturn.backward") {
                            Task { await library.undoSimplify(benefit) }
                        }.buttonStyle(.plain).foregroundStyle(Art.warmInk)
                    } else {
                        Button("精简 Apple 提醒事项", systemImage: "text.alignleft") {
                            confirm = benefit
                            confirmationShown = true
                        }.buttonStyle(.plain).foregroundStyle(Art.warmInk)
                    }
                }
            }
            .font(.callout).padding(13).disabled(library.busy)
        }
        .background(Art.sidebar)
    }

    private func renewalPanel(_ review: RenewalReview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(String(review.year)) 续期核对").font(.headline)
                Spacer(minLength: 4)
                Text(review.status.label).font(.caption.weight(.semibold))
                    .foregroundStyle(review.status == .provisional ? Art.warmInk : Art.muted)
            }
            BenefitRuleText(text: review.summary)
            ForEach(review.sources, id: \.self) { url in
                Link(destination: url) {
                    Label(url.host ?? "活动规则", systemImage: "arrow.up.right.square").font(.caption)
                }.help(url.absoluteString)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 13))
    }

    fileprivate func cardInspector(_ card: Card) -> some View {
        VStack(spacing: 0) {
            inspectorBar("卡片详情") { selectedCard = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    cardDetailsHeader(card)
                    if card.limit != nil || !card.expiry.isEmpty || !card.annualFee.isEmpty {
                        VStack(spacing: 11) {
                            if let limit = card.limit {
                                detailLine(card.kind.limitTitle, value: limit, icon: "gauge")
                            }
                            if !card.expiry.isEmpty {
                                detailLine("有效期", value: card.expiry, icon: "calendar")
                            }
                            if !card.annualFee.isEmpty {
                                detailLine("年费", value: card.annualFee, icon: "yuansign.circle")
                            }
                        }.padding(13).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel(radius: 13))
                    }

                    let linked = upcoming.filter { $0.cardID == card.id }
                    HStack {
                        Text("卡片权益").font(.headline)
                        Spacer()
                        Button("添加", systemImage: "plus") { newBenefit(card: card) }
                            .buttonStyle(StudioActionButtonStyle()).controlSize(.small)
                    }
                    if linked.isEmpty {
                        Text("这张卡暂无待办权益").foregroundStyle(Art.muted).font(.callout)
                    } else {
                        ForEach(linked) { benefit in
                            Button { select(benefit) } label: {
                                HStack(spacing: 8) {
                                    benefitMarks(benefit, bankSize: 24, categorySize: 21)
                                    Text(taskTitle(benefit)).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Art.muted)
                                }
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .padding(16)
            }
            Divider()
            HStack {
                Button("编辑卡片", systemImage: "pencil") { sheet = .card(card) }
                Spacer()
                if card.kind == .credit {
                    Button("消费进度", systemImage: "chart.bar.xaxis") {
                        navigate(.spending)
                        spendCardID = card.id
                    }
                }
            }.padding(13)
        }
        .background(Art.sidebar)
    }

    private func cardDetailsHeader(_ card: Card) -> some View {
        let masked = card.lastFour.isEmpty ? "未记录卡号" : "••••  ••••  ••••  " + card.lastFour
        let visible = revealedNumber ?? masked
        let custom = card.customArtwork.flatMap(NSImage.init(data:))
        let artwork = custom == nil ? CardArtwork.matching(card) : nil
        let sourceURL = custom != nil && card.customArtworkSource == .cardentify ? CardArtwork.sourceURL : artwork?.catalogLink
        return VStack(alignment: .leading, spacing: 12) {
            if let custom {
                Image(nsImage: custom).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .frame(maxWidth: .infinity, maxHeight: 174)
                    .accessibilityLabel(card.customArtworkSource == .cardentify ? "Cardentify 卡面" : "自定义卡面")
            } else if let artwork, artwork.image != nil {
                CardArtworkImage(artwork: artwork)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .frame(maxWidth: .infinity, maxHeight: 174)
            } else {
                CardNetworkBadge(card: card, expanded: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: 166)
                    .modifier(Panel(radius: 13))
            }
            HStack(spacing: 9) {
                BankMark(bank: card.bank, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.name).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                    Text(BankBrand.displayName(for: card.bank))
                        .font(.caption).foregroundStyle(Art.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let sourceURL {
                    Link(destination: sourceURL) {
                        Image(systemName: "arrow.up.right.square").font(.callout)
                    }
                    .accessibilityLabel("卡面来源 Cardentify")
                    .help(artwork.map { "Cardentify · \($0.source)" } ?? "打开 Cardentify 官网")
                }
            }
            HStack(spacing: 7) {
                Text(visible).font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.78)
                Spacer()
                revealCardNumber(card)
            }.foregroundStyle(Art.muted)
        }
    }

    @ViewBuilder private func revealCardNumber(_ card: Card) -> some View {
        if !card.lastFour.isEmpty && card.tailOnly != true {
            Button {
                if revealedNumber != nil { revealedNumber = nil; return }
                do {
                    guard let number = try library.number(for: card) else {
                        library.error = "钥匙串中没有这张卡的完整卡号。"
                        return
                    }
                    let chars = Array(number)
                    revealedNumber = stride(from: 0, to: chars.count, by: 4)
                        .map { String(chars[$0..<min($0 + 4, chars.count)]) }.joined(separator: " ")
                } catch { library.error = error.localizedDescription }
            } label: {
                Image(systemName: revealedNumber == nil ? "eye" : "eye.slash")
                    .foregroundStyle(Art.warmInk)
            }
            .buttonStyle(.plain).accessibilityLabel(revealedNumber == nil ? "显示卡号" : "隐藏卡号")
        }
    }

    private func inspectorBar(_ title: String, close: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Art.muted)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(Art.muted) }
                    .buttonStyle(.plain).accessibilityLabel("关闭详情")
            }.padding(.horizontal, 15).frame(height: 40)
            Divider()
        }
    }

    private func detailLine(_ title: String, value: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(Art.warmInk).frame(width: 16)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(Art.muted)
                Text(value).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func dueFirst(_ a: Benefit, _ b: Benefit) -> Bool {
        let lhs = a.schedule.date ?? .distantFuture
        let rhs = b.schedule.date ?? .distantFuture
        if lhs == rhs { return a.title.localizedCompare(b.title) == .orderedAscending }
        return lhs < rhs
    }
}
