import Foundation

@MainActor
func checkReminderRegression() throws {
    let link = UUID()
    func occurrence(_ id: String, day: Int, completed: Bool = false, repeats: Bool = false) -> ReminderSnapshot {
        let due = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2030, month: 1, day: day)
        return ReminderSnapshot(id: id, externalID: "synthetic-series", title: "测试权益", notes: "",
                                url: ReminderLink.url(for: link), dueDateComponents: due,
                                startDateComponents: nil, completionDate: nil, isCompleted: completed,
                                priority: 0, recurrence: repeats ? [ReminderRepeat(period: .monthly)] : [], alarms: [])
    }

    // Changing a one-off's date and local EventKit identifier keeps the app's metadata.
    let original = occurrence("initial", day: 1)
    var local = Library().reconciling([original])
    local.benefits[0].details = "本地补充说明"
    local.benefits[0].detailsEdited = true
    let moved = occurrence("replacement", day: 2, completed: true)
    let synced = local.reconciling([moved])
    precondition(synced.benefits.count == 1)
    let result = synced.benefits[0]
    precondition(result.id == link && result.reminderID == moved.id && result.isCompleted)
    precondition(result.details == "本地补充说明" && result.sourceUnavailable != true)
    precondition(synced.reconciling([moved]) == synced)
    do {
        _ = try original.exactDeletionTarget(in: [moved])
        preconditionFailure("A stale delete must not remove the local record of a rescheduled reminder.")
    } catch RemindersBridgeError.deletionChanged {}

    // A recurring series can share both identifiers while its individual periods are distinct.
    let past = occurrence("history", day: 1, completed: true)
    let active = occurrence("current", day: 2, repeats: true)
    let series = Library().reconciling([past, active])
    precondition(series.benefits.first { $0.id == link }?.reminderID == active.id)
    let following = occurrence("following", day: 3, repeats: true)
    let next = series.reconciling([past, following])
    precondition(next.benefits.count == 3)
    precondition(next.benefits.first { $0.reminderID == past.id }?.isCompleted == true)
    precondition(next.benefits.first { $0.reminderID == active.id }?.sourceUnavailable == true)
    precondition(next.benefits.first { $0.reminderID == following.id }?.isCompleted == false)
    let nextAgenda = ReminderAgenda(next.visibleBenefits)
    precondition(nextAgenda.upcoming.map(\.reminderID) == [following.id])
    precondition(nextAgenda.missingSources.map(\.reminderID) == [active.id])

    // A missing Apple reminder can be inspected and restored without losing its
    // local rule, and a local-only benefit stays actionable without a source.
    let card = Card(name: "测试卡", bank: "测试银行")
    let localOnly = Benefit(title: "本机事项")
    local.cards = [card]
    local.benefits[0].cardID = card.id
    local.benefits[0].spendingRule = BenefitSpendingRule(amount: 120_000)
    local.benefits.append(localOnly)
    let missing = local.reconciling([])
    let missingAgenda = ReminderAgenda(missing.visibleBenefits)
    precondition(missingAgenda.upcoming.map(\.id) == [localOnly.id])
    precondition(missingAgenda.missingSources.map(\.id) == [link])
    precondition(LibrarySearch(library: missing, agenda: missingAgenda)
        .results(for: "本地补充说明").benefits.map(\.id) == [link])
    precondition(SpendCatalog(library: missing, month: SpendMonth(year: 2027, month: 1))
        .goals.contains { $0.benefitID == link })
    let restored = missing.reconciling([original])
    let restoredAgenda = ReminderAgenda(restored.visibleBenefits)
    precondition(restoredAgenda.missingSources.isEmpty)
    precondition(Set(restoredAgenda.upcoming.map(\.id)) == [link, localOnly.id])
    precondition(restored.benefits.first { $0.id == link }?.spendingRule == local.benefits[0].spendingRule)
    let completedMissing = synced.reconciling([])
    precondition(completedMissing.visibleBenefits.first?.isCompleted == true)
    precondition(ReminderAgenda(completedMissing.visibleBenefits).missingSources.isEmpty)
    do {
        try following.verifyOccurrence(matches: active)
        preconditionFailure("A stale notes edit must not write to the following period.")
    } catch RemindersBridgeError.occurrenceChanged {}

    // A form may stay open while Apple completes or reopens the same item.
    // A local edit keeps the new state, but never republishes an old snapshot.
    let before = Library().reconciling([original])
    var draft = before.benefits[0]
    draft.details = "从编辑器保留的细则"
    var finished = original
    finished.isCompleted = true
    finished.completionDate = Date(timeIntervalSinceReferenceDate: 810_000_000)
    let after = before.reconciling([finished])
    let done = after.benefits[0]
    let saved = try CardLibrary.checkedBenefitEdit(draft, replacing: done, publish: false)
    precondition(saved.details == draft.details && saved.detailsEdited && saved.isCompleted)
    precondition(saved.source == finished && saved.reminderID == finished.id)
    let reopened = after.reconciling([original])
    let open = try CardLibrary.checkedBenefitEdit(done, replacing: reopened.benefits[0], publish: false)
    precondition(!open.isCompleted && open.source == original)
    func rejects(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("A stale editor or action must not overwrite a reminder.") }
        catch {}
    }
    rejects { _ = try CardLibrary.checkedBenefitEdit(draft, replacing: done, publish: true) }
    rejects { _ = try CardLibrary.checkedBenefitEdit(draft, replacing: result, publish: false) }
    rejects { _ = try CardLibrary.checkedBenefitEdit(draft, replacing: nil, publish: false) }
    rejects { _ = try CardLibrary.checkedBenefitEdit(draft, replacing: missing.benefits[0], publish: false) }
    let advanced = before.reconciling([occurrence(original.id, day: 2, repeats: true)])
    rejects { _ = try CardLibrary.checkedBenefitEdit(draft, replacing: advanced.benefits[0], publish: false) }
    rejects { try after.checkReminderAction(before.benefits[0]) }
    rejects { try reopened.checkReminderAction(done) }
    rejects { try advanced.checkReminderAction(before.benefits[0]) }
    rejects { try missing.checkReminderAction(missing.benefits[0]) }
    rejects { try Library().checkReminderAction(done) }
    try after.checkReminderAction(done)
    try reopened.checkReminderAction(open)
    try missing.checkReminderAction(localOnly)
    let newBenefit = try CardLibrary.checkedBenefitEdit(localOnly, replacing: nil, publish: true)
    precondition(newBenefit.source == nil && newBenefit.id == localOnly.id)
    var remoteOnly = localOnly
    remoteOnly.linked = true
    rejects { try Library(benefits: [remoteOnly]).checkReminderAction(remoteOnly) }
    rejects { _ = try CardLibrary.checkedBenefitEdit(remoteOnly, replacing: remoteOnly, publish: true) }
    var localDone = localOnly
    localDone.isCompleted = true
    rejects { _ = try CardLibrary.checkedBenefitEdit(localDone, replacing: localDone, publish: true) }
}

