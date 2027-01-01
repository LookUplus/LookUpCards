import AppKit
import CoreImage.CIFilterBuiltins
import Darwin
import Network
import SwiftUI

struct SpendShareReport {
    let month: SpendMonth
    enum Content {
        case progress([SpendGoal])
        case ledger
    }
    let content: Content
    let entries: [SpendEntry]
    let cards: [Card]

    var title: String {
        switch content {
        case .ledger: "大额流水"
        case .progress: "消费进度"
        }
    }

    private func summaryHTML(for status: SpendPaymentStatus) -> String {
        let matching = entries.filter { $0.status == status }
        guard !matching.isEmpty else { return "" }
        let channels = SpendGroup.allCases.map { group in
            let rows = matching.filter { $0.channel.group == group }
            let amounts = SpendCurrency.allCases.compactMap { currency -> String? in
                let currencyRows = rows.filter { $0.currency == currency }
                guard !currencyRows.isEmpty else { return nil }
                let amount = currencyRows.reduce(Int64(0)) { $0 + (status == .paid ? $1.actualAmount : $1.amount) }
                return SpendMoney.label(amount, currency)
            }
            let total = amounts.isEmpty ? SpendMoney.label(0) : amounts.joined(separator: " / ")
            return "<div class=channel><span>\(group.rawValue)</span><strong>\(Self.escape(total))</strong><span>\(rows.count) 笔</span></div>"
        }.joined()
        return "<h2>\(status.label)汇总</h2><div class=summary>\(channels)</div>"
    }

    func html(includeEntries: Bool) -> Data {
        let goals: [SpendGoal]
        let summary: String
        switch content {
        case .ledger:
            goals = []
            summary = entries.isEmpty ? "<p>当前筛选下没有流水。</p>" : summaryHTML(for: .paid) + summaryHTML(for: .planned)
        case .progress(let selected):
            goals = selected
            summary = entries.isEmpty ? "<p>暂无已刷流水。</p>" : summaryHTML(for: .paid)
        }
        let goalCards = goals.map { goal -> String in
            let meters = goal.meters.map { meter in
                "<div class=measure><span>\(Self.escape(meter.label))</span><span>\(Self.escape(meter.text))</span><progress max=100 value=\(Int(meter.fraction * 100))></progress></div>"
            }.joined()
            let extra = goal.planningAmount.map { "<p class=plan>\(Self.escape($0))</p>" } ?? ""
            // Share reward rules without the user's account limits or inputs used to calculate them.
            let rule = goal.id == "citic-joy" ? "按月日均资产与卡片固定额度计算额外奖励。非生日月分三段累积，生日月按单一倍数累积。具体看原活动页。" : goal.rule
            let status = goal.progress.checkpoint == nil ? goal.status.label : "含手填累计 · " + goal.status.label
            return "<article><header><span>\(Self.escape(goal.bank))</span><span>\(Self.escape(status))</span></header><h2>\(Self.escape(goal.title))</h2><p>\(Self.escape(goal.reward))</p>\(extra)\(meters)<details><summary>细则</summary><p>\(Self.escape(rule))</p></details></article>"
        }.joined()
        let transactions = includeEntries && !entries.isEmpty ? transactionHTML() : ""
        return Data("""
        <!doctype html><html lang=zh-Hans><head><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
        <meta name=referrer content=no-referrer><title>LookUp Cards · 月度消费</title><style>
        :root{color-scheme:light dark;--bg:#f4f1f5;--panel:#fff;--ink:#2d3142;--muted:#5a5c70;--border:#dedbe7;--accent:#a34420}
        @media(prefers-color-scheme:dark){:root{--bg:#1d202d;--panel:#2a2e3f;--ink:#f3f2f8;--muted:#c0c0d0;--border:#41465a;--accent:#ffbf9f}}
        *{box-sizing:border-box}body{margin:0;padding:25px 15px 45px;font:15px/1.55 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;background:var(--bg);color:var(--ink)}
        main{max-width:700px;margin:auto}h1{font-size:1.85rem;line-height:1.2;margin:4px 0 10px}h2{font-size:1.05rem;margin:4px 0}p{margin:6px 0;color:var(--muted)}.brand,.plan,strong{font-weight:650}.brand,.plan{color:var(--accent)}
        .summary{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:6px;margin:18px 0}.channel,article,.transactions{background:var(--panel);border:1px solid var(--border);border-radius:13px;padding:12px}.channel span,.channel strong{display:block;overflow-wrap:anywhere}.channel span,article header{color:var(--muted);font-size:.78rem}.goals{display:grid;gap:9px}article header{display:flex;justify-content:space-between;gap:5px}.measure{margin:8px 0;display:grid;grid-template-columns:1fr auto;gap:3px;font-size:.82rem}progress{grid-column:1/-1;width:100%;accent-color:var(--accent);height:.5rem}details{margin-top:10px}summary{color:var(--accent);cursor:pointer}.transactions{margin-top:13px}table{width:100%;border-collapse:collapse;text-align:left;font-size:.84rem}td,th{padding:6px 2px;border-bottom:1px solid var(--border)}td:last-child,th:last-child{text-align:right}.footer{margin-top:14px;font-size:.82rem}
        details p{white-space:pre-line}
        </style></head><body><main><div class=brand>LookUp Cards</div><h1>\(month.label) · \(title)</h1>\(summary)<div class=goals>\(goalCards)</div>\(transactions)<p class=footer>只读局域网分享</p></main></body></html>
        """.utf8)
    }

