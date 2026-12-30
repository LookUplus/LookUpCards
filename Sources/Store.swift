import Foundation
import Combine
import SwiftUI

@MainActor
final class CardLibrary: ObservableObject {
    @Published private(set) var data = Library() {
        didSet {
            cachedAgenda = nil
            cachedSearch = nil
        }
    }
    private var cachedAgenda: ReminderAgenda?
    private var cachedSearch: LibrarySearch?

    var reminderAgenda: ReminderAgenda {
        if let cachedAgenda { return cachedAgenda }
        let agenda = ReminderAgenda(data.visibleBenefits)
        cachedAgenda = agenda
        return agenda
    }

    var searchIndex: LibrarySearch {
        if let cachedSearch { return cachedSearch }
        let index = LibrarySearch(library: data, agenda: reminderAgenda)
        cachedSearch = index
        return index
    }

    struct Notice: Identifiable {
        let id = UUID()
        let text: String
        let warning: Bool
    }

    @Published var notice: Notice?

    func announce(_ text: String, warning: Bool = false) {
        notice = Notice(text: text, warning: warning)
    }

    @Published var error: String?
    @Published var cardImportIssue: CardImport.ImportError?
    @Published private(set) var busy = false {
        didSet {
            if !busy && reminderRefreshPending { queueReminderRefresh() }
            if !busy && monthlyReviewPending { queueMonthlyReviewSync() }
        }
    }
    @Published var deepLink: UUID?
    @Published private(set) var writingBenefitNote = false
    lazy var receiptInbox = ReceiptInbox(library: self)

    private let file: URL
    @Published private(set) var reminderState: ReminderSyncState = .inactive
    private var askedForReminders = false
    private let reminderReader: any ReminderReading
    private let bridge: RemindersBridge
    let previewMode: Bool
    private var loadFailed = false
    var canUseNAS: Bool { !previewMode && !loadFailed }
    var creditStorageDirectory: URL { file.deletingLastPathComponent() }
    lazy var nasSync = NASSync(library: self, archive: NASArchive(
        folder: file.deletingLastPathComponent().appendingPathComponent("NAS Backups", isDirectory: true)))
    private var reminderChanges: AnyCancellable?
    private var reminderRefresh: Task<Void, Never>?
    private var reminderRefreshPending = false
    private var monthlyReviewTask: Task<Void, Never>?
    private var monthlyReviewPending = false
    private var noteSyncTask: Task<Void, Never>?
    private var noteAttempts: [UUID: String] = [:]

    init(file: URL? = nil, bridge: RemindersBridge? = nil, reminderReader: (any ReminderReading)? = nil) {
        let environment = ProcessInfo.processInfo.environment
        previewMode = environment["LOOKUP_CARDS_DEMO"] == "1" || CommandLine.arguments.contains("--demo")
            || Bundle.main.object(forInfoDictionaryKey: "LookUpCardsDemo") as? Bool == true
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LookUpCards", isDirectory: true)
        self.file = file ?? directory.appendingPathComponent(previewMode ? "demo.json" : "library.json")
        let bridge = bridge ?? RemindersBridge()
        self.bridge = bridge
        self.reminderReader = reminderReader ?? bridge
        if !previewMode && FileManager.default.fileExists(atPath: self.file.path) {
            do {
                let saved = try JSONDecoder().decode(Library.self, from: Data(contentsOf: self.file))
                data = saved
                var updated = saved
                updated.removeUnavailableMonthlyReviews()
                updated.spending?.moveRecipientMarkersFromMemos()
                for index in updated.cards.indices {
                    updated.cards[index].normalizeImportedName()
                }
                for index in updated.benefits.indices where updated.benefits[index].cardID == nil {
                    let benefit = updated.benefits[index]
                    guard benefit.source != nil, benefit.sourceUnavailable != true else { continue }
                    updated.benefits[index].cardID = CardMatching.card(in: benefit.title, from: updated.cards)?.id
                }
                do { try commit(updated) }
                catch { self.error = "本机档案校对结果暂时无法保存。" }
            } catch {
                loadFailed = true
                self.error = "本机档案暂时无法读取。原档案仍在应用支持文件夹中。"
            }
        }
    }

