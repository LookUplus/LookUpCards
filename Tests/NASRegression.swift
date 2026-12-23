import Foundation

@MainActor
private final class MemoryGateway: NASTransport {
    var latest = NASRemote(revision: 0, updatedAt: 0, document: nil)
    var offline = false
    var advanceBeforeWrite = false
    var writes = 0
    var reads = 0
    var lastReadRevision: Int?
    var readFailure: NASFailure?
    var recoveries = 0
    var onRecover: (() throws -> Void)?
    var afterWrite: (() throws -> Void)?

    func read(after revision: Int?) async throws -> NASRemote? {
        reads += 1
        lastReadRevision = revision
        if let readFailure { throw readFailure }
        if offline { throw NASFailure.unavailable }
        return revision == latest.revision ? nil : latest
    }

    func recoverLogin() async throws {
        recoveries += 1
        guard let onRecover else { throw NASFailure.login }
        try onRecover()
    }

    func edit(_ change: (inout SyncDocument) -> Void) {
        var next = latest.document!
        change(&next)
        latest = NASRemote(revision: latest.revision + 1, updatedAt: 1, document: next)
    }

    func write(_ upload: NASUpload) async throws -> NASRemote {
        if advanceBeforeWrite {
            advanceBeforeWrite = false
            edit { $0.cards[0].name = "手机同时修改" }
        }
        guard latest.revision == upload.revision else { throw NASFailure.changed }
        writes += 1
        latest = NASRemote(revision: latest.revision + 1, updatedAt: 1, document: upload.document)
        let change = afterWrite
        afterWrite = nil
        try change?()
        return latest
    }
}

