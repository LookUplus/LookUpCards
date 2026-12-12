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
}