@MainActor
private final class FixtureReminderReader: ReminderReading {
    var access: ReminderAccess = .granted
    var rows: [ReminderSnapshot] = []
    var failure = false
    var reads = 0

    func fetch(refreshStore: Bool) async throws -> [ReminderSnapshot] {
        precondition(refreshStore)
        reads += 1
        guard access == .granted else { throw RemindersBridgeError.noAccess }
        guard !failure else { throw RemindersBridgeError.fetchFailed }
        return rows
    }
}

@MainActor
func checkAutomaticReminders(in folder: URL) async throws {
    let source = FixtureReminderReader()
    let file = folder.appendingPathComponent("reminder-sync.json")
    let app = CardLibrary(file: file, reminderReader: source)
    let link = UUID()
    func occurrence(_ id: String, _ day: Int, done: Bool) -> ReminderSnapshot {
        ReminderSnapshot(id: id, title: "示例周提醒", notes: "", url: ReminderLink.url(for: link),
            dueDateComponents: DateComponents(calendar: Calendar(identifier: .gregorian), year: 2030, month: 3, day: day),
            isCompleted: done, priority: 0, recurrence: done ? [] : [ReminderRepeat(period: .weekly)], alarms: [])
    }
    func refresh() async throws {
        let before = source.reads
        app.queueReminderRefresh()
        app.queueReminderRefresh()
        for _ in 0..<150 {
            if source.reads > before && !app.busy { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(source.reads == before + 1 && !app.busy)
    }

    source.rows = [occurrence("series", 1, done: false)]
    app.queueReminderRefresh()
    precondition(app.reminderState == .inactive && source.reads == 0)
    await app.importReminders()
    precondition(app.data.activeImported == 1 && app.data.completeImported == 0)
    let initial = app.data
    _ = app.reminderAgenda
    source.access = .blocked
    app.queueReminderRefresh()
    precondition(app.reminderState == .blocked && app.data == initial && source.reads == 1)
    source.access = .undetermined
    app.queueReminderRefresh()
    precondition(app.reminderState == .needsApproval && source.reads == 1)
    source.access = .granted
    source.failure = true
    try await refresh()
    guard case .failed = app.reminderState else { preconditionFailure("Failed fetch not visible") }
    precondition(app.data == initial && app.error == nil)
    // EventKit advances the existing identifier while returning completed
    // occurrences with new identifiers, including multiple weeks offline.
    source.failure = false
    source.rows = [occurrence("week2", 8, done: true), occurrence("series", 15, done: false),
                   occurrence("week1", 1, done: true)]
    try await refresh()
    guard case .checked = app.reminderState else { preconditionFailure("Missing successful read") }
    precondition(app.data.activeImported == 1 && app.data.completeImported == 2)
    precondition(app.reminderAgenda.upcoming.map(\.id) == [link])
    precondition(app.reminderAgenda.upcoming.first?.source == source.rows[1])
    let first = app.data
    let projection = try SyncDocument(library: first)
    precondition(projection.benefits.allSatisfy { $0.linked == true && $0.source == nil })
    precondition(projection.benefits.filter(\.isCompleted).count == 2)
    try await refresh()
    precondition(app.data == first)
    let fromDisk = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file))
    precondition(fromDisk == first)
}
