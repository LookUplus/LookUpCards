import CoreLocation
import Foundation
import EventKit

struct ReminderRepeat: Codable, Equatable, Sendable {
    enum Period: String, Codable, CaseIterable, Identifiable, Sendable {
        case daily, weekly, monthly, yearly

        var id: Self { self }

        var label: String {
            switch self {
            case .daily: "天"
            case .weekly: "周"
            case .monthly: "月"
            case .yearly: "年"
            }
        }
    }

    struct Weekday: Codable, Equatable, Sendable {
        var day: Int
        var weekNumber = 0
    }

    var period: Period
    var interval = 1
    var weekdays: [Weekday] = []
    var monthDays: [Int] = []
    var months: [Int] = []
    var yearWeeks: [Int] = []
    var yearDays: [Int] = []
    var positions: [Int] = []
    var firstWeekday = 0
    var endDate: Date? = nil
    var occurrenceCount: Int? = nil
}

struct ReminderAlarm: Codable, Equatable, Sendable {
    struct Location: Codable, Equatable, Sendable {
        var title: String?
        var latitude: Double?
        var longitude: Double?
        var radius: Double
    }

    var relativeOffset: TimeInterval = 0
    var absoluteDate: Date? = nil
    var location: Location? = nil
    var proximity = 0
    var type = 0
    var soundName: String? = nil
    var emailAddress: String? = nil
}

struct ReminderSnapshot: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var externalID: String?
    var title: String
    var notes: String
    var url: URL?
    var dueDateComponents: DateComponents?
    var startDateComponents: DateComponents?
    var completionDate: Date?
    var isCompleted: Bool
    var priority: Int
    var recurrence: [ReminderRepeat]
    var alarms: [ReminderAlarm]

    var dueDate: Date? {
        guard let components = dueDateComponents else { return nil }
        return (components.calendar ?? Calendar.current).date(from: components)
    }

    var linkedBenefitID: UUID? {
        if let id = url.flatMap(ReminderLink.benefitID) { return id }
        guard notes.hasPrefix(ReminderLink.notesPrefix),
              let link = URL(string: String(notes.dropFirst(ReminderLink.notesPrefix.count))) else { return nil }
        return ReminderLink.benefitID(link)
    }

    func verifyOccurrence(matches original: ReminderSnapshot, allowingRecurrence replacement: [ReminderRepeat]? = nil) throws {
        guard dueDateComponents == original.dueDateComponents,
              startDateComponents == original.startDateComponents,
              isCompleted == original.isCompleted,
              recurrence == original.recurrence || recurrence == replacement else {
            throw RemindersBridgeError.occurrenceChanged
        }
    }

    func exactDeletionTarget(in snapshots: [ReminderSnapshot]) throws -> ReminderSnapshot? {
        let matches = snapshots.filter { $0.id == id }
        if let current = matches.first {
            guard matches.count == 1, current == self else { throw RemindersBridgeError.deletionChanged }
            return current
        }
        // EventKit can replace local identifiers. Let reconciliation resolve the new
        // identifier before the user confirms another destructive write.
        if snapshots.contains(where: { candidate in
            let sharedID = externalID?.isEmpty == false && candidate.externalID == externalID
                || (linkedBenefitID != nil && candidate.linkedBenefitID == linkedBenefitID)
            let possiblyRescheduled = recurrence.isEmpty && candidate.recurrence.isEmpty
                && !(isCompleted && !candidate.isCompleted)
            return sharedID && (candidate.dueDate == dueDate || possiblyRescheduled)
        }) {
            throw RemindersBridgeError.deletionChanged
        }
        return nil
    }
}

enum ReminderLink {
    static let scheme = "lookupcards-project"
    static let notesPrefix = "查看权益："

    static func url(for id: UUID) -> URL {
        URL(string: "\(scheme)://benefit/\(id.uuidString)")!
    }

    static func benefitID(_ url: URL) -> UUID? {
        guard url.scheme == scheme, url.host == "benefit" else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }
}

struct ReminderDraft: Sendable {
    var id: String? = nil
    var externalID: String? = nil
    var title: String
    var benefitID: UUID
    var dueDateComponents: DateComponents?
    // A nil value leaves existing settings untouched. An empty array clears them.
    var recurrence: [ReminderRepeat]? = nil
    var alarms: [ReminderAlarm]? = nil
    var expected: ReminderSnapshot? = nil
}