    func commit(_ proposed: Library) throws {
        guard !loadFailed else { throw Problem.unreadable }
        var next = proposed
        let issuers = next.cards.reduce(into: [UUID: String]()) { $0[$1.id] = $1.displayBank }
        for index in next.benefits.indices {
            guard let id = next.benefits[index].cardID, let issuer = issuers[id], !issuer.isEmpty,
                  next.benefits[index].bank != issuer else { continue }
            next.benefits[index].bank = issuer
        }
        guard next != data else { return }
        if !previewMode {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            // Stage in the same directory so the published file is always a complete, private copy.
            let staging = file.deletingLastPathComponent().appendingPathComponent(".cards-\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: staging) }
            guard FileManager.default.createFile(atPath: staging.path, contents: nil,
                                                 attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try encoder.encode(next).write(to: staging)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
            guard rename(staging.path, file.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        data = next
        queueNoteUpdates()
    }

    func receiveFromNAS(_ next: Library) throws {
        guard canUseNAS, !busy else { throw NASFailure.unavailable }
        let spendingChanged = data.spending != next.spending
        try commit(next)
        if spendingChanged { queueMonthlyReviewSync() }
    }

    func startReminderSync() {
        guard !previewMode, reminderChanges == nil else { return }
        let changes = NotificationCenter.default.publisher(for: RemindersBridge.changeNotification).map { _ in () }
        let periodic = Timer.publish(every: 12, tolerance: 2, on: .main, in: .common).autoconnect().map { _ in () }
        reminderChanges = changes.merge(with: periodic)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.queueReminderRefresh() }
            }
        queueReminderRefresh()
        queueMonthlyReviewSync()
        queueNoteUpdates()
    }

    func exportBenefitNote(_ benefit: Benefit) {
        guard let snapshot = data.benefits.first(where: { $0.id == benefit.id }),
              let note = BenefitNote(snapshot) else { return }
        writeBenefitNote(note, allowCreation: true)
    }

    private func queueNoteUpdates() {
        guard !previewMode, !loadFailed, noteSyncTask == nil,
              data.benefitNoteLinks?.isEmpty == false else { return }
        noteSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self else { return }
            let links = self.data.benefitNoteLinks ?? [:]
            var sources: [UUID: Benefit] = [:]
            for benefit in self.data.benefits where benefit.sourceUnavailable != true {
                let id = benefit.source?.linkedBenefitID ?? benefit.id
                guard links[id] != nil else { continue }
                if let current = sources[id], current.id == id || (benefit.id != id && !current.isCompleted) { continue }
                sources[id] = benefit
            }
            for (id, benefit) in sources {
                guard let note = BenefitNote(benefit), links[id]?.revision != note.revision,
                      self.noteAttempts[id] != note.revision else { continue }
                self.writeBenefitNote(note, allowCreation: false)
            }
            self.noteSyncTask = nil
        }
    }

    private func writeBenefitNote(_ note: BenefitNote, allowCreation: Bool) {
        guard !previewMode, !loadFailed, !writingBenefitNote else { return }
        writingBenefitNote = true
        defer { writingBenefitNote = false }
        noteAttempts[note.id] = note.revision
        do {
            let outcome = try note.sync(previous: data.benefitNoteLinks?[note.id], allowCreation: allowCreation)
            if let link = outcome.link {
                var next = data
                var links = next.benefitNoteLinks ?? [:]
                links[note.id] = link
                next.benefitNoteLinks = links
                try commit(next)
            }
            announce(outcome.label, warning: outcome.link == nil)
        } catch {
            if allowCreation { self.error = error.localizedDescription }
            else { announce("备忘录待同步 · \(error.localizedDescription)", warning: true) }
        }
    }

    func updateSpending(_ change: (inout SpendLedger) -> Void) throws {
        var next = data
        var ledger = next.spending ?? SpendLedger()
        change(&ledger)
        ledger.moveRecipientMarkersFromMemos()
        next.spending = ledger
        try commit(next)
        queueMonthlyReviewSync()
    }

    func enableMonthlyReviews() async {
        guard !busy else { return }
        do {
            var next = data
            var ledger = next.spending ?? SpendLedger()
            ledger.remindersEnabled = true
            next.spending = ledger
            try commit(next)
            await syncMonthlyReviews(interactive: true)
        } catch { self.error = error.localizedDescription }
    }

    private func queueMonthlyReviewSync() {
        guard !previewMode, !loadFailed, bridge.hasAccess, data.spending?.remindersEnabled == true else { return }
        monthlyReviewPending = true
        guard !busy, monthlyReviewTask == nil else { return }
        monthlyReviewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self else { return }
            self.monthlyReviewTask = nil
            guard !self.busy, self.monthlyReviewPending else { return }
            self.monthlyReviewPending = false
            await self.syncMonthlyReviews(interactive: false)
        }
    }

