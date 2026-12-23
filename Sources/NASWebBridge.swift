import Foundation
import WebKit

/// Artwork is optional. A failed preview update never invalidates a saved data revision.
@MainActor
protocol NASArtworkTransport: AnyObject {
    func uploadArtwork(_ artwork: [String: Data], revision: Int) async throws
}

/// The visible login and the hidden service page share only WebKit's per-connection website store.
/// Never inspect form fields, cookies or tokens. No script is installed into the login page.
@MainActor
final class NASWebBridge: NSObject, WKNavigationDelegate, NASTransport, NASArtworkTransport {
    let address: NASAddress
    private let store: WKWebsiteDataStore
    private var service: WKWebView?
    private var recoveryPage: WKWebView?
    private var sessionID = UUID()
    private var pending: CheckedContinuation<NASSyncReply, Error>?
    private var timeout: Task<Void, Never>?
    private var requestID = UUID()
    private var active: NASSyncRequest?

    init(address: NASAddress, storeID: UUID) {
        self.address = address
        store = WKWebsiteDataStore(forIdentifier: storeID)
    }

    func loginPage() -> WKWebView {
        let page = makeView(interactive: true)
        page.load(URLRequest(url: address.origin, cachePolicy: .reloadIgnoringLocalCacheData))
        return page
    }

