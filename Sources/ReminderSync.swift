import Foundation

enum ReminderAccess {
    case granted, undetermined, blocked
}

@MainActor
protocol ReminderReading {
    var access: ReminderAccess { get }
    func fetch(refreshStore: Bool) async throws -> [ReminderSnapshot]
}

// This belongs to this Mac, not to the shared archive. A successful NAS sync
// says nothing about how recently EventKit returned a usable list.
enum ReminderSyncState: Equatable {
    case inactive, waiting, needsApproval, blocked, failed(String), checked(Date)

    var needsAttention: Bool {
        switch self {
        case .needsApproval, .blocked, .failed: true
        default: false
        }
    }

    var summary: String {
        switch self {
        case .inactive: "尚未连接"
        case .waiting: "等待核对"
        case .needsApproval: "点击允许访问"
        case .blocked: "请检查系统权限"
        case .failed: "读取失败 · 点击重试"
        case .checked(let date):
            "已核对 · " + date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .numeric,
                                       time: .shortened)
        }
    }

    var help: String {
        switch self {
        case .failed(let message): message
        case .blocked: RemindersBridgeError.noAccess.localizedDescription
        case .needsApproval: "允许读取 Apple 提醒事项的 Credit Card 清单后，将继续同步完成状态。"
        default: "立即核对 Credit Card 清单中的完成状态和提醒日期。"
        }
    }
}

struct ReminderAgenda {
    struct Series {
        let first: Benefit
        let continuation: Benefit
        let firstOccurrences: Int
    }

    let upcoming: [Benefit]
    let missingSources: [Benefit]
    let seriesByFirstID: [UUID: Series]
    let continuationIDs: Set<UUID>

    init(_ benefits: [Benefit]) {
        let incomplete = benefits.filter { !$0.isCompleted }
        let pending = incomplete.filter { $0.sourceUnavailable != true }
        missingSources = incomplete.filter { $0.sourceUnavailable == true }.sorted(by: Self.byDate)
        let linked = pending.compactMap { benefit -> (UUID, Benefit)? in
            guard !benefit.localScheduleOverride,
                  let id = benefit.source?.linkedBenefitID, benefit.schedule.date != nil else { return nil }
            return (id, benefit)
        }
        let eligible = Dictionary(grouping: linked, by: \.0)
        var seriesByFirstID: [UUID: Series] = [:]
        var continuationIDs = Set<UUID>()
        for group in eligible.values {
            let members = group.map(\.1)
            guard let series = Self.makeSeries(members) else { continue }
            seriesByFirstID[series.first.id] = series
            continuationIDs.formUnion(members.map(\.id).filter { $0 != series.first.id })
        }
        upcoming = pending.filter { !continuationIDs.contains($0.id) }.sorted(by: Self.byDate)
        self.seriesByFirstID = seriesByFirstID
        self.continuationIDs = continuationIDs
    }

    private static func byDate(_ a: Benefit, _ b: Benefit) -> Bool {
        let first = a.schedule.date ?? .distantFuture
        let second = b.schedule.date ?? .distantFuture
        if first == second { return a.title.localizedCompare(b.title) == .orderedAscending }
        return first < second
    }

    private static func makeSeries(_ members: [Benefit]) -> Series? {
        let repeating = members.filter { !$0.schedule.repeatRules.isEmpty }
        guard members.count > 1, repeating.count == 1, let continuation = repeating.first,
              let series = continuation.source, let due = series.dueDateComponents, let day = due.day,
              (1...28).contains(day), series.recurrence.count == 1, let rule = series.recurrence.first,
              rule.period == .monthly, rule.interval > 0,
              rule.monthDays.isEmpty || rule.monthDays == [day],
              rule.weekdays.isEmpty, rule.months.isEmpty, rule.yearWeeks.isEmpty,
              rule.yearDays.isEmpty, rule.positions.isEmpty else { return nil }

        let ordered = members.sorted { ($0.schedule.date ?? .distantFuture) < ($1.schedule.date ?? .distantFuture) }
        guard ordered.last?.id == continuation.id, let first = ordered.first else { return nil }
        for (current, next) in zip(ordered, ordered.dropFirst()) {
            guard let original = current.source, original.recurrence.isEmpty,
                  original.title == series.title, original.notes == series.notes, original.url == series.url,
                  original.priority == series.priority, original.alarms == series.alarms,
                  current.title == continuation.title, current.details == continuation.details,
                  current.cardID == continuation.cardID, current.bank == continuation.bank,
                  current.category == continuation.category, current.renewal == continuation.renewal,
                  current.target == continuation.target, current.progress == continuation.progress,
                  current.progressUnit == continuation.progressUnit, current.spendingRule == continuation.spendingRule,
                  let start = original.dueDateComponents, let following = next.source?.dueDateComponents,
                  follows(start, following, interval: rule.interval) else { return nil }
        }
        return Series(first: first, continuation: continuation, firstOccurrences: ordered.count - 1)
    }

    private static func follows(_ first: DateComponents, _ next: DateComponents, interval: Int) -> Bool {
        guard let firstYear = first.year, let firstMonth = first.month,
              let nextYear = next.year, let nextMonth = next.month,
              first.day == next.day, first.hour == next.hour, first.minute == next.minute,
              first.second == next.second,
              (first.timeZone ?? first.calendar?.timeZone) == (next.timeZone ?? next.calendar?.timeZone) else { return false }
        return (nextYear - firstYear) * 12 + nextMonth - firstMonth == interval
    }
}