extension Regression {
    @MainActor
    static func checkNAS(in scratch: URL) async throws {
        let address = NASAddress("https://example.fnos.net/app/lookupcards/")!
        precondition(address.bridge.absoluteString == "https://example.fnos.net/app/lookupcards/bridge.html")
        for url in ["http://example.fnos.net/", "https://example.fnos.net.evil", "x:y@foo", "a?key=b", "a#b", "a.b", "a:443"] {
            precondition(NASAddress(url) == nil)
        }
        try await checkSessionRecovery(in: scratch, address: address)
        let card = Card(name: "样卡", bank: "示例银行", lastFour: "0001", sourceID: "local-only",
                        customArtwork: Data([1, 2, 3]))
        var benefit = Benefit(cardID: card.id, bank: card.bank, title: "权益", reminderID: "local-only")
        benefit.source = ReminderSnapshot(id: "local-only", title: "local-only", notes: "local-only",
                                          isCompleted: false, priority: 0, recurrence: [], alarms: [])
        benefit.archiveNotes = "local-only"
        benefit.spendingRule = BenefitSpendingRule(channels: [.alipay, .wechat])
        let row = SpendEntry(cardID: card.id, amount: 321, currency: .cny, date: .now, channel: .wechat,
                             receiptFingerprint: "local-only")
        let ledger = SpendLedger(entries: [row], enrolled: ["b","a"], hiddenGoalIDs: ["e","d"], remindersEnabled: true)
        let local = Library(cards: [card], benefits: [benefit], spending: ledger)
        let remote = try SyncDocument(library: local)
        let wire = try JSONEncoder().encode(remote)
        precondition(!String(decoding: wire, as: UTF8.self).contains("local-only"))
        let copy = try JSONDecoder().decode(SyncDocument.self, from: wire)
        let restored = try copy.applying(to: local)
        precondition(restored == local && copy.benefits.first?.linked == true)
        let stable = try copy.syncIdentity() == remote.syncIdentity()
        precondition(stable)
        var malformed = copy
        malformed.cards.append(card)
        precondition((try? malformed.validate()) == nil)
        malformed = copy
        malformed.cards[0].lastFour = "0002"
        precondition((try? malformed.applying(to: local)) == nil)
        malformed = copy
        malformed.benefits[0].isCompleted = true
        precondition((try? malformed.applying(to: local)) == nil)
        let blank = NASRemote(revision: 0, updatedAt: 0, document: nil)
        let reset = try NASDecision.decide(local: copy, remote: blank, base: NASCheckpoint(copy, revision: 1))
        precondition(reset == .conflict)

        let id = "test.lookupcards.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: id)!
        defer { prefs.removePersistentDomain(forName: id) }
        let destination = scratch.appendingPathComponent("test-sync.json")
        let library = CardLibrary(file: destination)
        try library.commit(local)
        let gateway = MemoryGateway()
        let sync = NASSync(library: library, preferences: prefs, archive: NASArchive(folder: scratch.appending(path: "history")))
        sync.panelVisible = true
        func settle() async throws {
            for _ in 0..<200 where sync.busy { try await Task.sleep(for: .milliseconds(5)) }
            precondition(!sync.busy)
        }
        sync.connect(to: address, storeID: UUID(), using: gateway)
        try await settle()
        precondition(gateway.writes == 1 && gateway.latest.document == remote)
        gateway.edit {
            $0.benefits[0].title = "手机修改"
            $0.spending!.entries[0].amount = 456
        }
        sync.request()
        try await settle()
        precondition(library.data.benefits[0].localTitleOverride && library.data.benefits[0].source == benefit.source)
        precondition(library.data.spending?.entries[0].amount == 456 && library.data.cards[0].sourceID == card.sourceID)
        precondition(sync.copies.count == 1)
        let original = sync.copies[0]
        gateway.offline = true
        var draft = library.data
        draft.cards[0].name = "离线修改"
        try library.commit(draft)
        sync.request()
        try await settle()
        precondition(sync.issue == .unavailable && gateway.writes == 1 && library.data == draft)
        gateway.offline = false
        gateway.afterWrite = {
            var latest = library.data
            latest.cards[0].name = "上传中编辑"
            try library.commit(latest)
        }
        sync.request(full: false)
        try await settle()
        precondition(gateway.writes == 2 && sync.pending && library.data.cards[0].name == "上传中编辑")
        gateway.advanceBeforeWrite = true
        sync.request(full: false)
        try await settle()
        precondition(sync.conflict != nil && gateway.writes == 2 && library.data.cards[0].name == "上传中编辑")
        gateway.edit { $0.cards[0].name = "手机再次修改" }
        sync.request(choice: .local)
        try await settle()
        precondition(sync.conflict != nil && gateway.writes == 2)
        sync.request(choice: .remote)
        try await settle()
        precondition(sync.conflict == nil && library.data.cards[0].name == "手机再次修改")
        sync.restore(original)
        try await settle()
        precondition(library.data == local && gateway.writes == 2 && sync.conflict != nil)
        sync.disconnect()
        precondition(sync.account == nil && library.data == local)
        let saved = try JSONDecoder().decode(Library.self, from: Data(contentsOf: destination))
        precondition(saved == local)
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @MainActor
    private static func checkSessionRecovery(in scratch: URL, address: NASAddress) async throws {
        typealias Reply = NASWebBridge.NASSyncReply
        let valid = try Reply(status: 204, text: "active").sessionActive()
        let legacy = try Reply(status: 404, text: "legacy").sessionActive()
        precondition(valid && !legacy)
        for bad in [Reply(status: 204, text: ""), Reply(status: 204, text: "inactive"),
                    Reply(status: 200, text: "active"), Reply(status: 404, text: "")] {
            precondition((try? bad.sessionActive()) == nil)
        }
        for (code, reason) in [(401, NASFailure.login), (403, .denied)] {
            do {
                _ = try Reply(status: code, text: "legacy").sessionActive()
                preconditionFailure("Authentication error must never enter compatibility mode")
            } catch let result as NASFailure { precondition(result == reason) }
        }

        let name = "test.cards.session.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: name)!
        defer { prefs.removePersistentDomain(forName: name) }
        let library = CardLibrary(file: scratch.appending(path: "session.json"))
        try library.commit(Library(cards: [Card(name: "示例卡", bank: "测试银行")]))
        let gateway = MemoryGateway()
        let sync = NASSync(library: library, preferences: prefs,
                           archive: NASArchive(folder: scratch.appending(path: "session-history")))
        let storeID = UUID()
        func settle() async throws {
            for _ in 0..<200 where sync.busy { try await Task.sleep(for: .milliseconds(5)) }
            precondition(!sync.busy && !sync.recoveringLogin)
        }
        sync.start()
        sync.poll(force: true)
        precondition(sync.account == nil && gateway.reads == 0)
        gateway.readFailure = .login
        sync.connect(to: address, storeID: storeID, using: gateway)
        try await settle()
        precondition(sync.issue == .login && gateway.recoveries == 0 && gateway.writes == 0)
        sync.poll(force: true)
        precondition(!sync.busy && gateway.reads == 1)

        gateway.readFailure = nil
        sync.connect(to: address, storeID: storeID, using: gateway)
        try await settle()
        precondition(sync.account?.checkpoint != nil && gateway.writes == 1)
        sync.loginWindowOpen = true
        sync.poll(force: true)
        sync.request()
        precondition(!sync.busy && gateway.reads == 2)
        sync.loginWindowOpen = false
        gateway.readFailure = .login
        gateway.onRecover = { gateway.readFailure = nil }
        sync.request(full: false)
        try await settle()
        precondition(gateway.recoveries == 1 && gateway.reads == 4 && gateway.lastReadRevision == nil)
        precondition(sync.issue == nil && gateway.writes == 1)

        // The gateway can commit a POST, then lose its reply when the session expires.
        // Verify that recovery reads the committed version without a duplicate write.
        var edited = library.data
        edited.cards[0].name = "本机更新"
        try library.commit(edited)
        gateway.afterWrite = { throw NASFailure.login }
        sync.request(full: false)
        try await settle()
        precondition(sync.issue == nil && gateway.recoveries == 2 && gateway.writes == 2)
        precondition(sync.account?.checkpoint?.revision == gateway.latest.revision)

        for reason in [NASFailure.unavailable, .denied] {
            gateway.readFailure = reason
            sync.request()
            try await settle()
            precondition(sync.issue == reason && gateway.recoveries == 2)
        }
        sync.poll(force: true)
        precondition(!sync.busy && sync.issue == .denied)
        gateway.onRecover = {}
        gateway.readFailure = .login
        sync.request()
        try await settle()
        let attempts = gateway.reads
        sync.poll(force: true)
        precondition(!sync.busy && gateway.reads == attempts && sync.issue == .login && gateway.recoveries == 3)
        gateway.onRecover = { sync.disconnect() }
        sync.request()
        try await settle()
        precondition(sync.account == nil && gateway.reads == attempts + 1 && gateway.writes == 2)
        precondition(library.data == edited)
        gateway.onRecover = nil
    }
}
