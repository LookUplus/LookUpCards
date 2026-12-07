import Foundation
import Network

struct ReceiptRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let length: Int
    var body = Data()

    init?(_ bytes: Data) {
        guard let text = String(data: bytes, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let target = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard target.count == 3, target[2] == "HTTP/1.1", target[0] == "GET" || target[0] == "POST",
              target[1].hasPrefix("/"), !target[1].contains("#") else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].contains(where: \.isWhitespace) else { return nil }
            let key = parts[0].lowercased()
            guard headers[key] == nil else { return nil }
            headers[key] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        let declaredLength = headers["content-length"] ?? "0"
        guard headers["transfer-encoding"] == nil, headers["expect"] == nil,
              declaredLength.allSatisfy({ "0123456789".contains($0) }),
              let length = Int(declaredLength), length >= 0,
              target[0] == "POST" || length == 0 else { return nil }
        self.method = String(target[0])
        self.path = String(target[1])
        self.headers = headers
        self.length = length
    }

    func isFromReceiptPage(host: String) -> Bool {
        guard method == "POST" else { return true }
        let site = headers["sec-fetch-site"]?.lowercased()
        if site == "cross-site" || site == "same-site" { return false }
        let origin = "http://" + host
        if let supplied = headers["origin"]?.lowercased(), supplied != "null" {
            return supplied == origin
        }
        // Safari may send an opaque Origin. Accept it only with same-origin browser metadata.
        if site == "same-origin" { return true }
        guard let referrer = headers["referer"], let url = URLComponents(string: referrer),
              let referrerHost = url.host?.lowercased(), let referrerPort = url.port else { return false }
        return url.scheme == "http" && url.user == nil && url.password == nil
            && "\(referrerHost):\(referrerPort)" == host
    }
}

struct ReceiptResponse: Sendable {
    var status = "200 OK"
    var contentType = "text/plain; charset=utf-8"
    var body: Data

    init(_ message: String, status: String = "200 OK", html: Bool = false) {
        self.status = status
        if html { contentType = "text/html; charset=utf-8" }
        body = Data(message.utf8)
    }

    var bytes: Data {
        let security = "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'self'; connect-src 'self' blob:; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
        let headers = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nReferrer-Policy: same-origin\r\nX-Content-Type-Options: nosniff\r\n\(security)\r\nConnection: close\r\n\r\n"
        return Data(headers.utf8) + body
    }
}

// Each receiver is bound to the selected private interface. Transport state stays on its serial queue.
final class ReceiptHTTPServer: @unchecked Sendable {
    static let port: NWEndpoint.Port = 47651
    private static let delimiter = Data("\r\n\r\n".utf8)
    private let queue = DispatchQueue(label: "com.lookuplus.cards.receipt-inbox")
    private let listener: NWListener
    private let address: SpendLANAddress
    private let root: String
    private let respond: @Sendable (ReceiptRequest) async -> ReceiptResponse
    private var clients: [ObjectIdentifier: Client] = [:]
    private var stopped = false

    private final class Client {
        let connection: NWConnection
        var head = Data()
        var request: ReceiptRequest?
        init(_ connection: NWConnection) { self.connection = connection }
    }

    init(address: SpendLANAddress, root: String, port: NWEndpoint.Port = ReceiptHTTPServer.port,
         respond: @escaping @Sendable (ReceiptRequest) async -> ReceiptResponse) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(address.address), port: port)
        listener = try NWListener(using: parameters)
        self.address = address
        self.root = root
        self.respond = respond
    }

    func start(update: @escaping @Sendable (UInt16?, String?) -> Void) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready: update(self.listener.port?.rawValue, nil)
            case .failed(let error):
                update(nil, "手机记账暂时无法开启。\(error.localizedDescription)")
                self.stopOnQueue()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.accept(connection)
        }
        listener.start(queue: queue)
    }

    func stop() { queue.async { self.stopOnQueue() } }

    private func stopOnQueue() {
        guard !stopped else { return }
        stopped = true
        listener.cancel()
        for client in clients.values { client.connection.cancel() }
        clients.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        guard !stopped, clients.count < 4, address.contains(connection.endpoint) else { connection.cancel(); return }
        let id = ObjectIdentifier(connection)
        clients[id] = Client(connection)
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close(id) }
            if case .cancelled = state { self?.clients.removeValue(forKey: id) }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 35) { [weak self] in self?.close(id) }
        receive(id)
    }

    private func receive(_ id: ObjectIdentifier) {
        guard let client = clients[id] else { return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, eof, error in
            guard let self, let client = self.clients[id], error == nil else { self?.close(id); return }
            if let data {
                if client.request == nil { client.head.append(data) }
                else { client.request?.body.append(data) }
            }
            if client.request == nil {
                guard let ending = client.head.range(of: Self.delimiter) else {
                    if client.head.count > 8_192 || eof { self.close(id) }
                    else { self.receive(id) }
                    return
                }
                guard ending.lowerBound <= 8_192, let request = ReceiptRequest(Data(client.head.prefix(ending.lowerBound))),
                      let host = request.headers["host"]?.lowercased(), let port = self.listener.port?.rawValue,
                      host == "\(self.address.address):\(port)",
                      request.path == self.root || request.path.hasPrefix(self.root + "/") else {
                    self.send(.init("手机记账链接无效。", status: "404 Not Found"), to: id)
                    return
                }
                if !request.isFromReceiptPage(host: host) {
                    self.send(.init("页面来源未能核对。请从 Mac 的手机记账二维码重新打开网页后提交。", status: "403 Forbidden"), to: id)
                    return
                }
                let limit = request.path == self.root + "/image" ? PaymentReceipt.maxImageBytes : 16_384
                guard request.length <= limit else {
                    self.send(.init("图片超过 8 MB。", status: "413 Content Too Large"), to: id)
                    return
                }
                client.request = request
                client.request?.body = Data(client.head.suffix(from: ending.upperBound))
                client.head.removeAll(keepingCapacity: false)
            }
            guard let request = client.request, request.body.count <= request.length else { self.close(id); return }
            if request.body.count == request.length {
                Task { [weak self] in
                    guard let self else { return }
                    let response = await self.respond(request)
                    self.queue.async { self.send(response, to: id) }
                }
            } else if eof { self.close(id) }
            else { self.receive(id) }
        }
    }

    private func send(_ reply: ReceiptResponse, to id: ObjectIdentifier) {
        clients[id]?.connection.send(content: reply.bytes, completion: .contentProcessed { [weak self] _ in self?.close(id) })
    }

    private func close(_ id: ObjectIdentifier) { clients.removeValue(forKey: id)?.connection.cancel() }
}