    private func reviewDraft(_ month: SpendMonth, current: Benefit?, source: ReminderSnapshot?) -> ReminderDraft {
        let ledger = data.spending ?? SpendLedger()
        let entries = ledger.entries.filter { $0.isPaid && SpendMonth($0.date) == month }
        var title = "月度消费｜\(month.id) 核对奖励"
        if !entries.isEmpty || ledger.manualProgress?.isEmpty == false {
            let goals = SpendCatalog(library: data, month: month).goals.filter { !$0.carryover && !$0.meters.isEmpty }
            if !goals.isEmpty && (!entries.isEmpty || goals.contains { $0.progress.checkpoint != nil }) {
                title += " · \(goals.filter(\.ready).count)/\(goals.count) 达标"
            }
            let cny = entries.filter { $0.currency == .cny }.total
            let hkd = entries.filter { $0.currency == .hkd }.total
            let label = goals.contains { $0.progress.checkpoint != nil } ? "逐笔 " : ""
            if cny > 0 && hkd == 0 { title += " · \(label)\(SpendMoney.label(cny))" }
            if hkd > 0 && cny == 0 { title += " · \(label)\(SpendMoney.label(hkd, .hkd))" }
        }
        let calendar = SpendMonth.calendar
        let due = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: month.year,
                                 month: month.month, day: 25, hour: 9, minute: 0, second: 0)
        return ReminderDraft(id: source?.id ?? current?.reminderID, externalID: source?.externalID,
                             title: title, benefitID: month.reviewID,
                             dueDateComponents: source.map(\.dueDateComponents) ?? due, expected: source)
    }

    private func syncMonthlyReviews(interactive: Bool) async {
        guard !busy, !previewMode, !loadFailed, data.spending?.remindersEnabled == true else { return }
        busy = true
        defer { busy = false }
        do {
            let snapshots = try await bridge.fetch(refreshStore: true)
            try reconcileReminders(snapshots)
            let byMonth = Dictionary(grouping: snapshots) { $0.linkedBenefitID }
            for month in SpendMonth.supported {
                guard data.suppressedMonthlyReviewIDs?.contains(month.reviewID) != true else { continue }
                let current = data.benefits.first { $0.id == month.reviewID }
                let candidates = byMonth[month.reviewID] ?? []
                let source = candidates.first ?? current?.source
                guard candidates.count <= 1, current?.sourceUnavailable != true,
                      current?.isCompleted != true, source?.isCompleted != true,
                      month >= SpendMonth.current || source != nil else { continue }
                let draft = reviewDraft(month, current: current, source: source)
                guard source?.title != draft.title || source?.linkedBenefitID != month.reviewID else { continue }
                let saved = try await bridge.save(draft)
                var review = current ?? Benefit(id: month.reviewID, category: .spending)
                review.title = draft.title
                review.reminderTitle = draft.title
                review.details = "打开月度消费查看达标进度、手填累计和大额流水。确认当期活动和奖励后勾选。"
                review.detailsEdited = true
                review.isCondensed = true
                Self.apply(saved, to: &review, cards: data.cards)
                try setBenefit(review)
            }
            if interactive { announce("已同步月度核对提醒") }
        } catch {
            if interactive { self.error = "消费记录已保存在本机。\(error.localizedDescription)" }
            else { announce("月度提醒待同步", warning: true) }
        }
    }

    private var hasReminderHistory: Bool {
        data.lastImport != nil || data.benefits.contains { $0.source != nil || $0.reminderID != nil }
    }

    private func setReminderState(_ state: ReminderSyncState) {
        if reminderState != state { reminderState = state }
    }

    func queueReminderRefresh() {
        guard !previewMode, !loadFailed, hasReminderHistory || reminderState != .inactive else { return }
        switch reminderReader.access {
        case .blocked:
            setReminderState(.blocked)
            return
        case .undetermined:
            setReminderState(.needsApproval)
            // An update can require fresh approval. Only ask automatically if
            // this Mac has already linked reminders and the app is in front.
            guard hasReminderHistory, !askedForReminders, NSApp?.isActive == true else { return }
        case .granted:
            if reminderState == .inactive { setReminderState(.waiting) }
        }
        reminderRefreshPending = true
        guard !busy, reminderRefresh == nil else { return }
        reminderRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard let self else { return }
            self.reminderRefresh = nil
            guard !self.busy, self.reminderRefreshPending else { return }
            self.reminderRefreshPending = false
            await self.refreshReminders(interactive: false)
        }
    }

    func importReminders() async {
        await refreshReminders(interactive: true)
    }

    private func refreshReminders(interactive: Bool) async {
        guard !busy, !previewMode, !loadFailed else { return }
        if reminderReader.access == .undetermined {
            guard interactive || (hasReminderHistory && !askedForReminders && NSApp?.isActive == true) else {
                setReminderState(.needsApproval)
                return
            }
            askedForReminders = true
        }
        busy = true
        defer { busy = false }
        do {
            let snapshots = try await reminderReader.fetch(refreshStore: true)
            // A revoked permission must not turn a valid library into an empty list.
            guard reminderReader.access == .granted else { throw RemindersBridgeError.noAccess }
            try reconcileReminders(snapshots, recordCheck: interactive)
            if interactive {
                announce("已读取 \(data.activeImported) 条待办、\(data.completeImported) 条已完成提醒")
            }
        } catch {
            switch reminderReader.access {
            case .undetermined: setReminderState(.needsApproval)
            case .blocked: setReminderState(.blocked)
            case .granted: setReminderState(.failed(error.localizedDescription))
            }
            if interactive { self.error = error.localizedDescription }
        }
    }

    func reconcileReminders(_ snapshots: [ReminderSnapshot], recordCheck: Bool = false) throws {
        let now = Date()
        var next = data.reconciling(snapshots)
        if recordCheck || next != data { next.lastImport = now }
        try commit(next)
        setReminderState(.checked(now))
    }

    func importCards() async {
        guard !busy, !previewMode else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await CardImport.load()
            var next = data
            var failed = result.failedCount
            for incoming in result.cards {
                let index = next.cards.firstIndex { $0.sourceID == incoming.itemID }
                var card = index.map { next.cards[$0] } ?? Card()
                card.sourceID = incoming.itemID
                card.type = incoming.kind
                card.name = incoming.name.isEmpty ? incoming.title : incoming.name
                let bank = CardMatching.bank(in: incoming.bank)
                card.bank = bank.isEmpty ? incoming.bank : bank
                card.normalizeImportedName()
                if let network = incoming.network { card.network = network }
                if let expiry = incoming.expiry { card.expiry = expiry }
                if let annualFee = incoming.annualFee { card.annualFee = annualFee }
                if let creditLimit = incoming.creditLimit { card.creditLimit = creditLimit }
                if let number = incoming.number {
                    do {
                        try CardKeychain.store(number: number, isFor: card.id.uuidString)
                        card.lastFour = String(number.filter(\.isNumber).suffix(4))
                        card.tailOnly = nil
                    } catch { failed += 1 }
                }
                if let index { next.cards[index] = card } else { next.cards.append(card) }
            }
            for index in next.benefits.indices where next.benefits[index].cardID == nil {
                let benefit = next.benefits[index]
                next.benefits[index].cardID = CardMatching.card(in: benefit.sourceTitle ?? benefit.title,
                                                                from: next.cards)?.id
            }
            try commit(next)
            let creditCount = result.cards.count(where: { $0.kind == .credit })
            let debitCount = result.cards.count - creditCount
            let summary = "已读取 \(creditCount) 张信用卡、\(debitCount) 张储蓄卡"
            announce(failed == 0 ? summary : "\(summary)，有 \(failed) 项未能完整读取或写入钥匙串", warning: failed != 0)
        } catch let issue as CardImport.ImportError {
            cardImportIssue = issue
        } catch { self.error = error.localizedDescription }
    }

    func checkCardConnection() async {
        guard !busy, !previewMode else { return }
        busy = true
        defer { busy = false }
        do {
            let count = try await CardImport.checkConnection()
            announce("1Password 已连接 · 找到 \(count) 条卡片记录")
        } catch let issue as CardImport.ImportError {
            cardImportIssue = issue
        } catch { self.error = error.localizedDescription }
    }

    func saveCard(_ updated: Card, number: String?) async throws {
        var card = updated
        if let number {
            let digits = number.filter(\.isNumber)
            if !previewMode {
                if digits.isEmpty { try CardKeychain.removeNumber(for: card.id.uuidString) }
                else { try CardKeychain.store(number: number, isFor: card.id.uuidString) }
            }
            card.lastFour = String(digits.suffix(4))
            card.tailOnly = nil
        }
        var next = data
        if let index = next.cards.firstIndex(where: { $0.id == card.id }) { next.cards[index] = card }
        else { next.cards.append(card) }
        try commit(next)
        announce("已保存卡片")
    }

    func number(for card: Card) throws -> String? {
        if previewMode { return nil }
        return try CardKeychain.number(for: card.id.uuidString)
    }

    func saveBank(_ edited: BankProfile) throws {
        var profile = edited
        profile.name = BankBrand.displayName(for: profile.name)
        guard !profile.name.isEmpty else { throw Problem.bankName }
        var next = data
        var profiles = next.bankProfiles ?? []
        guard !profiles.contains(where: { $0.id != profile.id && $0.name.caseInsensitiveCompare(profile.name) == .orderedSame }) else {
            throw Problem.duplicateBank
        }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            let old = profiles[index].name
            profiles[index] = profile
            if old != profile.name {
                for index in next.cards.indices where next.cards[index].displayBank == old {
                    next.cards[index].bank = profile.name
                }
                for index in next.benefits.indices where BankBrand.displayName(for: next.benefits[index].bank) == old {
                    next.benefits[index].bank = profile.name
                }
                if var spending = next.spending {
                    for index in spending.entries.indices where spending.entries[index].bankHint == old {
                        spending.entries[index].bankHint = profile.name
                    }
                    next.spending = spending
                }
            }
        } else { profiles.append(profile) }
        next.bankProfiles = profiles
        try commit(next)
    }

    nonisolated static func editedBenefit(_ updated: Benefit, replacing old: Benefit?) -> Benefit {
        var benefit = updated
        if let old, old.title != benefit.title { benefit.reminderTitle = nil }
        let changedTime = old?.schedule.date != benefit.schedule.date || old?.schedule.hasTime != benefit.schedule.hasTime
        if changedTime { benefit.schedule.components = nil }
        benefit.detailsEdited = old?.details != benefit.details || (old?.detailsEdited ?? false)
        benefit.localScheduleOverride = benefit.source != nil && (old?.schedule != benefit.schedule || benefit.localScheduleOverride)
        benefit.localTitleOverride = benefit.source != nil && (old?.title != benefit.title || benefit.localTitleOverride)
        return benefit
    }

    // An editor holds a value copy. Never put that copy's EventKit state back
    // into the library after a later refresh or a move to the next occurrence.
    nonisolated static func checkedBenefitEdit(_ updated: Benefit, replacing current: Benefit?, publish: Bool) throws -> Benefit {
        var draft = updated
        if !publish, let current {
            // Only completion can be rebased safely. Other source changes can
            // affect the title, notes or date the user is currently editing.
            draft.isCompleted = current.isCompleted
            draft.source?.isCompleted = current.source?.isCompleted ?? current.isCompleted
            draft.source?.completionDate = current.source?.completionDate
        }
        guard draft.source == current?.source, draft.reminderID == current?.reminderID,
              draft.sourceUnavailable == current?.sourceUnavailable, draft.linked == current?.linked,
              draft.isCompleted == (current?.isCompleted ?? false) else {
            throw Problem.staleBenefit
        }
        if publish {
            guard draft.sourceUnavailable != true,
                  draft.source != nil || (draft.reminderID == nil && draft.linked != true) else {
                throw RemindersBridgeError.itemMissing
            }
            // Creating a reminder always creates a pending item.
            if draft.source == nil && draft.isCompleted { throw Problem.completedLocal }
        }
        return editedBenefit(draft, replacing: current)
    }

    func saveBenefit(_ updated: Benefit, publish: Bool) async throws {
        guard !busy else { throw RemindersBridgeError.writeInProgress }
        var benefit = try Self.checkedBenefitEdit(updated, replacing: data.benefits.first { $0.id == updated.id },
                                                  publish: publish && !previewMode)
        try setBenefit(benefit)
        if publish && !previewMode {
            busy = true
            defer { busy = false }
            let previous = benefit.source.map(Self.schedule)
            let recurrence = previous?.repeatRules == benefit.schedule.repeatRules ? nil : benefit.schedule.repeatRules.map(Self.reminderRepeat)
            let due = Self.components(benefit.schedule)
            let source: ReminderSnapshot
            do {
                source = try await bridge.save(ReminderDraft(id: benefit.source?.id ?? benefit.reminderID,
                    externalID: benefit.source?.externalID, title: benefit.shortTitle,
                    benefitID: benefit.source?.linkedBenefitID ?? benefit.id,
                    dueDateComponents: due, recurrence: recurrence, expected: benefit.source))
            } catch {
                if benefit.source != nil { queueReminderRefresh() }
                throw Problem.sync(error.localizedDescription)
            }
            benefit.localTitleOverride = false
            benefit.localScheduleOverride = false
            Self.apply(source, to: &benefit, cards: data.cards)
            try setBenefit(benefit)
        }
        announce(publish && !previewMode ? "已保存并同步提醒" : "已保存权益")
    }

    func simplify(_ benefit: Benefit) async {
        guard !busy, !previewMode, let original = benefit.source, !benefit.isCompleted else { return }
        busy = true
        defer { busy = false }
        do {
            try await simplifyItem(benefit, original: original)
            announce("已精简提醒事项中的文字")
        } catch { self.error = error.localizedDescription }
    }

    func simplifyAll() async {
        guard !busy, !previewMode else { return }
        busy = true
        defer { busy = false }
        var done = 0
        var issues = 0
        for benefit in data.benefits where !benefit.isCompleted && !benefit.isCondensed && benefit.sourceUnavailable != true {
            guard let source = benefit.source, !source.notes.isEmpty else { continue }
            do {
                try await simplifyItem(benefit, original: source)
                done += 1
            } catch { issues += 1 }
        }
        announce(issues == 0 ? "已精简 \(done) 条提醒" : "已精简 \(done) 条 · \(issues) 条请重读后再试", warning: issues != 0)
    }

    private func simplifyItem(_ benefit: Benefit, original: ReminderSnapshot) async throws {
        try data.checkReminderAction(benefit)
        var next = benefit
        next.archiveNotes = next.archiveNotes ?? original.notes
        next.archiveTitle = next.archiveTitle ?? original.title
        // Save the exact text before replacing the iCloud reminder's display copy.
        try setBenefit(next)
        let updated = try await bridge.simplify(original, title: benefit.shortTitle,
                                                benefitID: original.linkedBenefitID ?? benefit.id)
        next.isCondensed = true
        Self.apply(updated, to: &next, cards: data.cards)
        try setBenefit(next)
    }

    func mark(_ benefit: Benefit) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try data.checkReminderAction(benefit)
            let completed = !benefit.isCompleted
            if let original = benefit.source, !previewMode {
                _ = try await bridge.markCompleted(for: original, completed: completed)
                do {
                    try await reconcileReminders(bridge.fetch(refreshStore: true))
                } catch {
                    announce("已写入提醒事项，正在等待状态同步", warning: true)
                    queueReminderRefresh()
                    return
                }
            } else {
                var next = benefit
                next.isCompleted = completed
                try setBenefit(next)
            }
            announce(completed ? "已完成" : "已重新打开")
        } catch {
            queueReminderRefresh()
            self.error = error.localizedDescription
        }
    }

    func deleteBenefit(_ benefit: Benefit) async throws {
        guard !loadFailed else { throw Problem.unreadable }
        guard !busy else { throw RemindersBridgeError.writeInProgress }
        guard let current = data.benefits.first(where: { $0.id == benefit.id }) else { return }
        guard current == benefit else { throw RemindersBridgeError.deletionChanged }
        busy = true
        defer { busy = false }
        var removedFromReminders = false
        if !previewMode, current.sourceUnavailable != true {
            if let original = current.source {
                do { removedFromReminders = try await bridge.delete(original) }
                catch {
                    queueReminderRefresh()
                    throw error
                }
            } else if current.reminderID != nil {
                throw RemindersBridgeError.itemMissing
            }
        }
        var next = data
        if SpendMonth.fromReview(current.id) != nil {
            next.suppressedMonthlyReviewIDs = (next.suppressedMonthlyReviewIDs ?? []).union([current.id])
        }
        next.benefits.removeAll { $0.id == current.id }
        if current.source != nil, current.sourceUnavailable != true {
            if current.isCompleted { next.completeImported = max(0, next.completeImported - 1) }
            else { next.activeImported = max(0, next.activeImported - 1) }
        }
        do { try commit(next) }
        catch {
            if removedFromReminders {
                queueReminderRefresh()
                throw Problem.deletedRemotely
            }
            throw error
        }
        announce(removedFromReminders ? "已删除权益及对应的 Apple 提醒" : "已删除本机权益")
    }

    func undoSimplify(_ benefit: Benefit) async {
        guard !busy, !previewMode, benefit.isCondensed, let source = benefit.source else { return }
        busy = true
        defer { busy = false }
        do {
            try data.checkReminderAction(benefit)
            let original = try await bridge.restore(source, title: benefit.archiveTitle ?? benefit.sourceTitle ?? benefit.title,
                notes: benefit.archiveNotes ?? benefit.details)
            var next = benefit
            next.isCondensed = false
            Self.apply(original, to: &next, cards: data.cards)
            try setBenefit(next)
            announce("已把完整备注写回提醒事项")
        } catch { self.error = error.localizedDescription }
    }

    func open(_ url: URL) {
        guard let id = ReminderLink.benefitID(url) else { return }
        let active = data.benefits.filter {
            !$0.isCompleted && $0.sourceUnavailable != true
                && ($0.id == id || $0.source?.linkedBenefitID == id)
        }
        deepLink = active.min { ($0.schedule.date ?? .distantFuture) < ($1.schedule.date ?? .distantFuture) }?.id ?? id
    }

    private func setBenefit(_ benefit: Benefit) throws {
        var next = data
        if let index = next.benefits.firstIndex(where: { $0.id == benefit.id }) { next.benefits[index] = benefit }
        else { next.benefits.append(benefit) }
        try commit(next)
    }

    static func apply(_ source: ReminderSnapshot, to benefit: inout Benefit, cards: [Card]) {
        benefit.reminderID = source.id
        benefit.source = source
        benefit.sourceUnavailable = nil
        if benefit.sourceTitle == nil { benefit.sourceTitle = source.title }
        benefit.isCompleted = source.isCompleted
        if !benefit.localScheduleOverride { benefit.schedule = schedule(source) }
        if source.linkedBenefitID != nil && (source.notes.isEmpty || source.notes.hasPrefix(ReminderLink.notesPrefix)) {
            benefit.isCondensed = true
        }
        if !benefit.isCondensed && !benefit.detailsEdited { benefit.details = source.notes }
        if !benefit.localTitleOverride && !benefit.isCondensed && !source.title.isEmpty { benefit.title = source.title }
        if benefit.bank.isEmpty { benefit.bank = CardMatching.bank(in: benefit.title) }
        if benefit.cardID == nil { benefit.cardID = CardMatching.card(in: benefit.title, from: cards)?.id }
    }

    private static func schedule(_ source: ReminderSnapshot) -> Schedule {
        Schedule(date: source.dueDate, hasTime: source.dueDateComponents?.hour != nil,
                 repeatRules: source.recurrence.map { rule in
                    RepeatRule(frequency: Frequency(rawValue: rule.period.rawValue) ?? .daily, interval: rule.interval,
                               weekdays: rule.weekdays.map(\.day), monthDays: rule.monthDays, end: rule.endDate,
                               count: rule.occurrenceCount, weekdayOrdinals: rule.weekdays.map(\.weekNumber),
                               months: rule.months, weekOfYear: rule.yearWeeks, dayOfYear: rule.yearDays,
                               positions: rule.positions, firstWeekday: rule.firstWeekday)
                 }, components: source.dueDateComponents)
    }

    private static func components(_ schedule: Schedule) -> DateComponents? {
        if let original = schedule.components { return original }
        guard let date = schedule.date else { return nil }
        let calendar = Calendar.current
        let fields: Set<Calendar.Component> = schedule.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
        var components = calendar.dateComponents(fields, from: date)
        components.calendar = calendar
        if schedule.hasTime { components.timeZone = calendar.timeZone }
        return components
    }

    private static func reminderRepeat(_ rule: RepeatRule) -> ReminderRepeat {
        ReminderRepeat(period: ReminderRepeat.Period(rawValue: rule.frequency.rawValue) ?? .daily, interval: rule.interval,
                       weekdays: rule.weekdays.enumerated().map { index, day in
                           .init(day: day, weekNumber: rule.weekdayOrdinals.indices.contains(index) ? rule.weekdayOrdinals[index] : 0)
                       }, monthDays: rule.monthDays, months: rule.months, yearWeeks: rule.weekOfYear,
                       yearDays: rule.dayOfYear, positions: rule.positions, firstWeekday: rule.firstWeekday,
                       endDate: rule.end, occurrenceCount: rule.count)
    }

    private enum Problem: LocalizedError {
        case unreadable
        case deletedRemotely
        case staleBenefit
        case completedLocal
        case sync(String)
        case bankName
        case duplicateBank
        var errorDescription: String? {
            switch self {
            case .unreadable: "本机档案无法读取，无法保存本次更改。"
            case .deletedRemotely: "对应的 Apple 提醒已删除。本机档案保存失败，请重试清理本机记录。"
            case .staleBenefit: "编辑期间提醒已更新。请保留输入，重新打开最新的权益后再编辑。"
            case .completedLocal: "这项权益已完成。如需创建待办提醒，请先重新打开这项权益。"
            case .sync(let reason): "权益已存到本机。Apple 提醒事项同步失败。\(reason)"
            case .bankName: "请输入银行名称。"
            case .duplicateBank: "该银行已添加。可在银行页面编辑已有资料。"
            }
        }
    }
}