    private func makeView(interactive: Bool) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.defaultWebpagePreferences.allowsContentJavaScript = interactive
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        return view
    }

    func cancel(clearWebsiteData: Bool) {
        sessionID = UUID()
        recoveryPage?.stopLoading()
        recoveryPage = nil
        finish(.failure(CancellationError()))
        service?.stopLoading()
        service = nil
        if clearWebsiteData {
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        }
    }

    /// Let the configured site's home page renew its own session in the same isolated
    /// WebKit store. Never inspect the login page, cookies, tokens or form fields.
    func recoverLogin() async throws {
        guard recoveryPage == nil, pending == nil else { throw NASFailure.unavailable }
        let page = loginPage()
        recoveryPage = page
        defer {
            page.stopLoading()
            if recoveryPage === page { recoveryPage = nil }
        }
        for delay in [800, 1_500, 2_500] {
            try await Task.sleep(for: .milliseconds(delay))
            guard recoveryPage === page else { throw CancellationError() }
            do {
                try await verifyAccess()
                return
            } catch NASFailure.login {
                continue
            }
        }
        throw NASFailure.login
    }

    func verifyAccess() async throws {
        let session = sessionID
        let probe = try await send(NASSyncRequest(revision: nil, body: nil, sessionOnly: true), limit: .seconds(5))
        guard session == sessionID, !Task.isCancelled else { throw CancellationError() }
        guard try !probe.sessionActive() else { return }
        // Only an actual 404 from /api/session means the older service might be
        // installed. Verify its complete read-only response without applying data.
        let legacy = try await send(NASSyncRequest(revision: nil, body: nil), limit: .seconds(8))
        guard session == sessionID, !Task.isCancelled else { throw CancellationError() }
        try legacy.decoded().validate()
    }

    func read(after revision: Int?) async throws -> NASRemote? {
        let reply = try await send(NASSyncRequest(revision: revision, body: nil))
        if let revision, revision > 0, reply.status == 204 { return nil }
        return try reply.decoded()
    }

    func write(_ upload: NASUpload) async throws -> NASRemote {
        let data = try JSONEncoder().encode(upload)
        guard data.count <= 10 * 1024 * 1024, try upload.document.canonicalData().count <= 8 * 1024 * 1024
        else { throw NASFailure.tooLarge }
        return try await send(NASSyncRequest(revision: nil, body: String(decoding: data, as: UTF8.self))).decoded()
    }

    private struct ArtworkUpload: Encodable {
        let revision: Int
        let artwork: [String: Data]
    }

    /// Use the authenticated bridge page with a separate fetch. It must never occupy the
    /// document request's continuation, delay edits, or navigate to a login page by itself.
    func uploadArtwork(_ artwork: [String: Data], revision: Int) async throws {
        guard !artwork.isEmpty else { return }
        guard let view = service, view.url == address.bridge, !view.isLoading else { throw NASFailure.unavailable }
        guard revision > 0, artwork.keys.allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }) else {
            throw NASFailure.invalid
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(ArtworkUpload(revision: revision, artwork: artwork))
        guard data.count <= 8 * 1024 * 1024 else { throw NASFailure.tooLarge }
        let javascript = """
        if (location.href !== bridgeURL || window !== top ||
            !document.querySelector('meta[name="lookupcards-bridge"][content="1"]')) return 401;
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 20000);
        try {
            const response = await fetch('/app/lookupcards/api/artwork', {
                method: 'POST', credentials: 'same-origin', mode: 'same-origin', cache: 'no-store',
                redirect: 'manual', signal: controller.signal,
                headers: {'X-LookUpCards-Client':'macos','Content-Type':'application/json','Accept':'application/json'},
                body: payload
            });
            if (response.type === 'opaqueredirect') return 401;
            if (response.status === 200 && (await response.text()).trim() === 'invalid token') return 401;
            return response.status;
        } finally { clearTimeout(timer); }
        """
        let arguments = ["bridgeURL": address.bridge.absoluteString, "payload": String(decoding: data, as: UTF8.self)]
        try Task.checkCancellation()
        let code: Int = await withCheckedContinuation { continuation in
            view.callAsyncJavaScript(javascript, arguments: arguments, in: nil, in: .defaultClient) { result in
                if case .success(let raw) = result, let status = raw as? Int {
                    continuation.resume(returning: status)
                } else {
                    continuation.resume(returning: 0)
                }
            }
        }
        try Task.checkCancellation()
        guard service === view else { throw NASFailure.unavailable }
        try NASSyncReply(status: code, text: "").checkStatus()
    }

    private struct NASSyncRequest {
        let revision: Int?
        let body: String?
        var sessionOnly = false
    }

    struct NASSyncReply {
        let status: Int
        let text: String

        func checkStatus() throws {
            switch status {
            case 401: throw NASFailure.login
            case 403: throw NASFailure.denied
            case 409: throw NASFailure.changed
            case 400, 422: throw NASFailure.invalid
            case 413: throw NASFailure.tooLarge
            case 404: throw NASFailure.incompatible
            case 200...299: return
            default: throw NASFailure.unavailable
            }
        }

        func sessionActive() throws -> Bool {
            if status == 404 && text == "legacy" { return false }
            try checkStatus()
            guard status == 204, text == "active" else { throw NASFailure.incompatible }
            return true
        }

        func decoded() throws -> NASRemote {
            try checkStatus()
            guard status == 200, let value = try? JSONDecoder().decode(NASRemote.self, from: Data(text.utf8))
            else { throw NASFailure.invalid }
            return value
        }
    }

    private func send(_ request: NASSyncRequest, limit: Duration = .seconds(32)) async throws -> NASSyncReply {
        guard pending == nil else { throw NASFailure.unavailable }
        let id = UUID()
        requestID = id
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            active = request
            timeout = Task { [weak self] in
                try? await Task.sleep(for: limit)
                guard !Task.isCancelled, self?.requestID == id else { return }
                self?.finish(.failure(NASFailure.unavailable))
            }
            if let service, service.url == address.bridge, !service.isLoading {
                performRequest(in: service)
            } else {
                let view = makeView(interactive: false)
                service = view
                view.load(URLRequest(url: address.bridge, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 14))
            }
        }
    }

    private func finish(_ result: Result<NASSyncReply, Error>) {
        let continuation = pending
        pending = nil
        active = nil
        timeout?.cancel()
        timeout = nil
        requestID = UUID()
        if case .failure = result {
            let old = service
            service = nil
            old?.stopLoading()
        }
        continuation?.resume(with: result)
    }

    private func performRequest(in view: WKWebView) {
        guard let request = active else { return }
        active = nil
        guard view === service, view.url == address.bridge else { finish(.failure(NASFailure.login)); return }
        let id = requestID
        // This constant runs in an isolated JS world only on the bridge. Passing data separately
        // avoids interpreting any card descriptions or user-supplied names as JavaScript.
        let javascript = """
        if (location.href !== bridgeURL || window !== top ||
            !document.querySelector('meta[name="lookupcards-bridge"][content="1"]')) {
            return {status: document.body?.textContent.trim() === 'invalid token' ? 401 : 404, text:''};
        }
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 15000);
        try {
            const headers = {'X-LookUpCards-Client':'macos', 'Accept':'application/json'};
            const options = {credentials:'same-origin', mode:'same-origin', cache:'no-store',
                             redirect:'manual', headers, signal:controller.signal};
            if (payload !== null) {
                headers['Content-Type'] = 'application/json';
                options.method = 'POST';
                options.body = payload;
            }
            const path = sessionOnly ? '/app/lookupcards/api/session' :
                '/app/lookupcards/api/sync' + (revision ? '?revision=' + revision : '');
            const response = await fetch(path, options);
            if (response.type === 'opaqueredirect') return {status:401,text:''};
            if (sessionOnly && response.status === 204) {
                return {status:204, text:response.headers.get('X-LookUpCards-Session') === 'active' ? 'active' : ''};
            }
            if (sessionOnly && response.status === 404) return {status:404, text:'legacy'};
            if (response.status !== 200) return {status:response.status,text:''};
            if (+response.headers.get('Content-Length') > 10485760) return {status:413,text:''};
            const text = await response.text();
            if (text.trim() === 'invalid token') return {status:401,text:''};
            if (!response.headers.get('Content-Type')?.includes('application/json')) return {status:404,text:''};
            return text.length > 10485760 ? {status:413,text:''} : {status:200,text};
        } finally { clearTimeout(timer); }
        """
        let arguments: [String: Any] = [
            "bridgeURL": address.bridge.absoluteString, "revision": request.revision ?? 0,
            "sessionOnly": request.sessionOnly,
            "payload": request.body.map { $0 as Any } ?? NSNull()
        ]
        view.callAsyncJavaScript(javascript, arguments: arguments, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.requestID == id else { return }
            guard case let .success(raw) = result, let reply = raw as? [String: Any],
                  let status = reply["status"] as? Int, let text = reply["text"] as? String else {
                self.finish(.failure(NASFailure.unavailable))
                return
            }
            if status == 401 || status == 403 || status == 404 { self.service = nil }
            self.finish(.success(NASSyncReply(status: status, text: text)))
        }
    }

    private func permits(_ url: URL?, for view: WKWebView) -> Bool {
        if view === service { return url == address.bridge }
        return address.contains(url)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame != nil, permits(action.request.url, for: webView) else {
            // A gateway may redirect expired sessions to its login page instead of returning 401.
            // The bridge itself must remain on its pinned page.
            if webView === service, action.targetFrame?.isMainFrame == true { finish(.failure(NASFailure.login)) }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard permits(response.response.url, for: webView) else {
            if webView === service { finish(.failure(NASFailure.login)) }
            return .cancel
        }
        if webView === service, let code = (response.response as? HTTPURLResponse)?.statusCode, code != 200 {
            finish(.failure(code == 401 ? NASFailure.login : code == 403 ? NASFailure.denied : NASFailure.incompatible))
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === service { performRequest(in: webView) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === service { finish(.failure(NASFailure.unavailable)) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === service { finish(.failure(NASFailure.unavailable)) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === service { finish(.failure(NASFailure.unavailable)) }
    }
}
