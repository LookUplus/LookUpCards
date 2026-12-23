import AppKit
import Combine

struct NASAccount: Codable {
    let host: String
    let storeID: UUID
    var checkpoint: NASCheckpoint?
    var lastSync: Date?
    var restored: Bool?
}

struct NASConflict {
    let local: SyncDocument
    let remote: NASRemote

    enum Choice { case local, remote }

    var differences: [String] {
        guard let other = remote.document else { return [] }
        var lines: [String] = []
        func describe<T: Identifiable & Equatable>(_ kind: String, _ mac: [T], _ nas: [T], label: (T) -> String) {
            guard mac != nas else { return }
            let left = Dictionary(mac.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let right = Dictionary(nas.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let updates = mac.filter { right[$0.id] != $0 } + nas.filter { left[$0.id] == nil }
            let names = updates.prefix(2).map { item in
                let side = left[item.id] == nil ? "仅 NAS" : (right[item.id] == nil ? "仅 Mac" : "有修改")
                return "\(String(label(item).prefix(25)))（\(side)）"
            }
            lines.append(names.isEmpty ? "\(kind)顺序不同" : "\(kind) · \(updates.count) 项 · \(names.joined(separator: "、"))")
        }
        describe("卡片", local.cards, other.cards) { $0.name }
        describe("权益", local.benefits, other.benefits) { $0.title }
        describe("流水", local.spending?.entries ?? [], other.spending?.entries ?? []) {
            "\(Dates.day($0.date)) \(SpendMoney.label($0.amount, $0.currency))"
        }
        if local.spending?.manualProgress != other.spending?.manualProgress { lines.append("消费进度有修改") }
        if local.mileageComparison != other.mileageComparison { lines.append("回本测算有修改") }
        if local.bankProfiles != other.bankProfiles { lines.append("银行资料有修改") }
        return lines
    }
}

/// Snapshots are read after the network round trip. Never apply an old response over a
/// form that is still open, and never write a POST echo back over more recent Mac edits.
@MainActor
final class NASSync: ObservableObject {
    private static let accountKey = "lookupcards.nasConnection.v1"
    @Published private(set) var account: NASAccount?
    @Published private(set) var issue: NASFailure?
    @Published private(set) var conflict: NASConflict?
    @Published private(set) var busy = false
    @Published private(set) var recoveringLogin = false
    @Published private(set) var pending = false
    @Published private(set) var copies: [URL] = []
    @Published private(set) var artworkStatus: String?

    private weak var library: CardLibrary?
    private let preferences: UserDefaults
    private let archive: NASArchive
    private var transport: (any NASTransport)?
    private var scheduled: Task<Void, Never>?
    private let previewImages: @MainActor ([Card]) -> [String: Data]
    private var artworkTask: Task<Void, Never>?
    private var checkedCards: [Card]?
    private var sentArtwork: [String: Data] = [:]
    private var timer: AnyCancellable?
    private var changes: AnyCancellable?
    private var nextPoll = Date.distantPast
    private var nextLoginCheck = Date.distantPast
    var loginWindowOpen = false
    private var generation = UUID()
    private var applying = false
    private var dirty = true
    var panelVisible = false

    var address: NASAddress? { account.flatMap { NASAddress($0.host) } }

    var status: String {
        if recoveringLogin { return "正在恢复飞牛登录…" }
        if busy { return "正在同步…" }
        if issue == .login { return "请登录飞牛" }
        if issue == .denied { return "飞牛账号无访问权限" }
        if issue != nil { return "同步未完成" }
        if conflict != nil { return "需要选择版本" }
        if pending { return "更改待同步" }
        if let time = account?.lastSync {
            return "上次同步 \(time.formatted(date: .abbreviated, time: .shortened))"
        }
        return account == nil ? "未连接" : "等待首次同步"
    }

    var icon: String {
        if conflict != nil || issue != nil { return "exclamationmark.triangle" }
        return account == nil ? "externaldrive.badge.plus" : "externaldrive.connected.to.line.below"
    }

    init(library: CardLibrary, preferences: UserDefaults = .standard, archive: NASArchive,
         previewImages: @escaping @MainActor ([Card]) -> [String: Data] = NASCardPreviews.images(for:)) {
        self.previewImages = previewImages
        self.library = library
        self.preferences = preferences
        self.archive = archive
        guard library.canUseNAS else { return }
        if let raw = preferences.data(forKey: Self.accountKey),
           let saved = try? JSONDecoder().decode(NASAccount.self, from: raw),
           let target = NASAddress(saved.host), target.host == saved.host {
            account = saved
        }
        copies = archive.files
        changes = library.$data.dropFirst().sink { [weak self] _ in
            guard let self, self.account != nil, !self.applying else { return }
            self.dirty = true
            self.pending = true
            self.schedule()
        }
    }

    func start() {
        guard library?.canUseNAS == true, account != nil, timer == nil else { return }
        timer = Timer.publish(every: 4, tolerance: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.poll() }
        poll(force: true)
    }

    private func persist() {
        if let account { preferences.set(try? JSONEncoder().encode(account), forKey: Self.accountKey) }
        else { preferences.removeObject(forKey: Self.accountKey) }
    }

    func connect(to address: NASAddress, storeID: UUID, using service: any NASTransport) {
        guard library?.canUseNAS == true,
              account == nil || (account?.host == address.host && account?.storeID == storeID) else { return }
        invalidate(clearWebsiteData: false)
        transport = service
        if account == nil { account = NASAccount(host: address.host, storeID: storeID) }
        persist()
        start()
    }

    func disconnect() {
        invalidate(clearWebsiteData: true)
        account = nil
        persist()
    }

    private func invalidate(clearWebsiteData: Bool) {
        generation = UUID()
        recoveringLogin = false
        nextLoginCheck = .distantPast
        loginWindowOpen = false
        scheduled?.cancel()
        scheduled = nil
        artworkTask?.cancel()
        artworkTask = nil
        checkedCards = nil
        sentArtwork = [:]
        artworkStatus = nil
        timer = nil
        (transport as? NASWebBridge)?.cancel(clearWebsiteData: clearWebsiteData)
        transport = nil
        conflict = nil
        pending = false
        busy = false
        dirty = true
        issue = nil
    }

    private var canReceive: Bool {
        guard !loginWindowOpen, let library, library.canUseNAS, !library.busy else { return false }
        return panelVisible || NSApp?.windows.contains(where: { $0.attachedSheet != nil }) != true
    }

    func poll(force: Bool = false) {
        guard let account, !busy, issue != .denied, conflict == nil,
              force || Date() >= nextPoll, canReceive else { return }
        let active = NSApp?.isActive == true
        if issue == .login {
            guard account.checkpoint != nil, active, Date() >= nextLoginCheck else { return }
        }
        nextPoll = Date().addingTimeInterval(active ? 18 : 58)
        request(full: force)
    }

    private func schedule() {
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self, self.issue != .login, self.issue != .denied,
                  self.conflict == nil, !self.busy else { return }
            self.request(full: false)
        }
    }

    func request(full: Bool = true, choice: NASConflict.Choice? = nil) {
        guard !busy, let account, let address else { return }
        guard canReceive else { nextPoll = .distantPast; return }
        scheduled?.cancel()
        if transport == nil { transport = NASWebBridge(address: address, storeID: account.storeID) }
        guard let transport else { return }
        busy = true
        issue = nil
        pending = false
        let token = generation
        Task { @MainActor in
            defer {
                if generation == token {
                    recoveringLogin = false
                    busy = false
                    if pending && issue == nil && conflict == nil { schedule() }
                }
            }
            do {
                var mayRecover = account.checkpoint != nil
                var mayReconcile = true
                var first = true
                while generation == token {
                    do {
                        try await synchronize(transport, token: token, full: first ? full : true,
                                              choice: first ? choice : nil)
                        return
                    } catch NASFailure.changed where mayReconcile {
                        mayReconcile = false
                    } catch NASFailure.login where mayRecover && generation == token {
                        mayRecover = false
                        recoveringLogin = true
                        try await transport.recoverLogin()
                        guard generation == token else { return }
                        recoveringLogin = false
                    }
                    // The previous POST may have committed even though its response was
                    // lost. Re-read the full snapshot; never replay a stale conflict choice.
                    first = false
                }
            } catch {
                guard generation == token else { return }
                issue = error as? NASFailure ?? .invalid
                if issue == .login { nextLoginCheck = Date().addingTimeInterval(300) }
            }
        }
    }

    private func synchronize(_ transport: any NASTransport, token: UUID, full: Bool,
                             choice: NASConflict.Choice?) async throws {
        guard generation == token, let account, let library else { throw CancellationError() }
        let base = account.checkpoint
        let canSkip = !full && choice == nil && conflict == nil && account.restored != true
        let remote = try await transport.read(after: canSkip ? base?.revision : nil)
        guard generation == token else { throw CancellationError() }
        guard canReceive else { nextPoll = .distantPast; return }

        guard let remote else {
            guard canSkip, let base else { throw NASFailure.invalid }
            if dirty {
                let local = try SyncDocument(library: library.data)
                if try base.identity != local.syncIdentity() {
                    try await send(local, revision: base.revision, transport: transport, token: token)
                    return
                }
            }
            acknowledge(base)
            return
        }
        let local = try SyncDocument(library: library.data)
        var action = try NASDecision.decide(local: local, remote: remote, base: base)
        if account.restored == true && action != .identical { action = .conflict }
        if action == .conflict, let choice, let conflict, local == conflict.local,
           remote.revision == conflict.remote.revision, remote.document == conflict.remote.document {
            action = choice == .local ? .upload : .receive
            if choice == .local, let displaced = remote.document {
                try backup(.nas(displaced))
            }
        }

        switch action {
        case .conflict:
            conflict = NASConflict(local: local, remote: remote)
        case .upload:
            try await send(local, revision: remote.revision, transport: transport, token: token)
        case .receive, .identical:
            guard let incoming = remote.document else { throw NASFailure.invalid }
            if action == .receive { try replace(with: incoming.applying(to: library.data), in: library) }
            let actual = try SyncDocument(library: library.data)
            acknowledge(try NASCheckpoint(actual, revision: remote.revision, from: incoming))
        }
    }

    private func send(_ document: SyncDocument, revision: Int, transport: any NASTransport,
                      token: UUID) async throws {
        try document.validate()
        let reply = try await transport.write(NASUpload(revision: revision, document: document))
        guard token == generation, let library else { throw CancellationError() }
        try reply.validate()
        guard let accepted = reply.document, reply.revision > revision,
              try accepted.syncIdentity() == document.syncIdentity() else { throw NASFailure.invalid }
        let changed = try SyncDocument(library: library.data) != document
        acknowledge(try NASCheckpoint(accepted, revision: reply.revision))
        if changed { dirty = true; pending = true }
    }

    private func acknowledge(_ checkpoint: NASCheckpoint) {
        dirty = false
        pending = false
        conflict = nil
        account?.checkpoint = checkpoint
        account?.restored = nil
        account?.lastSync = Date()
        persist()
        scheduleArtwork()
    }

    /// Previews are derived data, never a second source of truth. Acknowledge the actual
    /// library first, then update the preview cache against exactly that server revision.
    private func scheduleArtwork() {
        guard artworkTask == nil, let uploader = transport as? any NASArtworkTransport,
              let revision = account?.checkpoint?.revision, let cards = library?.data.cards,
              checkedCards != cards, !dirty, !pending, issue == nil, conflict == nil else { return }
        let token = generation
        artworkTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.generation == token else { return }
            defer {
                if self.generation == token {
                    self.artworkTask = nil
                    // An acknowledgement may have arrived during the independent image POST.
                    if self.account?.checkpoint?.revision != revision { self.scheduleArtwork() }
                }
            }
            guard self.account?.checkpoint?.revision == revision, !self.pending, !self.dirty,
                  self.library?.data.cards == cards else { return }
            let images = self.previewImages(cards)
            if images.isEmpty {
                // An installation without matching bundled images must not clear another Mac's set.
                self.checkedCards = cards
                self.sentArtwork = [:]
                self.artworkStatus = cards.isEmpty ? nil : "没有可同步的内置卡面"
                return
            }
            if self.sentArtwork != images {
                self.artworkStatus = "正在同步卡面…"
                do {
                    try await uploader.uploadArtwork(images, revision: revision)
                } catch {
                    guard self.generation == token else { return }
                    // A response can be lost after the server accepted the new set.
                    self.checkedCards = nil
                    self.sentArtwork = [:]
                    self.artworkStatus = "卡面同步未完成，下次自动重试"
                    if error as? NASFailure == .changed { self.nextPoll = .distantPast }
                    return
                }
                guard self.generation == token else { return }
                self.sentArtwork = images
            }
            self.checkedCards = cards
            self.artworkStatus = "已同步 \(images.count) 张内置卡面"
        }
    }

    private func backup(_ snapshot: NASArchive.Snapshot) throws {
        try archive.save(snapshot)
        copies = archive.files
    }

    private func replace(with next: Library, in library: CardLibrary) throws {
        try SyncDocument(library: next).validate()
        guard library.data != next else { return }
        try backup(.mac(library.data))
        applying = true
        defer { applying = false }
        try library.receiveFromNAS(next)
    }

    func restore(_ file: URL) {
        guard !busy, canReceive, copies.contains(file), let library else { return }
        do {
            let saved = try JSONDecoder().decode(NASArchive.Snapshot.self, from: Data(contentsOf: file))
            switch saved {
            case .mac(let snapshot): try replace(with: snapshot, in: library)
            case .nas(let document):
                try document.validate()
                try replace(with: document.applying(to: library.data), in: library)
            }
            issue = nil
            conflict = nil
            if account != nil {
                // A restored copy is a new branch. Require confirmation before replacing NAS.
                account?.checkpoint = nil
                account?.lastSync = nil
                account?.restored = true
                dirty = true
                persist()
                request()
            }
        } catch {
            issue = error as? NASFailure ?? .invalid
        }
    }
}