enum RemindersBridgeError: LocalizedError {
    case noAccess
    case listMissing(String)
    case ambiguousList(String)
    case readOnly
    case fetchFailed
    case itemMissing
    case itemChanged
    case deletionChanged
    case occurrenceChanged
    case writeInProgress
    case invalidTitle
    case invalidSchedule
    case multipleRules
    case unsupportedRule

    var errorDescription: String? {
        switch self {
        case .noAccess: "请在系统设置的「隐私与安全性 → 提醒事项」中允许完整访问。"
        case .listMissing(let name): "提醒事项中找不到「\(name)」列表。"
        case .ambiguousList(let name): "找到多个名为「\(name)」的列表，暂时无法确定要操作哪一个。"
        case .readOnly: "这个提醒事项列表没有修改权限。"
        case .fetchFailed: "提醒事项没有返回列表，请稍后重试。"
        case .itemMissing: "原提醒已删除、已移到其他列表，或无法确认其身份。"
        case .itemChanged: "原提醒的标题、备注或链接已变动。先重新导入，保存最新内容后再精简。"
        case .deletionChanged: "这条记录已发生变化，请刷新后核对要删除的提醒。"
        case .occurrenceChanged: "原提醒的日期、重复规则或完成状态已变动，请重新导入后再更新。"
        case .writeInProgress: "这项权益正在同步，请稍后重试。"
        case .invalidTitle: "请输入简短标题，请避免在提醒标题中填写完整卡号。"
        case .invalidSchedule: "请检查提醒日期、重复间隔和结束条件。"
        case .multipleRules: "一条 Apple 提醒事项只支持一种重复周期。若要用两种周期，请分别建立两条权益提醒。"
        case .unsupportedRule: "提醒中有无法重建的重复规则或通知，请在提醒事项中修改。"
        }
    }
}

@MainActor
final class RemindersBridge: ReminderReading {
    static let listName = "Credit Card"
    static let changeNotification = Notification.Name.EKEventStoreChanged
    private let store = EKEventStore()
    private let listName: String
    private let createListIfMissing: Bool
    private var writesInFlight: Set<UUID> = []

    init(listName: String = RemindersBridge.listName, createListIfMissing: Bool = false) {
        self.listName = listName
        self.createListIfMissing = createListIfMissing
    }