    private func transactionHTML() -> String {
        let names = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, "\($0.displayBank) \($0.name)") })
        let rows = entries.map { entry in
            let name = entry.cardID.flatMap { names[$0] } ?? entry.bankHint.map(BankBrand.displayName) ?? "待核对卡片"
            let date = entry.hasExactDate ? SpendMonth.shortDay(entry.date) : "\(SpendMonth(entry.date).month) 月"
            let amount = SpendMoney.label(entry.amount, entry.currency) + (entry.grossOnly == true ? " 券前" : "")
            return "<tr><td>\(date)</td><td>\(Self.escape(name))</td><td>\(entry.channel.rawValue)</td><td>\(entry.status.label)</td><td>\(Self.escape(amount))</td></tr>"
        }.joined()
        return "<section class=transactions><h2>流水明细</h2><table><thead><tr><th>日期</th><th>卡片</th><th>渠道</th><th>状态</th><th>金额</th></tr></thead><tbody>\(rows)</tbody></table></section>"
    }

    static func escape(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

struct SpendLANAddress: Identifiable, Hashable, Sendable {
    let interface: String
    let address: IPv4Address
    let mask: IPv4Address
    var id: String { "\(interface) \(address)" }

    static func available() -> [Self] {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let interfaces else { return [] }
        defer { freeifaddrs(interfaces) }
        var found: [Self] = []
        for pointer in sequence(first: interfaces, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en"), (entry.ifa_flags & UInt32(IFF_UP | IFF_RUNNING)) == UInt32(IFF_UP | IFF_RUNNING),
                  let address = Self.ipv4(entry.ifa_addr), let mask = Self.ipv4(entry.ifa_netmask), isPrivate(address) else { continue }
            found.append(Self(interface: name, address: address, mask: mask))
        }
        return Array(Set(found)).sorted { $0.id < $1.id }
    }

    private static func ipv4(_ raw: UnsafeMutablePointer<sockaddr>?) -> IPv4Address? {
        guard let raw, raw.pointee.sa_family == UInt8(AF_INET) else { return nil }
        let ipv4 = UnsafeRawPointer(raw).assumingMemoryBound(to: sockaddr_in.self).pointee
        var address = ipv4.sin_addr
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return IPv4Address(String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
    }

    private static func isPrivate(_ address: IPv4Address) -> Bool {
        let bytes = Array(address.rawValue)
        return bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) || (bytes[0] == 192 && bytes[1] == 168)
    }

    func contains(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint, case .ipv4(let peer) = host, Self.isPrivate(peer) else { return false }
        return zip(zip(address.rawValue, peer.rawValue), mask.rawValue).allSatisfy { ($0.0.0 & $0.1) == ($0.0.1 & $0.1) }
    }
}

// Listener and connection state are confined to the serial queue. Only a read-only HTML snapshot is served.
final class SpendLANServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.lookuplus.cards.spending-share")
    private let listener: NWListener
    private let address: SpendLANAddress
    private let token = UUID().uuidString.lowercased() + UUID().uuidString.lowercased()
    private let html: Data
    private let expires: Date
    private var clients: [ObjectIdentifier: NWConnection] = [:]
    private var stopped = false

    init(address: SpendLANAddress, html: Data, expires: Date) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(address.address), port: .any)
        listener = try NWListener(using: parameters)
        self.address = address
        self.html = html
        self.expires = expires
    }

    func start(update: @escaping @Sendable (URL?, String?) -> Void) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready:
                guard let port = self.listener.port else { return }
                update(URL(string: "http://\(self.address.address):\(port.rawValue)/view/\(self.token)"), nil)
            case .failed(let error):
                update(nil, "局域网分享无法启动。\(error.localizedDescription)")
                self.stopOnQueue()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.accept(connection)
        }
        listener.start(queue: queue)
        queue.asyncAfter(deadline: .now() + max(0, expires.timeIntervalSinceNow)) { [weak self] in
            self?.stopOnQueue()
        }
    }

    func stop() { queue.async { self.stopOnQueue() } }

    private func stopOnQueue() {
        guard !stopped else { return }
        stopped = true
        listener.cancel()
        for connection in clients.values { connection.cancel() }
        clients.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        guard !stopped, Date.now < expires, address.contains(connection.endpoint), clients.count < 12 else {
            connection.cancel()
            return
        }
        let identifier = ObjectIdentifier(connection)
        clients[identifier] = connection
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close(identifier) }
            if case .cancelled = state { self?.clients.removeValue(forKey: identifier) }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.close(identifier) }
        receive(identifier, buffer: Data())
    }

    private func receive(_ id: ObjectIdentifier, buffer: Data) {
        guard let client = clients[id] else { return }
        client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] bytes, _, complete, error in
            guard let self, let client = self.clients[id], error == nil else { self?.close(id); return }
            var head = buffer
            if let bytes { head.append(bytes) }
            guard head.count <= 8192 else { self.close(id); return }
            if let end = head.range(of: Data("\r\n\r\n".utf8)) {
                let request = String(decoding: head.prefix(end.lowerBound), as: UTF8.self)
                let path = "/view/\(self.token)"
                let port = self.listener.port?.rawValue
                let host = port.map { "host: \(self.address.address):\($0)" }
                let lines = request.components(separatedBy: "\r\n")
                let accepted = !self.stopped && Date.now < self.expires && (lines.first == "GET \(path) HTTP/1.1") &&
                    host.map { expected in lines.dropFirst().contains { $0.lowercased() == expected } } == true
                let body = accepted ? self.html : Data("找不到此分享。".utf8)
                let response = "HTTP/1.1 \(accepted ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\nConnection: close\r\n\r\n"
                client.send(content: Data(response.utf8) + body, completion: .contentProcessed { [weak self] _ in self?.close(id) })
            } else if complete { self.close(id) }
            else { self.receive(id, buffer: head) }
        }
    }

    private func close(_ id: ObjectIdentifier) { clients.removeValue(forKey: id)?.cancel() }
}

