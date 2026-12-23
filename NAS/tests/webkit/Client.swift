import AppKit
import ImageIO
import WebKit

@main
struct Integration {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await run()
                print("PASS Mac → NAS → mobile WebKit → NAS → Mac")
                exit(0)
            } catch {
                print("Integration failed", error)
                exit(1)
            }
        }
        app.run()
    }

    enum Failure: Error { case mismatch(String) }
    @MainActor static func run() async throws {
        let address = NASAddress("example")!
        let bridge = NASWebBridge(address: address, storeID: UUID())
        defer { bridge.cancel(clearWebsiteData: true) }
        let card = Card(name: "示例卡", bank: "工商银行", lastFour: "0001", sourceID: "local")
        let benefit = Benefit(cardID: card.id, bank: card.bank, title: "示例权益", reminderID: "local")
        let others = (1...41).map { Card(name: "示例卡 \($0)", bank: "兴业银行", network: $0 % 2 == 0 ? "mc" : "unionpay") }
        let library = Library(cards: [card] + others, benefits: [benefit])
        let document = try SyncDocument(library: library)
        try await bridge.verifyAccess()
        guard try await bridge.read(after: nil)?.revision == 0 else { throw Failure.mismatch("initial revision") }
        let created = try await bridge.write(NASUpload(revision: 0, document: document))
        guard created.document == document, try await bridge.read(after: created.revision) == nil else {
            throw Failure.mismatch("initial upload and poll")
        }

        let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
        guard let source = CGImageSourceCreateWithURL(fixture as CFURL, nil),
              let image = NASCardPreviews.encodedThumbnail(source) else {
            throw Failure.mismatch("encode preview")
        }
        try await bridge.uploadArtwork([card.id.uuidString: image], revision: created.revision)
        // The loopback service expires only the Mac session after accepting its thumbnail.
        do {
            _ = try await bridge.read(after: created.revision)
            throw Failure.mismatch("expected an expired Mac session")
        } catch NASFailure.login {}
        try await bridge.recoverLogin()
        try await bridge.verifyAccess()
        print("PASS Mac restored fnOS access without a new profile write")
        guard try await bridge.read(after: created.revision) == nil else {
            throw Failure.mismatch("preview changed profile revision")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // The fixture is offscreen. Emulate the foreground visibility of a phone tab.
        config.userContentController.addUserScript(WKUserScript(
            source: "Object.defineProperty(document, 'hidden', { get: () => false })",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        let host = NSWindow(contentRect: page.frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = page
        host.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        host.orderFront(nil)
        defer { host.orderOut(nil) }
        page.load(URLRequest(url: address.mobile))
        func wait(_ js: String) async throws {
            for _ in 0..<80 {
                try await Task.sleep(for: .milliseconds(125))
                if let ok = try? await page.evaluateJavaScript("Boolean(" + js + ")") as? Bool, ok { return }
            }
            let text = try? await page.evaluateJavaScript("document.body.innerText.slice(-200)")
            throw Failure.mismatch("Timed out at \(js), \(String(describing: text))")
        }
        try await wait("document.querySelector('[data-open]') && document.body.innerText.includes('示例卡')")
        try await wait("document.body.innerText.includes('Mastercard') && document.body.innerText.includes('银联')")
        try await wait("document.querySelector('.card .face.ready')?.naturalWidth > 0")
        try await wait("document.querySelector('.card .network')?.naturalWidth > 0")
        print("PASS WebKit authenticated preview and network mark")
        for size in [CGSize(width: 951, height: 669), CGSize(width: 951, height: 530),
                     CGSize(width: 951, height: 669), CGSize(width: 390, height: 844)] {
            host.setContentSize(size)
            try await wait("innerHeight === \(Int(size.height))")
            for position in ["0.5", "1"] {
                _ = try await page.evaluateJavaScript("""
                    { const sc=document.getElementById('scroll');
                      sc.scrollTop=(sc.scrollHeight-sc.clientHeight)*\(position); }
                    """)
                try await wait("""
                    (() => {
                      const sc=document.getElementById('scroll'), nav=document.querySelector('nav');
                      const bar=nav.getBoundingClientRect(), last=document.querySelector('.card:last-child');
                      return sc.scrollTop>0 && bar.bottom>=innerHeight-36 && bar.bottom<=innerHeight &&
                          bar.top>=sc.getBoundingClientRect().bottom-1 &&
                          (\(position)<1 || last.getBoundingClientRect().bottom<=bar.top+1);
                    })()
                    """)
            }
        }
        print("PASS WebKit long-list dock across resize and scroll")
        _ = try await page.evaluateJavaScript("""
            fetch('/fixture/expire-mobile').then(resp => {
                if (resp.ok) document.querySelector('#sync').click()
            }); void 0
            """)
        try await wait("document.querySelector('#session-recovery .recovery') && document.querySelector('#page').hidden")
        try await wait("document.querySelector('#session-recovery').hidden && !document.querySelector('#page').hidden && document.querySelectorAll('.card').length===42")
        print("PASS mobile WebKit reconnected to the same profile")
        _ = try await page.evaluateJavaScript("""
            document.querySelector('[data-tab=ledger]').click();
            document.querySelector('#add').click();
            document.querySelector('[name=amount]').value='17.50+2.51';
            document.querySelector('[name=recipient]').value='示例商户';
            document.querySelector('[name=channel]').value='微信';
            document.querySelector('#save').click()
            """)
        try await wait("!document.querySelector('dialog').open && document.body.innerText.includes('示例商户')")
        guard let reply = try await bridge.read(after: created.revision),
              let updated = try reply.document?.applying(to: library),
              updated.cards == library.cards, updated.benefits == library.benefits,
              let entry = updated.spending?.entries.first, entry.amount == 2001, entry.channel == .wechat,
              entry.recipient == "示例商户", entry.cardID == card.id else { throw Failure.mismatch("mobile edit") }
        do {
            _ = try await bridge.write(NASUpload(revision: created.revision, document: document))
            throw Failure.mismatch("stale write")
        } catch NASFailure.changed {}
    }
}