    var access: ReminderAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: .granted
        case .notDetermined: .undetermined
        default: .blocked
        }
    }

    var hasAccess: Bool { access == .granted }

    func fetch(refreshStore: Bool = false) async throws -> [ReminderSnapshot] {
        try await authorize()
        if refreshStore { store.reset() }
        return try await fetch(in: calendar())
    }

    /// False means a successful read of the intended list confirmed the item is absent.
    func delete(_ original: ReminderSnapshot) async throws -> Bool {
        try await authorize()
        store.reset()
        let list = try calendar()
        let snapshots = try await fetch(in: list)
        guard try original.exactDeletionTarget(in: snapshots) != nil else { return false }
        guard list.allowsContentModifications else { throw RemindersBridgeError.readOnly }
        guard let reminder = store.calendarItem(withIdentifier: original.id) as? EKReminder,
              reminder.refresh(), reminder.calendar?.calendarIdentifier == list.calendarIdentifier,
              ReminderSnapshot(reminder) == original else { throw RemindersBridgeError.deletionChanged }
        try store.remove(reminder, commit: true)
        return true
    }

    func simplify(_ original: ReminderSnapshot, title: String, benefitID: UUID,
                  recurrence: [ReminderRepeat]? = nil) async throws -> ReminderSnapshot {
        let title = try validatedTitle(title)
        let rules = try recurrence?.map { try $0.eventKitRule() }
        try await authorize()
        let list = try calendar(writing: true)
        let reminder = try existingReminder(id: original.id, externalID: original.externalID, in: list)
        let before = ReminderSnapshot(reminder)
        let link = ReminderLink.url(for: benefitID)
        let externalURL = before.url.flatMap { url in url.scheme == ReminderLink.scheme ? nil : url }
        let newURL = externalURL ?? link
        let newNotes = externalURL == nil ? nil : ReminderLink.notesPrefix + link.absoluteString

        if before.title == title, before.notes == newNotes ?? "", before.url == newURL,
           recurrence == nil || before.recurrence == recurrence {
            try before.verifyOccurrence(matches: original, allowingRecurrence: recurrence)
            return before
        }

        try verifyContent(before, matches: original)
        try before.verifyOccurrence(matches: original)
        reminder.title = title
        reminder.notes = newNotes
        reminder.url = newURL
        if let rules { reminder.recurrenceRules = rules }
        try store.save(reminder, commit: true)
        return ReminderSnapshot(reminder)
    }

    func restore(_ original: ReminderSnapshot, title: String, notes: String) async throws -> ReminderSnapshot {
        try await authorize()
        let list = try calendar(writing: true)
        let reminder = try existingReminder(id: original.id, externalID: original.externalID, in: list)
        let before = ReminderSnapshot(reminder)
        try before.verifyOccurrence(matches: original)
        let newURL = before.url?.scheme == ReminderLink.scheme ? nil : before.url
        if before.title == title, before.notes == notes, before.url == newURL {
            return before
        }
        try verifyContent(before, matches: original)
        reminder.title = title
        reminder.notes = notes.isEmpty ? nil : notes
        reminder.url = newURL
        try store.save(reminder, commit: true)
        return ReminderSnapshot(reminder)
    }

    func markCompleted(for original: ReminderSnapshot, completed: Bool) async throws -> ReminderSnapshot {
        try await authorize()
        let list = try calendar(writing: true)
        let reminder = try existingReminder(id: original.id, externalID: original.externalID, in: list)
        let before = ReminderSnapshot(reminder)
        guard before.dueDateComponents == original.dueDateComponents,
              before.recurrence == original.recurrence else {
            throw RemindersBridgeError.occurrenceChanged
        }
        if before.isCompleted == completed { return before }
        reminder.isCompleted = completed
        try store.save(reminder, commit: true)
        return ReminderSnapshot(reminder)
    }

    func save(_ draft: ReminderDraft) async throws -> ReminderSnapshot {
        let title = try validatedTitle(draft.title)
        guard writesInFlight.insert(draft.benefitID).inserted else { throw RemindersBridgeError.writeInProgress }
        defer { writesInFlight.remove(draft.benefitID) }
        guard (draft.recurrence?.count ?? 0) <= 1 else { throw RemindersBridgeError.multipleRules }
        let due = try normalized(draft.dueDateComponents)
        let convertedRepeat = try draft.recurrence?.map { try $0.eventKitRule() }
        let convertedAlarms = try draft.alarms?.map { try $0.eventKitAlarm() }
        try await authorize()
        let list = try calendar(writing: true, create: draft.id == nil && draft.externalID == nil)
        let link = ReminderLink.url(for: draft.benefitID)
        let reminder: EKReminder
        let isNew: Bool
        if draft.id != nil || draft.externalID != nil {
            reminder = try existingReminder(id: draft.id, externalID: draft.externalID, in: list)
            isNew = false
        } else if let existing = try await fetch(in: list).first(where: {
            !$0.isCompleted && $0.url == link && $0.title == title && sameDueDate($0.dueDateComponents, due)
        }) {
            // A successful save followed by an interrupted local write can be retried.
            reminder = try existingReminder(id: existing.id, externalID: existing.externalID, in: list)
            isNew = false
        } else {
            reminder = EKReminder(eventStore: store)
            reminder.calendar = list
            isNew = true
        }

        if let expected = draft.expected, !isNew {
            let current = ReminderSnapshot(reminder)
            try verifyContent(current, matches: expected)
            try current.verifyOccurrence(matches: expected)
            if draft.alarms != nil && current.alarms != expected.alarms {
                throw RemindersBridgeError.occurrenceChanged
            }
        }
        let existingRepeat = reminder.recurrenceRules ?? []
        if !(convertedRepeat ?? existingRepeat).isEmpty && due == nil {
            throw RemindersBridgeError.invalidSchedule
        }
        reminder.title = title
        if reminder.url == nil || reminder.url?.scheme == ReminderLink.scheme {
            reminder.url = link
        }
        if isNew || reminder.startDateComponents == reminder.dueDateComponents {
            reminder.startDateComponents = due
        }
        reminder.dueDateComponents = due
        if let convertedRepeat {
            reminder.recurrenceRules = convertedRepeat
        }
        if let convertedAlarms {
            reminder.alarms = convertedAlarms
        } else if isNew && due?.hour != nil {
            reminder.alarms = [EKAlarm(relativeOffset: 0)]
        }
        try store.save(reminder, commit: true)
        return ReminderSnapshot(reminder)
    }

    private func authorize() async throws {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return
        case .notDetermined:
            guard try await store.requestFullAccessToReminders() else {
                throw RemindersBridgeError.noAccess
            }
        default:
            throw RemindersBridgeError.noAccess
        }
    }

    private func calendar(writing: Bool = false, create: Bool = false) throws -> EKCalendar {
        let matching = store.calendars(for: .reminder).filter { $0.title == listName }
        guard matching.count < 2 else { throw RemindersBridgeError.ambiguousList(listName) }
        if let list = matching.first {
            if writing && !list.allowsContentModifications { throw RemindersBridgeError.readOnly }
            return list
        }
        guard create && createListIfMissing,
              let source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first(where: { $0.sourceType == .local }) else {
            throw RemindersBridgeError.listMissing(listName)
        }
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.source = source
        list.title = listName
        try store.saveCalendar(list, commit: true)
        return list
    }

    private func fetch(in list: EKCalendar) async throws -> [ReminderSnapshot] {
        let predicate = store.predicateForReminders(in: [list])
        return try await withCheckedThrowingContinuation { continuation in
            store.fetchReminders(matching: predicate) { @Sendable reminders in
                guard let reminders else {
                    continuation.resume(throwing: RemindersBridgeError.fetchFailed)
                    return
                }
                continuation.resume(returning: reminders.map(ReminderSnapshot.init))
            }
        }
    }

    private func existingReminder(id: String?, externalID: String?, in list: EKCalendar) throws -> EKReminder {
        if let id, let reminder = store.calendarItem(withIdentifier: id) as? EKReminder,
           reminder.calendar?.calendarIdentifier == list.calendarIdentifier {
            if reminder.refresh() { return reminder }
        }
        if let externalID, !externalID.isEmpty {
            let matches = store.calendarItems(withExternalIdentifier: externalID).compactMap { $0 as? EKReminder }.filter {
                $0.calendar?.calendarIdentifier == list.calendarIdentifier
            }
            if matches.count == 1, let reminder = matches.first, reminder.refresh() {
                return reminder
            }
        }
        throw RemindersBridgeError.itemMissing
    }

    private func validatedTitle(_ input: String) throws -> String {
        let title = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let longNumber = #"(?<!\d)(?:\d[\p{Zs}\-–]*){12,19}(?!\d)"#
        guard !title.isEmpty, title.range(of: longNumber, options: .regularExpression) == nil else {
            throw RemindersBridgeError.invalidTitle
        }
        return title
    }

    private func verifyContent(_ current: ReminderSnapshot, matches original: ReminderSnapshot) throws {
        guard current.title == original.title, current.notes == original.notes, current.url == original.url else {
            throw RemindersBridgeError.itemChanged
        }
    }

    private func normalized(_ date: DateComponents?) throws -> DateComponents? {
        guard var date else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let timezone = date.timeZone { calendar.timeZone = timezone }
        date.calendar = calendar
        guard date.year != nil, date.month != nil, date.day != nil, date.isValidDate(in: calendar) else {
            throw RemindersBridgeError.invalidSchedule
        }
        return date
    }

    private func sameDueDate(_ lhs: DateComponents?, _ rhs: DateComponents?) -> Bool {
        guard let lhs, let rhs else { return lhs == rhs }
        let calendar = Calendar.current
        return (lhs.hour == nil) == (rhs.hour == nil) &&
            (lhs.calendar ?? calendar).date(from: lhs) == (rhs.calendar ?? calendar).date(from: rhs)
    }
}

