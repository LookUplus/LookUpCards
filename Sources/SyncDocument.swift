import Foundation

/// The transfer boundary is intentionally narrower than the local Library. No Keychain
/// access, Notes links, import identifiers, EventKit snapshots or uploaded images.
struct SyncDocument: Codable, Equatable {
    let schema: Int
    var cards: [Card]
    var benefits: [Benefit]
    var spending: SpendLedger?
    var mileageComparison: MileageComparison?
    var bankProfiles: [BankProfile]?

    init(library: Library) throws {
        schema = 1
        cards = library.cards.map { original in
            var card = original
            card.sourceID = nil
            card.customArtwork = nil
            card.customArtworkSource = nil
            return card
        }
        benefits = library.benefits.map { original in
            var item = original
            if item.source != nil || item.reminderID != nil { item.linked = true }
            item.source = nil
            item.sourceTitle = nil
            item.reminderID = nil
            item.archiveNotes = nil
            item.archiveTitle = nil
            item.schedule.components = nil
            return item
        }
        spending = library.spending
        spending?.remindersEnabled = false
        if var ledger = spending {
            for i in ledger.entries.indices { ledger.entries[i].receiptFingerprint = nil }
            spending = ledger
        }
        mileageComparison = library.mileageComparison
        bankProfiles = library.bankProfiles?.map { original in
            var bank = original
            bank.logo = nil
            return bank
        }
        try validate()
    }

    var isEmpty: Bool {
        cards.isEmpty && benefits.isEmpty && (bankProfiles ?? []).isEmpty
            && (spending == nil || spending == SpendLedger())
            && (mileageComparison == nil || mileageComparison == MileageComparison())
    }

    var summary: String {
        "\(cards.count) 张卡 · \(benefits.count) 条权益 · \(spending?.entries.count ?? 0) 笔流水"
    }

