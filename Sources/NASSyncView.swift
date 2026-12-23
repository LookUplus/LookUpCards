import SwiftUI
import WebKit

struct NASSidebarButton: View {
    @ObservedObject var sync: NASSync
    @State private var showing = false
    @State private var prefill = ""
    @State private var checkedLaunch = false

    var body: some View {
        Button {
            showing = true
        } label: {
            HStack(spacing: 9) {
                Image(systemName: sync.icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 29, height: 29)
                    .background(Art.wash, in: RoundedRectangle(cornerRadius: 9))
                    .foregroundStyle(Art.warmInk)
                VStack(alignment: .leading, spacing: 3) {
                    Text("NAS 同步").font(.callout.weight(.semibold)).foregroundStyle(Art.ink)
                    Text(detail).font(.system(size: 10, weight: .medium))
                        .foregroundStyle(sync.issue != nil || sync.conflict != nil ? Art.warmInk : Art.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Art.muted)
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            .contentShape(Rectangle())
            .overlay(alignment: .top) { Divider().padding(.horizontal, 14) }
        }
        .buttonStyle(.plain)
        .help("\(sync.status) · 完整卡号只存本机钥匙串")
        .sheet(isPresented: $showing) { NASSyncView(sync: sync, target: prefill) }
        .onAppear {
            guard !checkedLaunch else { return }
            checkedLaunch = true
            guard sync.account == nil, let address = NASAddress.setupAddress(CommandLine.arguments) else { return }
            prefill = address.host
            showing = true
        }
    }

    private var detail: String {
        guard sync.account != nil else { return "仅本机 · 卡号存钥匙串" }
        if sync.recoveringLogin { return sync.status }
        if sync.issue == nil, sync.conflict == nil, !sync.pending, let time = sync.account?.lastSync {
            return "已同步 · \(time.formatted(date: .omitted, time: .shortened))"
        }
        return sync.status
    }
}

struct NASSyncView: View {
    @ObservedObject var sync: NASSync
    @Environment(\.dismiss) private var dismiss
    @State private var target: String

    init(sync: NASSync, target: String = "") {
        self.sync = sync
        _target = State(initialValue: target)
    }
    @State private var login: SignIn?
    @State private var prompt: Prompt?
    @State private var copied = false

    private enum Prompt: Identifiable, Equatable {
        case disconnect, useLocal, useRemote, restore(URL)

        var id: String { title }
        var title: String {
            switch self {
            case .disconnect: "断开 NAS 同步？"
            case .useLocal: "用这台 Mac 的档案替换 NAS 上的档案？"
            case .useRemote: "用 NAS 的档案替换本机档案？"
            case .restore: "从备份恢复本机档案？"
            }
        }
        var detail: String {
            switch self {
            case .disconnect: "停止同步并清除此 App 里的飞牛登录状态。两端的档案和备份都会保留。"
            case .useLocal: "手机下次刷新时会看到这台 Mac 的版本。替换前会在本机备份 NAS 版本。"
            case .useRemote: "本机会先备份当前档案，再载入 NAS 版本。"
            case .restore: "会先备份本机当前档案。已连接的 NAS 如有不同版本，需核对后再同步。"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: sync.icon)
                    .font(.title2.weight(.medium))
                    .frame(width: 44, height: 44)
                    .background(Art.wash, in: RoundedRectangle(cornerRadius: 13))
                    .foregroundStyle(Art.warmInk)
                VStack(alignment: .leading, spacing: 3) {
                    Text("NAS 同步").font(.title2.bold()).foregroundStyle(Art.ink)
                    Text(sync.status).font(.callout).foregroundStyle(Art.muted)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let issue = sync.issue {
                        Label(issue.message, systemImage: "exclamationmark.circle")
                            .font(.callout).foregroundStyle(Art.warmInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let address = sync.address {
                        connection(address)
                        if let conflict = sync.conflict { versions(conflict) }
                        if sync.account?.lastSync != nil { mobile(address) }
                    } else {
                        setup
                    }
                    if !sync.copies.isEmpty { history }
                }
                .padding(20)
            }
        }
        .background(Art.canvas)
        .frame(width: 530, height: 556)
        .onAppear { sync.panelVisible = true }
        .onDisappear { sync.panelVisible = false }
        .sheet(item: $login, onDismiss: { sync.loginWindowOpen = false }) { signIn in
            SignInView(session: signIn) {
                guard login?.bridge === signIn.bridge else { return }
                login = nil
                sync.connect(to: signIn.bridge.address, storeID: signIn.id, using: signIn.bridge)
            }
        }
        .alert(item: $prompt) { action in
            Alert(title: Text(action.title), message: Text(action.detail),
                  primaryButton: .destructive(Text(action == .disconnect ? "断开" : "确认替换")) {
                      switch action {
                      case .disconnect:
                          copied = false
                          target = ""
                          sync.disconnect()
                      case .restore(let url): sync.restore(url)
                      case .useLocal: sync.request(choice: .local)
                      case .useRemote: sync.request(choice: .remote)
                      }
                  },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    private var setup: some View {
        Group {
            card("连接你的飞牛", icon: "externaldrive") {
                TextField("输入 FN ID 或 FN Connect 网址", text: $target)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("飞牛 FN ID 或 HTTPS 地址")
                    .onSubmit(connect)
                if let address = NASAddress(target) {
                    note("将登录 \(address.host)，请确认这是你自己的 NAS。")
                } else {
                    note(target.isEmpty ? "请先在 NAS 上安装 LookUp Cards，再用飞牛账号登录。" : "请输入有效的 FN ID，或以 .fnos.net 结尾的飞牛 HTTPS 网址。")
                }
                Button("登录飞牛…", action: connect)
                    .buttonStyle(.borderedProminent).tint(Art.coral).foregroundStyle(Art.graphite)
                    .disabled(NASAddress(target) == nil)
            }
            card("同步哪些内容", icon: "lock.shield") {
                note("卡片资料与尾号、银行、权益和备注、消费流水与进度、回本测算会同步到 NAS。请先检查备注中是否有敏感信息。")
                note("手机会显示匹配的内置卡面。自定义图片不上传，完整卡号只存本机钥匙串。")
                note("手机用飞牛账号登录，Mac 关机时也能查看和编辑。")
                note("两边都有改动时，由你选择保留哪个版本。替换前会保留本机备份。")
            }
        }
    }

    private func connection(_ address: NASAddress) -> some View {
        card(address.host, icon: "externaldrive.connected.to.line.below") {
            note("离线时可继续在 Mac 记录。手机同步匹配的内置卡面，完整卡号和自定义图片保留在本机。")
            if let status = sync.artworkStatus {
                Label(status, systemImage: "photo.on.rectangle.angled")
                    .font(.callout.weight(.medium)).foregroundStyle(Art.muted)
            }
            HStack(spacing: 10) {
                if sync.issue != .login && sync.issue != .denied {
                    Button("立即同步") { sync.request() }
                        .buttonStyle(.borderedProminent).tint(Art.coral).foregroundStyle(Art.graphite)
                }
                if sync.issue != nil {
                    Button("重新登录…") { openLogin(address, id: sync.account?.storeID) }
                        .buttonStyle(.bordered)
                }
                if sync.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("断开同步…") { prompt = .disconnect }.buttonStyle(.bordered)
            }
            .disabled(sync.busy)
        }
    }

    private func mobile(_ address: NASAddress) -> some View {
        card("在手机上打开", icon: "iphone") {
            HStack(spacing: 14) {
                NASQRCode(url: address.mobile).equatable()
                VStack(alignment: .leading, spacing: 10) {
                    note("在登录过飞牛的浏览器打开，再添加到主屏幕。链接不含登录凭据。")
                    Text(address.mobile.absoluteString)
                        .font(.caption.monospaced())
                        .foregroundStyle(Art.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Button(copied ? "已复制链接" : "复制链接") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(address.mobile.absoluteString, forType: .string)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func versions(_ conflict: NASConflict) -> some View {
        card("两端的档案不同", icon: "arrow.triangle.branch") {
            note("自动同步已暂停。请选择要保留的完整档案，替换前会自动备份。")
            Text("这台 Mac").font(.callout.bold())
            note(conflict.local.summary)
            if let remote = conflict.remote.document {
                Text("NAS · \(Date(timeIntervalSince1970: Double(conflict.remote.updatedAt) / 1000).formatted())")
                    .font(.callout.bold())
                note(remote.summary)
                let changes = conflict.differences
                if !changes.isEmpty {
                    Divider()
                    Text("主要差异").font(.callout.bold())
                    ForEach(changes.indices, id: \.self) { index in note(changes[index]) }
                }
            } else {
                note("NAS 上没有档案。可重新上传本机档案，或先断开同步。")
            }
            HStack {
                Button("保留 Mac 版本…") { prompt = .useLocal }.buttonStyle(.bordered)
                if conflict.remote.document != nil {
                    Button("保留 NAS 版本…") { prompt = .useRemote }.buttonStyle(.bordered)
                }
            }
            .disabled(sync.busy)
        }
    }

    private var history: some View {
        card("本机备份", icon: "clock.arrow.circlepath") {
            note("自动保存最近 10 份被替换的档案。备份可能包含本机资料及编辑记录。")
            HStack {
                Menu("恢复备份…") {
                    ForEach(sync.copies, id: \.self) { url in
                        Button(copyLabel(url)) { prompt = .restore(url) }
                    }
                }
                .fixedSize().disabled(sync.busy)
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(sync.copies) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func copyLabel(_ url: URL) -> String {
        let fields = url.lastPathComponent.split(separator: "-")
        guard fields.count >= 3, let time = Double(fields[1]) else { return url.lastPathComponent }
        let stamp = Date(timeIntervalSince1970: time / 1000)
        return "\(fields[2]) · \(stamp.formatted(date: .abbreviated, time: .standard))"
    }

    private func connect() {
        if let address = NASAddress(target) { openLogin(address) }
    }

    private func openLogin(_ address: NASAddress, id: UUID? = nil) {
        guard !sync.busy, login == nil else { return }
        sync.loginWindowOpen = true
        login = SignIn(address, id: id)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(Art.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Art.coolWash, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(Art.lavender)
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            }
            content()
        }
        .foregroundStyle(Art.ink)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Panel(radius: 16))
    }
}

@MainActor
private struct SignIn: Identifiable {
    let id: UUID
    let reconnect: Bool
    let bridge: NASWebBridge
    let page: WKWebView

    init(_ address: NASAddress, id: UUID? = nil) {
        self.id = id ?? UUID()
        reconnect = id != nil
        bridge = NASWebBridge(address: address, storeID: self.id)
        page = bridge.loginPage()
    }
}

private struct SignInView: View {
    let session: SignIn
    let complete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var finished = false
    @State private var verifying = false
    @State private var notice: String?

    private func finish(_ connect: Bool) {
        guard !finished else { return }
        finished = true
        session.page.stopLoading()
        session.bridge.cancel(clearWebsiteData: !connect && !session.reconnect)
        if connect { complete() } else { dismiss() }
    }

    private func verify(manual: Bool) async {
        guard !finished, !verifying, !Task.isCancelled else { return }
        verifying = true
        defer { verifying = false }
        do {
            try await session.bridge.verifyAccess()
            guard !Task.isCancelled else { return }
            finish(true)
        } catch is CancellationError {
            return
        } catch {
            guard !finished, !Task.isCancelled else { return }
            let reason = error as? NASFailure ?? .unavailable
            if manual || reason != .login {
                notice = reason == .unavailable ? "暂时无法连接 NAS，请检查网络后重试。" : reason.message
            }
        }
    }

    private func monitorLogin() async {
        // First connection requires an explicit click after the disclosure, even when
        // WebKit already has a valid session. Only a reconnect can auto-complete.
        guard session.reconnect else { return }
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !finished else { return }
            await verify(manual: false)
        }
        if !finished { notice = "登录后请点「已登录，继续同步」。" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label(session.bridge.address.host, systemImage: "lock")
                    .font(.headline)
                    .foregroundStyle(Art.ink)
                Spacer()
                Button("重新加载") { session.page.reload() }.buttonStyle(.bordered)
                Button("取消") { finish(false) }.buttonStyle(.bordered)
            }
            LoginPage(view: session.page)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(session.reconnect
                 ? "请登录原来的飞牛账号。确认有权访问 LookUp Cards 后，窗口会自动关闭并继续同步。"
                 : "请在上方登录你的飞牛账号，核对 NAS 地址。启用后，卡片资料与尾号、权益、流水、备注和测算将同步至该 NAS。卡面仅同步匹配的内置图片，完整卡号保留在本机钥匙串。")
                .font(.callout).foregroundStyle(Art.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if verifying { ProgressView().controlSize(.small).accessibilityLabel("检查访问权限") }
                if let notice { Text(notice).font(.callout).foregroundStyle(Art.warmInk) }
                Spacer()
                Button(session.reconnect ? "已登录，继续同步" : "已登录，启用同步") {
                    Task { await verify(manual: true) }
                }
                .disabled(verifying || finished)
                .buttonStyle(.borderedProminent).tint(Art.coral).foregroundStyle(Art.graphite)
            }
        }
        .padding(18)
        .frame(width: 810, height: 570)
        .background(Art.canvas)
        .interactiveDismissDisabled()
        .task { await monitorLogin() }
        .onDisappear {
            guard !finished else { return }
            finished = true
            session.page.stopLoading()
            session.bridge.cancel(clearWebsiteData: !session.reconnect)
        }
    }
}

private struct LoginPage: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}


private struct NASQRCode: View, Equatable {
    let url: URL

    var body: some View {
        if let qr = makeSpendQR(url) {
            Image(nsImage: qr)
                .interpolation(.none).resizable().scaledToFit()
                .frame(width: 120, height: 120)
                .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("NAS 手机版二维码")
        }
    }
}