private extension ReminderSnapshot {
    init(_ reminder: EKReminder) {
        self.init(
            id: reminder.calendarItemIdentifier,
            externalID: reminder.calendarItemExternalIdentifier,
            title: reminder.title ?? "",
            notes: reminder.notes ?? "",
            url: reminder.url,
            dueDateComponents: reminder.dueDateComponents,
            startDateComponents: reminder.startDateComponents,
            completionDate: reminder.completionDate,
            isCompleted: reminder.isCompleted,
            priority: reminder.priority,
            recurrence: (reminder.recurrenceRules ?? []).map(ReminderRepeat.init),
            alarms: (reminder.alarms ?? []).map(ReminderAlarm.init)
        )
    }
}

private extension ReminderRepeat {
    init(_ rule: EKRecurrenceRule) {
        switch rule.frequency {
        case .daily: period = .daily
        case .weekly: period = .weekly
        case .monthly: period = .monthly
        case .yearly: period = .yearly
        @unknown default: period = .daily
        }
        interval = rule.interval
        weekdays = (rule.daysOfTheWeek ?? []).map { Weekday(day: $0.dayOfTheWeek.rawValue, weekNumber: $0.weekNumber) }
        monthDays = rule.daysOfTheMonth?.map(\.intValue) ?? []
        months = rule.monthsOfTheYear?.map(\.intValue) ?? []
        yearWeeks = rule.weeksOfTheYear?.map(\.intValue) ?? []
        yearDays = rule.daysOfTheYear?.map(\.intValue) ?? []
        positions = rule.setPositions?.map(\.intValue) ?? []
        firstWeekday = rule.firstDayOfTheWeek
        endDate = rule.recurrenceEnd?.endDate
        occurrenceCount = rule.recurrenceEnd.flatMap { $0.occurrenceCount > 0 ? $0.occurrenceCount : nil }
    }

