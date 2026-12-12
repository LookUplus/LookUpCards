import Foundation
import Network
import SwiftUI

@MainActor
final class ReceiptInbox: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var starting = false
    @Published private(set) var issue: String?
    @Published private(set) var addresses = SpendLANAddress.available()
    @Published var selectedAddress: SpendLANAddress?
    private weak var library: CardLibrary?
    private var server: ReceiptHTTPServer?
    private var token: String?
    private var session = UUID()
    private var drafts: [UUID: Draft] = [:]
    private let preferences = UserDefaults.standard
    private static let tokenKey = "receiptInboxToken"
    private static let interfaceKey = "receiptInboxInterface"
    private static let enabledKey = "receiptInboxEnabled"

    private struct Draft {
        let receipt: PaymentReceipt
        let date = Date.now
    }

    init(library: CardLibrary) {
        self.library = library
        if !library.previewMode { token = preferences.string(forKey: Self.tokenKey) }
        refreshAddresses()
    }

    func refreshAddresses() {
        addresses = SpendLANAddress.available()
        if let address = selectedAddress, addresses.contains(address) { return }
        let name = preferences.string(forKey: Self.interfaceKey)
        selectedAddress = addresses.first { $0.interface == name } ?? addresses.first
    }

    func resume() {
        guard library?.previewMode == false, server == nil, preferences.bool(forKey: Self.enabledKey) else { return }
        refreshAddresses()
        start()
    }

    func start(port: NWEndpoint.Port = ReceiptHTTPServer.port) {
        guard let selectedAddress, server == nil else { return }
        issue = nil
        let key = token ?? (UUID().uuidString + UUID().uuidString).lowercased()
        token = key
        let root = "/inbox/" + key
        let generation = session
        do {
            let receiver = try ReceiptHTTPServer(address: selectedAddress, root: root, port: port) { [weak self] request in
                guard let self else { return .init("Mac 上的手机记账已停止。", status: "410 Gone") }
                return await self.handle(request, root: root, generation: generation)
            }
            server = receiver
            starting = true
            receiver.start { [weak self] port, error in
                Task { @MainActor in
                    guard let self, generation == self.session else { return }
                    self.starting = false
                    self.issue = error
                    if let port {
                        self.url = URL(string: "http://\(selectedAddress.address):\(port)\(root)")
                        if self.library?.previewMode == false {
                            self.preferences.set(key, forKey: Self.tokenKey)
                            self.preferences.set(selectedAddress.interface, forKey: Self.interfaceKey)
                            self.preferences.set(true, forKey: Self.enabledKey)
                        }
                    } else { self.server = nil }
                }
            }
        } catch {
            issue = "手机记账暂时无法开启。\(error.localizedDescription)"
        }
    }

    func stop() {
        session = UUID()
        server?.stop()
        server = nil
        url = nil
        starting = false
        drafts.removeAll()
        if library?.previewMode == false { preferences.set(false, forKey: Self.enabledKey) }
    }

    func resetLink() {
        stop()
        token = nil
        if library?.previewMode == false { preferences.removeObject(forKey: Self.tokenKey) }
        start()
    }

    private func handle(_ request: ReceiptRequest, root: String, generation: UUID) async -> ReceiptResponse {
        guard generation == session, server != nil, let library else {
            return .init("Mac 上的手机记账已停止。", status: "410 Gone")
        }
        drafts = drafts.filter { Date.now.timeIntervalSince($0.value.date) < 900 }
        let route = String(request.path.dropFirst(root.count))
        let cards = library.data.cards.filter { $0.kind == .credit }.sorted {
            ($0.displayBank + $0.name + $0.lastFour).localizedStandardCompare($1.displayBank + $1.name + $1.lastFour) == .orderedAscending
        }
        let page = ReceiptPage(root: root, cards: cards)
        switch (request.method, route) {
        case ("GET", ""), ("GET", "/"):
            return page.home()
        case ("GET", "/upload.js"):
            var response = ReceiptResponse(ReceiptPage.uploadScript)
            response.contentType = "text/javascript; charset=utf-8"
            return response
        case ("POST", "/image"):
            return await recognize(request, root: root, generation: generation)
        case ("POST", "/manual"):
            return save(request, draftID: nil, page: page, library: library)
        default:
            if route.hasPrefix("/review/"), let id = UUID(uuidString: String(route.dropFirst("/review/".count))) {
                if request.method == "POST" { return save(request, draftID: id, page: page, library: library) }
                if let saved = library.data.spending?.entries.first(where: { $0.id == id }) {
                    return page.duplicate(saved)
                }
                guard let draft = drafts[id] else {
                    return page.page("识别结果已过期", body: "<a class=back href=\(root)>返回上传页</a>", status: "410 Gone")
                }
                let similar = previewDuplicate(draft.receipt, cards: cards)
                return review(id, draft: draft, page: page, similar: similar)
            }
        }
        return .init("找不到此页面。", status: "404 Not Found")
    }

    private func recognize(_ request: ReceiptRequest, root: String, generation: UUID) async -> ReceiptResponse {
        let result = await Task.detached(priority: .userInitiated) { Result { try PaymentReceipt.scan(request.body) } }.value
        guard generation == session, server != nil else {
            return .init("Mac 上的手机记账已停止。", status: "410 Gone")
        }
        guard let receipt = try? result.get() else {
            return .init("无法读取这张图。请选择 8 MB 以内的 PNG、JPEG 或 HEIC 截图。", status: "422 Unprocessable Content")
        }
        guard !receipt.rejected else {
            return .init("截图显示交易失败、退款、还款或尚未付款。请使用支付成功的截图。", status: "422 Unprocessable Content")
        }
        let existing = library?.data.spending?.entries.first { receipt.matchesFingerprint($0.receiptFingerprint) }
        let id = existing?.id ?? UUID()
        if existing == nil {
            if drafts.count >= 16, let oldest = drafts.min(by: { $0.value.date < $1.value.date })?.key {
                drafts.removeValue(forKey: oldest)
            }
            drafts[id] = Draft(receipt: receipt)
        }
        guard let host = request.headers["host"] else { return .init("无法获取 Mac 地址。", status: "400 Bad Request") }
        return .init("http://\(host)\(root)/review/\(id.uuidString)")
    }

    private func previewDuplicate(_ receipt: PaymentReceipt, cards: [Card]) -> SpendEntry? {
        guard let cardID = receipt.cardID(in: cards), let amount = receipt.amount, let date = receipt.date else { return nil }
        let proposed = SpendEntry(cardID: cardID, amount: amount, currency: receipt.currency, date: date,
                                  channel: receipt.channel, memo: receipt.merchant)
        return similarEntry(to: proposed)
    }

    private func similarEntry(to proposed: SpendEntry) -> SpendEntry? {
        guard proposed.channel != .unknown else { return nil }
        let merchant = proposed.memo.trimmingCharacters(in: .whitespacesAndNewlines)
        return library?.data.spending?.entries.reversed().first { existing in
            guard existing.cardID == proposed.cardID, existing.actualAmount == proposed.amount,
                  existing.currency == proposed.currency, existing.channel == proposed.channel, existing.hasExactDate,
                  SpendMonth.calendar.isDate(existing.date, inSameDayAs: proposed.date) else { return false }
            let originalMerchant = existing.memo.trimmingCharacters(in: .whitespacesAndNewlines)
            return merchant.isEmpty || originalMerchant.isEmpty
                || merchant.compare(originalMerchant, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }
    }

    private func review(_ id: UUID, draft: Draft, page: ReceiptPage, values: [String: String] = [:],
                        issue: String? = nil, similar: SpendEntry? = nil) -> ReceiptResponse {
        let form = page.form(action: page.root + "/review/" + id.uuidString, id: id, receipt: draft.receipt,
                             values: values, issue: issue, similar: similar)
        return page.page("核对消费", body: "<section>\(form)</section><a class=back href=\(page.root)>重新提交截图</a>")
    }

    private func save(_ request: ReceiptRequest, draftID: UUID?, page: ReceiptPage, library: CardLibrary) -> ReceiptResponse {
        guard request.headers["content-type"]?.hasPrefix("application/x-www-form-urlencoded") == true,
              let values = Self.fields(request.body), let rawID = values["id"], let id = UUID(uuidString: rawID),
              draftID == nil || draftID == id else {
            return .init("无效的记账请求。", status: "400 Bad Request")
        }
        if let saved = library.data.spending?.entries.first(where: { $0.id == id }) {
            return draftID == nil ? savedPage(saved, page) : page.duplicate(saved)
        }
        let draft = draftID.flatMap { drafts[$0] }
        if draftID != nil && draft == nil {
            return page.page("识别结果已过期", body: "<a class=back href=\(page.root)>返回上传页</a>", status: "410 Gone")
        }
        func retry(_ message: String) -> ReceiptResponse {
            if let draft { return review(id, draft: draft, page: page, values: values, issue: message) }
            let form = page.form(action: page.root + "/manual", id: id, receipt: nil, values: values, issue: message)
            return page.page("直接记一笔", body: "<section>\(form)</section>")
        }
        guard let amount = values["amount"].flatMap(SpendMoney.cents),
              let date = values["date"].flatMap(PaymentReceipt.parseDate),
              SpendMonth.entryDates.contains(date),
              let currency = values["currency"].flatMap(SpendCurrency.init),
              let card = values["card"].flatMap(UUID.init(uuidString:)),
              page.cards.contains(where: { $0.id == card }),
              let channel = values["channel"].flatMap(SpendChannel.init),
              let scene = values["scene"].flatMap(SpendScene.init) else {
            return retry("请核对实付金额、信用卡、支付渠道和支付日期。")
        }
        let orderText = values["order"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let order = SpendMoney.cents(orderText)
        guard orderText.isEmpty || order.map({ $0 >= amount }) == true else {
            return retry("券前金额应大于或等于实付金额。")
        }
        let fingerprint = draft?.receipt.fingerprint
        if let receipt = draft?.receipt,
           let saved = library.data.spending?.entries.first(where: { receipt.matchesFingerprint($0.receiptFingerprint) }) {
            drafts.removeValue(forKey: id)
            return page.duplicate(saved)
        }
        let merchant = String((values["merchant"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        // Older pages used the same field for both the recipient and the merchant.
        let recipient = String((values["recipient"] ?? merchant).trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let entry = SpendEntry(id: id, cardID: card, amount: amount, currency: currency, date: date,
                               channel: channel, scene: scene, counts: values["counts"] == "yes",
                               memo: merchant, orderAmount: order, receiptFingerprint: fingerprint,
                               recipient: recipient.isEmpty ? nil : recipient)
        if let draft, let similar = similarEntry(to: entry), values["distinct"] != similar.id.uuidString {
            return review(id, draft: draft, page: page, values: values, issue: "核对原记录后再确认是否保存。",
                          similar: similar)
        }
        do { try library.updateSpending { $0.entries.append(entry) } }
        catch { return retry("写入档案失败。请重试。") }
        drafts.removeValue(forKey: id)
        return savedPage(entry, page)
    }

    private func savedPage(_ entry: SpendEntry, _ page: ReceiptPage) -> ReceiptResponse {
        let amount = SpendMoney.label(entry.amount, entry.currency)
        let status = entry.counts ? "已保存到大额流水，符合条件的权益会累计这笔消费。" : "已保存到大额流水。"
        return page.page("已记账", body: "<section><h2 class=saved-amount>\(amount)</h2><p>\(page.transactionDescription(entry))</p><p>\(status)</p><a class=primary href=\(page.root)>再记一笔</a></section>")
    }

    private static func fields(_ data: Data) -> [String: String]? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        var values: [String: String] = [:]
        for field in raw.split(separator: "&") {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let key = parts[0].removingPercentEncoding, values[key] == nil,
                  let value = parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding else { return nil }
            values[key] = value
        }
        return values
    }
}