@MainActor
private final class SpendShareSession: ObservableObject {
    @Published var url: URL?
    @Published var error: String?
    @Published var pending = false
    @Published var expires: Date?
    private var server: SpendLANServer?
    private var generation = UUID()

    func start(address: SpendLANAddress, report: SpendShareReport, entries: Bool) {
        stop()
        error = nil
        let expires = Date.now.addingTimeInterval(600)
        let generation = self.generation
        do {
            let server = try SpendLANServer(address: address, html: report.html(includeEntries: entries), expires: expires)
            self.server = server
            self.expires = expires
            pending = true
            server.start { [weak self] url, issue in
                Task { @MainActor [weak self] in
                    guard let self, generation == self.generation else { return }
                    self.pending = false
                    self.url = url
                    self.error = issue
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    func stop() {
        generation = UUID()
        server?.stop()
        server = nil
        url = nil
        expires = nil
        pending = false
    }
}

struct SpendShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = SpendShareSession()
    @State private var available = SpendLANAddress.available()
    @State private var address: SpendLANAddress?
    @State private var includeEntries = false
    @State private var copied = false
    let report: SpendShareReport

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label("局域网扫码分享", systemImage: "qrcode").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("\(report.month.label) · \(report.title) · \(report.entries.count) 笔").font(.subheadline).foregroundStyle(Art.muted)
            if let url = session.url, let expires = session.expires {
                let qr = makeSpendQR(url)
                TimelineView(.periodic(from: expires.addingTimeInterval(-600), by: 60)) { context in
                    if context.date >= expires {
                        Text("链接已到期").foregroundStyle(Art.muted).onAppear { session.stop() }
                    } else {
                        if let qr {
                            Image(nsImage: qr).interpolation(.none).resizable().scaledToFit()
                                .frame(width: 200, height: 200).padding(14).background(.white, in: RoundedRectangle(cornerRadius: 12))
                                .frame(maxWidth: .infinity).accessibilityLabel("分享二维码")
                        }
                        Text("同一 Wi-Fi 或局域网内扫码打开。\(Int(ceil(expires.timeIntervalSince(context.date) / 60))) 分钟后到期。")
                            .font(.caption).foregroundStyle(Art.muted)
                    }
                }
                HStack {
                    Button(copied ? "已复制链接" : "复制链接", systemImage: "link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        copied = true
                    }
                    Spacer()
                    Button("停止分享") { session.stop() }
                }
            } else {
                if !available.isEmpty {
                    Picker("局域网地址", selection: $address) {
                        ForEach(available) { item in Text(item.id).tag(Optional(item)) }
                    }
                } else {
                    Text("未找到连接中的局域网 IPv4 地址。连接同一 Wi-Fi 后重新检查。")
                        .font(.subheadline).foregroundStyle(Art.muted)
                }
                Toggle("附上逐笔明细（卡名、日期、渠道、状态、金额）", isOn: $includeEntries)
                    .disabled(report.entries.isEmpty)
                Text("链接有效 10 分钟，关闭窗口即停止分享。")
                    .font(.caption).foregroundStyle(Art.muted)
                HStack {
                    Button("重新检查网络") { available = SpendLANAddress.available(); address = available.first }
                    Spacer()
                    if session.pending { ProgressView().controlSize(.small) }
                    Button("生成二维码") {
                        guard let address else { return }
                        copied = false
                        session.start(address: address, report: report, entries: includeEntries)
                    }.buttonStyle(StudioActionButtonStyle(prominent: true)).disabled(address == nil || session.pending)
                }
            }
            if let error = session.error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .padding(23).frame(width: 450).background(Art.sidebar)
        .onAppear { address = available.first }
        .onDisappear { session.stop() }
    }

}

func makeSpendQR(_ url: URL) -> NSImage? {
    let generator = CIFilter.qrCodeGenerator()
    generator.message = Data(url.absoluteString.utf8)
    generator.correctionLevel = "M"
    guard let image = generator.outputImage else { return nil }
    let scaled = image.transformed(by: CGAffineTransform(scaleX: 7, y: 7))
    guard let qr = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: qr, size: scaled.extent.size)
}