    func eventKitRule() throws -> EKRecurrenceRule {
        guard interval > 0,
              endDate == nil || occurrenceCount == nil,
              (occurrenceCount ?? 1) > 0,
              weekdays.allSatisfy({ (1...7).contains($0.day) && (-53...53).contains($0.weekNumber) }),
              monthDays.allSatisfy({ $0 != 0 && (-31...31).contains($0) }),
              months.allSatisfy({ (1...12).contains($0) }),
              yearWeeks.allSatisfy({ $0 != 0 && (-53...53).contains($0) }),
              yearDays.allSatisfy({ $0 != 0 && (-366...366).contains($0) }),
              positions.allSatisfy({ $0 != 0 && (-366...366).contains($0) }) else {
            throw RemindersBridgeError.invalidSchedule
        }

        let frequency: EKRecurrenceFrequency
        switch period {
        case .daily: frequency = .daily
        case .weekly: frequency = .weekly
        case .monthly: frequency = .monthly
        case .yearly: frequency = .yearly
        }
        // EventKit exposes WKST as read-only. Do not silently rewrite an imported custom rule.
        if period == .weekly, interval > 1, firstWeekday != 0, firstWeekday != 2 {
            throw RemindersBridgeError.unsupportedRule
        }

        let end = endDate.map(EKRecurrenceEnd.init(end:)) ?? occurrenceCount.map(EKRecurrenceEnd.init(occurrenceCount:))
        let days = weekdays.compactMap { value in
            EKWeekday(rawValue: value.day).map { EKRecurrenceDayOfWeek($0, weekNumber: value.weekNumber) }
        }
        return EKRecurrenceRule(
            recurrenceWith: frequency, interval: interval,
            daysOfTheWeek: days.isEmpty ? nil : days,
            daysOfTheMonth: asNumbers(monthDays),
            monthsOfTheYear: asNumbers(months),
            weeksOfTheYear: asNumbers(yearWeeks),
            daysOfTheYear: asNumbers(yearDays),
            setPositions: asNumbers(positions), end: end
        )
    }

    private func asNumbers(_ values: [Int]) -> [NSNumber]? {
        values.isEmpty ? nil : values.map { NSNumber(value: $0) }
    }
}

private extension ReminderAlarm {
    init(_ alarm: EKAlarm) {
        self.init(
            relativeOffset: alarm.relativeOffset,
            absoluteDate: alarm.absoluteDate,
            location: alarm.structuredLocation.map {
                Location(title: $0.title, latitude: $0.geoLocation?.coordinate.latitude,
                         longitude: $0.geoLocation?.coordinate.longitude, radius: $0.radius)
            },
            proximity: alarm.proximity.rawValue,
            type: alarm.type.rawValue,
            soundName: alarm.soundName,
            emailAddress: alarm.emailAddress
        )
    }

    func eventKitAlarm() throws -> EKAlarm {
        guard type != EKAlarmType.procedure.rawValue else { throw RemindersBridgeError.unsupportedRule }
        let alarm = absoluteDate.map(EKAlarm.init(absoluteDate:)) ?? EKAlarm(relativeOffset: relativeOffset)
        if let soundName { alarm.soundName = soundName }
        if let emailAddress { alarm.emailAddress = emailAddress }
        if let location {
            let target = EKStructuredLocation(title: location.title ?? "")
            target.radius = location.radius
            if let latitude = location.latitude, let longitude = location.longitude {
                target.geoLocation = CLLocation(latitude: latitude, longitude: longitude)
            }
            alarm.structuredLocation = target
            alarm.proximity = EKAlarmProximity(rawValue: proximity) ?? .none
        }
        return alarm
    }
}