    /// JSONEncoder sorts dictionary keys but Set elements also need a stable order.
    func canonicalData() throws -> Data {
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? [String: Any] ?? [:]
        if var ledger = object["spending"] as? [String: Any] {
            for key in ["enrolled", "hiddenGoalIDs"] {
                if let values = ledger[key] as? [String] { ledger[key] = values.sorted() }
            }
            object["spending"] = ledger
        }
        if var items = object["benefits"] as? [[String: Any]] {
            for index in items.indices {
                if var rule = items[index]["spendingRule"] as? [String: Any],
                   let channels = rule["channels"] as? [String] {
                    rule["channels"] = channels.sorted()
                    items[index]["spendingRule"] = rule
                }
            }
            object["benefits"] = items
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    func validate() throws {
        let entries = spending?.entries ?? []
        let banks = bankProfiles ?? []
        let plans = mileageComparison?.plans ?? []
        let ids = Set(cards.map(\.id))
        func known(_ id: UUID?) -> Bool { id.map(ids.contains) ?? true }
        func valid(_ date: Date?) -> Bool {
            guard let date else { return true }
            return (-2_208_988_800 ... 7_289_654_400).contains(date.timeIntervalSince1970)
        }
        func amount(_ value: Int64?) -> Bool { (0...99_999_999_999_900).contains(value ?? 0) }
        guard schema == 1, ids.count == cards.count,
              Set(benefits.map(\.id)).count == benefits.count,
              Set(entries.map(\.id)).count == entries.count,
              Set(banks.map(\.id)).count == banks.count,
              Set(plans.map(\.id)).count == plans.count,
              spending?.remindersEnabled != true,
              (1...12).contains(spending?.birthdayMonth ?? 1),
              banks.allSatisfy({ $0.logo == nil && ["http", "https"].contains($0.website?.scheme?.lowercased() ?? "https") }),
              plans.allSatisfy({ $0.problem == nil && known($0.earningCardID) && known($0.redemptionCardID) })
        else { throw NASFailure.invalid }
        for card in cards {
            guard card.sourceID == nil, card.customArtwork == nil, card.customArtworkSource == nil,
                  card.lastFour.isEmpty || (card.lastFour.utf8.count == 4 && card.lastFour.utf8.allSatisfy({ (48...57).contains($0) }))
            else { throw NASFailure.invalid }
        }
        for item in benefits {
            guard known(item.cardID), item.source == nil, item.sourceTitle == nil, item.reminderID == nil,
                  item.archiveTitle == nil, item.archiveNotes == nil, item.schedule.components == nil,
                  valid(item.schedule.date), valid(item.spendingRule?.starts), valid(item.spendingRule?.ends),
                  amount(item.spendingRule?.amount), amount(item.spendingRule?.minimumPurchase),
                  amount(item.spendingRule?.purchases), amount(item.spendingRule?.points)
            else { throw NASFailure.invalid }
            for rule in item.schedule.repeatRules {
                let numbers = rule.monthDays + rule.weekdayOrdinals + rule.months + rule.weekOfYear + rule.dayOfYear + rule.positions
                guard valid(rule.end), (1...100_000).contains(rule.interval),
                      rule.weekdays.allSatisfy({ (1...7).contains($0) }),
                      numbers.allSatisfy({ (-366...366).contains($0) }) else { throw NASFailure.invalid }
            }
        }
        var total: Int64 = 0
        for entry in entries {
            guard known(entry.cardID), entry.receiptFingerprint == nil, valid(entry.date), valid(entry.reportedBy),
                  amount(entry.amount), amount(entry.orderAmount) else { throw NASFailure.invalid }
            total += max(entry.amount, entry.orderAmount ?? 0)
            guard total < 9_007_199_254_740_991 else { throw NASFailure.invalid }
        }
        for checkpoint in spending?.manualProgress?.values ?? [:].values {
            guard valid(checkpoint.through), checkpoint.values.values.allSatisfy({ amount($0) }) else { throw NASFailure.invalid }
        }
    }

    /// Restore device-only fields by stable object ID, never by card name or suffix.
    /// A remote edit cannot replace the last four of a number already in Keychain.
    func applying(to library: Library) throws -> Library {
        try validate()
        var result = library
        let previousCards = Dictionary(uniqueKeysWithValues: library.cards.map { ($0.id, $0) })
        result.cards = try cards.map { incoming in
            var card = incoming
            if let previous = previousCards[card.id] {
                if previous.tailOnly != true && !previous.lastFour.isEmpty {
                    guard previous.lastFour == card.lastFour else { throw NASFailure.invalid }
                    card.tailOnly = previous.tailOnly
                }
                card.sourceID = previous.sourceID
                card.customArtwork = previous.customArtwork
                card.customArtworkSource = previous.customArtworkSource
            } else if !card.lastFour.isEmpty {
                card.tailOnly = true
            }
            return card
        }
        let previousBenefits = Dictionary(uniqueKeysWithValues: library.benefits.map { ($0.id, $0) })
        result.benefits = try benefits.map { incoming in
            guard let old = previousBenefits[incoming.id] else { return incoming }
            var item = incoming
            item.reminderID = old.reminderID
            item.source = old.source
            item.sourceTitle = old.sourceTitle
            item.archiveNotes = old.archiveNotes
            item.archiveTitle = old.archiveTitle
            if old.source != nil || old.reminderID != nil {
                var schedule = old.schedule
                schedule.components = nil
                guard item.linked == true, item.isCompleted == old.isCompleted, item.schedule == schedule else {
                    throw NASFailure.changed
                }
                item.linked = old.linked
                item.sourceUnavailable = old.sourceUnavailable
                item.isCondensed = old.isCondensed
                item.localScheduleOverride = old.localScheduleOverride
                item.localTitleOverride = old.localTitleOverride || old.title != item.title
            }
            if item.schedule.date == old.schedule.date && item.schedule.hasTime == old.schedule.hasTime {
                item.schedule.components = old.schedule.components
            }
            if item.title != old.title { item.reminderTitle = nil }
            if item.details != old.details || old.detailsEdited { item.detailsEdited = true }
            return item
        }
        result.spending = spending
        if var ledger = result.spending {
            ledger.remindersEnabled = library.spending?.remindersEnabled ?? false
            let previous = Dictionary(uniqueKeysWithValues: (library.spending?.entries ?? []).map { ($0.id, $0) })
            for i in ledger.entries.indices {
                ledger.entries[i].receiptFingerprint = previous[ledger.entries[i].id]?.receiptFingerprint
            }
            result.spending = ledger
        }
        result.mileageComparison = mileageComparison
        let profiles = Dictionary(uniqueKeysWithValues: (library.bankProfiles ?? []).map { ($0.id, $0) })
        result.bankProfiles = bankProfiles?.map { incoming in
            var bank = incoming
            bank.logo = profiles[incoming.id]?.logo
            return bank
        }
        return result
    }
}