// Local EventKit identifiers can change after an account refresh. Both a deep link
// and an external identifier may be shared by multiple occurrences in a series.
private enum ReminderIdentity: Hashable {
    case benefit(UUID), external(String)

    static func keys(link: UUID?, external: String?) -> [Self] {
        var keys: [Self] = []
        if let link { keys.append(.benefit(link)) }
        if let external, !external.isEmpty { keys.append(.external(external)) }
        return keys
    }
}

extension Library {
    /// An action targets the exact occurrence and completion state the user saw.
    /// A remote-only link is not permission to flip a local flag independently.
    func checkReminderAction(_ displayed: Benefit) throws {
        guard let current = benefits.first(where: { $0.id == displayed.id }),
              current.sourceUnavailable != true,
              current.source != nil || (current.reminderID == nil && current.linked != true) else {
            throw RemindersBridgeError.itemMissing
        }
        guard current == displayed else { throw RemindersBridgeError.occurrenceChanged }
    }

    @MainActor
    func reconciling(_ snapshots: [ReminderSnapshot]) -> Library {
        var next = self
        let byReminderID = benefits.indices.reduce(into: [String: Int]()) { indices, index in
            if let id = benefits[index].reminderID { indices[id] = index }
        }
        var matched = Set<Int>()
        var unmatched: [ReminderSnapshot] = []

        // Reserve every exact match before considering links shared by recurring occurrences.
        for source in snapshots {
            if let index = byReminderID[source.id] {
                matched.insert(index)
                CardLibrary.apply(source, to: &next.benefits[index], cards: cards)
            } else {
                unmatched.append(source)
            }
        }

        var localByIdentity: [ReminderIdentity: [Int]] = [:]
        var remoteCounts: [ReminderIdentity: Int] = [:]
        var byBenefitID: [UUID: Int] = [:]
        var claimedLinks = Set<UUID>()
        if !unmatched.isEmpty {
            for (index, old) in benefits.enumerated() {
                byBenefitID[old.id] = index
                let keys = ReminderIdentity.keys(link: old.source?.linkedBenefitID ?? old.id,
                                                 external: old.source?.externalID)
                for key in keys { localByIdentity[key, default: []].append(index) }
            }
            for source in snapshots {
                for key in ReminderIdentity.keys(link: source.linkedBenefitID, external: source.externalID) {
                    remoteCounts[key, default: 0] += 1
                }
            }
        }

        // On a first import the active occurrence gets the deep-link UUID. EventKit
        // does not guarantee that active reminders precede completed ones in a fetch.
        let ordered = unmatched.sorted { a, b in
            if a.isCompleted != b.isCompleted { return !a.isCompleted }
            let first = a.dueDate ?? .distantFuture
            let second = b.dueDate ?? .distantFuture
            return first == second ? a.id < b.id : first < second
        }
        for source in ordered {
            let link = source.linkedBenefitID
            let keys = ReminderIdentity.keys(link: link, external: source.externalID)
            let related = Set(keys.flatMap { localByIdentity[$0] ?? [] })
            let candidates = related.filter { index in
                let old = benefits[index]
                guard !matched.contains(index) else { return false }
                guard let previous = old.source else { return old.id == link }
                if let oldLink = previous.linkedBenefitID, let link, oldLink != link { return false }
                if previous.dueDate == source.dueDate { return true }
                // A uniquely identified one-off can be rescheduled on another device.
                // A new period must not consume the history of a completed reminder.
                return related.count == 1 && keys.allSatisfy { remoteCounts[$0] == 1 }
                    && previous.recurrence.isEmpty && source.recurrence.isEmpty
                    && !(previous.isCompleted && !source.isCompleted)
            }
            if candidates.count == 1, let index = candidates.first {
                matched.insert(index)
                CardLibrary.apply(source, to: &next.benefits[index], cards: cards)
                continue
            }

            let title = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
            var benefit = Benefit(title: title.isEmpty ? "无标题提醒" : title,
                                  category: .infer(title), sourceTitle: source.title)
            if let link {
                if let index = byBenefitID[link] {
                    let template = next.benefits[index]
                    benefit.title = template.title
                    benefit.sourceTitle = template.sourceTitle
                    benefit.details = template.details
                    benefit.detailsEdited = template.detailsEdited
                    benefit.archiveNotes = template.archiveNotes
                    benefit.archiveTitle = template.archiveTitle
                    benefit.bank = template.bank
                    benefit.cardID = template.cardID
                    benefit.category = template.category
                    benefit.isCondensed = template.isCondensed
                    benefit.reminderTitle = template.reminderTitle
                    benefit.renewal = template.renewal
                    benefit.target = template.target
                    benefit.progressUnit = template.progressUnit
                } else if claimedLinks.insert(link).inserted {
                    benefit.id = link
                }
            }
            CardLibrary.apply(source, to: &benefit, cards: cards)
            next.benefits.append(benefit)
        }

        for index in benefits.indices where benefits[index].reminderID != nil && !matched.contains(index) {
            next.benefits[index].sourceUnavailable = true
        }
        next.removeUnavailableMonthlyReviews()
        next.activeImported = snapshots.lazy.filter { !$0.isCompleted }.count
        next.completeImported = snapshots.count - next.activeImported
        return next
    }
}
