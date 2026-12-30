import Foundation

extension SpendMonth {
    static func fromID(_ id: String) -> SpendMonth? {
        let parts = id.split(separator: ".")
        guard parts.count == 2, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m), y >= 2000 else { return nil }
        return SpendMonth(year: y, month: m)
    }

    var nextMonth: SpendMonth {
        let next = SpendMonth.calendar.date(byAdding: .month, value: 1, to: interval.start)!
        return SpendMonth(next)
    }
}

struct BillCandidateRow: Identifiable, Equatable, Sendable {
    let uid: String
    let statementID: String
    let bank: BillBank
    let row: BillParsedRow
    var cardID: UUID?
    var channel: SpendChannel
    var scene: SpendScene
    var selected: Bool
    var userEditedChannel: Bool

    let alreadyImported: Bool
    let duplicateInBatch: Bool
    let pairedRefundText: String?
    let similarExistingText: String?
    let statementBalanced: Bool
    let bankAppHint: Bool

    var id: String { uid }

    var isMainListItem: Bool { row.kind == .purchase || row.kind == .installment }

    var baseHardBlock: String? {
        guard isMainListItem else { return row.kind.label }
        if !row.supportedCurrency { return "\(row.settleCurrencyCode) 外币结算，不自动折算入账" }
        let range = SpendMonth.entryDates
        if row.transDate < range.lowerBound || row.transDate > range.upperBound {
            return "日期不在 App 统计范围（2026/1/1 起）"
        }
        if duplicateInBatch { return "本批其他账单已含同一笔（防重跳过）" }
        if alreadyImported { return "此前已导入过（自动防重）" }
        return nil
    }

    var hardBlockReason: String? {
        if let baseHardBlock { return baseHardBlock }
        if cardID == nil { return "请先选择关联信用卡" }
        return nil
    }

    var canSelect: Bool { hardBlockReason == nil }

    func recommendedSelected(includeInstallments: Bool) -> Bool {
        guard canSelect, statementBalanced else { return false }
        if pairedRefundText != nil { return false }
        if similarExistingText != nil { return false }
        if row.kind == .installment { return includeInstallments }
        return true
    }
}

struct BillGoalDelta: Identifiable, Equatable, Sendable {
    let id: String
    let monthLabel: String
    let title: String
    let bank: String
    let lines: [String]
    let readyBefore: Bool
    let readyAfter: Bool
    let clearedManual: Bool
}

struct BillImportPlan: Sendable {
    let previewEntries: [SpendEntry]
    let goalDeltas: [BillGoalDelta]
    let rowGoalTags: [String: [String]]
    let touchedCheckpointKeys: [String]
    let beforeCheckpoints: [String: SpendCheckpoint]
    let afterCheckpoints: [String: SpendCheckpoint]
    let excludedByKind: [BillTxnKind: (count: Int, cents: Int64)]

    var selectedCount: Int { previewEntries.count }
    var cnyCents: Int64 { previewEntries.filter { $0.currency == .cny }.reduce(0) { $0 + $1.amount } }
    var hkdCents: Int64 { previewEntries.filter { $0.currency == .hkd }.reduce(0) { $0 + $1.amount } }
}

struct BillImportUndo: Codable, Sendable {
    let createdAt: Date
    let summary: String
    let addedEntryIDs: [UUID]
    let checkpointKeysTouched: [String]
    let checkpointsBefore: [String: SpendCheckpoint]
    let checkpointsAfter: [String: SpendCheckpoint]
    let channelRulesBefore: [String: SpendChannel]
    let messageKeysAdded: [String]
}

enum BillImportPlanner {
    static func creditCards(for bank: BillBank, in library: Library) -> [Card] {
        library.cards.filter { $0.kind == .credit && BankBrand.displayName(for: $0.bank) == bank.brandName }
            .sorted { ($0.lastFour + $0.name) < ($1.lastFour + $1.name) }
    }

    static func autoMatchCard(bank: BillBank, last4: String, in library: Library) -> UUID? {
        let cards = creditCards(for: bank, in: library)
        if !last4.isEmpty {
            return cards.first { $0.lastFour == last4 }?.id
        }
        return cards.count == 1 ? cards.first?.id : nil
    }

    static func ruleKey(bank: BillBank, memo: String) -> String {
        let sep = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-—–－，,：:（()【】[]·"))
        let cleaned = memo.uppercased().components(separatedBy: sep).joined()
        return bank.rawValue + "|" + String(cleaned.prefix(10))
    }

    static func loadChannelRules(defaults: UserDefaults = .standard) -> [String: SpendChannel] {
        guard let data = defaults.data(forKey: BillStoreKeys.channelRules),
              let rules = try? JSONDecoder().decode([String: SpendChannel].self, from: data) else { return [:] }
        return rules
    }

    static func loadProcessedMessageKeys(defaults: UserDefaults = .standard) -> Set<String> {
        guard let data = defaults.data(forKey: BillStoreKeys.importedMessages),
              let keys = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(keys)
    }

    static func loadUndo(defaults: UserDefaults = .standard) -> BillImportUndo? {
        guard let data = defaults.data(forKey: BillStoreKeys.undoSnapshot) else { return nil }
        return try? JSONDecoder().decode(BillImportUndo.self, from: data)
    }

    static func hasUndo(defaults: UserDefaults = .standard) -> Bool { loadUndo(defaults: defaults) != nil }

    static func citicSummaryCard(masked: String, code: String, library: Library) -> Card? {
        _ = code
        let compact = masked.filter { $0.isNumber || $0 == "*" }
        guard compact.count >= 4 else { return nil }
        let tailPattern = Array(compact.suffix(4))
        let candidates = library.cards.filter { $0.kind == .credit && BankBrand.displayName(for: $0.bank) == "中信银行" }
        return candidates.first { card in
            let last4 = Array(card.lastFour)
            guard last4.count == 4 else { return false }
            return zip(tailPattern, last4).allSatisfy { $0 == "*" || $0 == $1 }
        }
    }

    static func buildCandidates(statements: [BillStatement], library: Library,
                                channelRules: [String: SpendChannel]? = nil,
                                defaults: UserDefaults? = nil,
                                includeInstallments: Bool = false) -> [BillCandidateRow] {
        let rules = channelRules ?? defaults.map(loadChannelRules) ?? [:]
        let existingEntries = library.spending?.entries ?? []
        let existingFingerprints = Set(existingEntries.compactMap(\.receiptFingerprint))

        let orderedStatements = statements.filter { !$0.bank.summaryOnly && !$0.rows.isEmpty }.sorted { lhs, rhs in
            (lhs.cycleEnd ?? lhs.receivedDate ?? .distantPast) > (rhs.cycleEnd ?? rhs.receivedDate ?? .distantPast)
        }

        struct Pending {
            let st: BillStatement
            let row: BillParsedRow
            let cardID: UUID?
            let channel: SpendChannel
            let alreadyImported: Bool
            let dupInBatch: Bool
        }
        var pending: [Pending] = []
        var seenFingerprints = Set<String>()

        for st in orderedStatements {
            for row in st.rows where row.kind == .purchase || row.kind == .installment {
                let fp = "bill:" + row.id
                let dupBatch = !seenFingerprints.insert(fp).inserted
                let cid = autoMatchCard(bank: st.bank, last4: row.cardLast4, in: library)
                let ch = rules[ruleKey(bank: st.bank, memo: row.memo)] ?? row.channel
                pending.append(Pending(st: st, row: row, cardID: cid, channel: ch,
                                       alreadyImported: existingFingerprints.contains(fp), dupInBatch: dupBatch))
            }
        }

        // Pair same-batch refunds with purchases (same bank/card tail/currency/amount within 62 days)
        let allRefunds = orderedStatements.flatMap { $0.rows.filter { $0.kind == .refund } }
        let groupKey: (BillParsedRow) -> String = { r in "\(r.bank.rawValue)|\(r.cardLast4)|\(r.currency.rawValue)|\(r.amountCents)" }
        var purchasesByGroup: [String: [(Int, Date)]] = [:]
        for (idx, p) in pending.enumerated() where p.row.kind == .purchase {
            purchasesByGroup[groupKey(p.row), default: []].append((idx, p.row.transDate))
        }
        for key in purchasesByGroup.keys { purchasesByGroup[key]?.sort { $0.1 < $1.1 } }

        var pairedPurchaseText: [Int: String] = [:]
        let calendar = BillDates.calendar
        for refund in allRefunds.sorted(by: { $0.transDate < $1.transDate }) {
            guard let list = purchasesByGroup[groupKey(refund)] else { continue }
            var best: (Int, TimeInterval)?
            for item in list where pairedPurchaseText[item.0] == nil {
                let diff = abs(item.1.timeIntervalSince(refund.transDate))
                if diff <= 62 * 86_400, best == nil || diff < best!.1 { best = (item.0, diff) }
            }
            if let best {
                let m = calendar.component(.month, from: refund.transDate)
                let d = calendar.component(.day, from: refund.transDate)
                pairedPurchaseText[best.0] = String(format: "同批退款 %02d/%02d 已对冲（默认不计入消费）", m, d)
            }
        }

        var candidates: [BillCandidateRow] = []
        for (idx, p) in pending.enumerated() {
            var similarText: String?
            if !p.alreadyImported, let cid = p.cardID {
                if let match = existingEntries.first(where: { e in
                    guard e.cardID == cid, e.actualAmount == p.row.amountCents, e.currency == p.row.currency, e.isPaid else { return false }
                    guard calendar.isDate(e.date, inSameDayAs: p.row.transDate) else { return false }
                    if p.channel != .unknown && e.channel != .unknown && e.channel != p.channel { return false }
                    return true
                }) {
                    similarText = "App 同日已有同额已刷流水 \(SpendMoney.label(match.actualAmount, match.currency))，默认不重复勾选"
                }
            }
            var candidate = BillCandidateRow(uid: "\(p.st.id)|\(p.row.id)|\(idx)", statementID: p.st.id, bank: p.row.bank, row: p.row,
                                             cardID: p.cardID, channel: p.channel, scene: p.row.scene, selected: false,
                                             userEditedChannel: false, alreadyImported: p.alreadyImported,
                                             duplicateInBatch: p.dupInBatch, pairedRefundText: pairedPurchaseText[idx],
                                             similarExistingText: similarText, statementBalanced: p.st.reconciliation.balanced,
                                             bankAppHint: p.row.bankAppHint)
            candidate.selected = candidate.recommendedSelected(includeInstallments: includeInstallments)
            candidates.append(candidate)
        }
        return candidates
    }

    static func makePlan(library: Library, candidates: [BillCandidateRow], statements: [BillStatement],
                         resetMonthlyManual: Bool = true, resetCrossPeriodManual: Bool = false) -> BillImportPlan {
        var previewEntries: [SpendEntry] = []
        for c in candidates where c.selected && c.canSelect {
            guard let cid = c.cardID, let card = library.cards.first(where: { $0.id == cid && $0.kind == .credit }),
                  c.row.amountCents > 0, c.row.amountCents <= 99_999_999_999_900 else { continue }
            var entry = SpendEntry(id: BillDigest.uuid(fromHex: c.row.id), cardID: cid, amount: c.row.amountCents,
                                   currency: c.row.currency, date: SpendMonth.calendar.startOfDay(for: c.row.transDate),
                                   channel: c.channel, scene: c.scene, counts: true, memo: c.row.memo,
                                   bankHint: card.bank, paymentStatus: .paid)
            entry.receiptFingerprint = "bill:" + c.row.id
            previewEntries.append(entry)
        }

        var excluded: [BillTxnKind: (count: Int, cents: Int64)] = [:]
        for st in statements {
            for r in st.rows where r.kind != .purchase && r.kind != .installment {
                let prev = excluded[r.kind] ?? (0, 0)
                excluded[r.kind] = (prev.0 + 1, prev.1 + r.amountCents)
            }
        }

        let importedMonths = Set(previewEntries.map { SpendMonth($0.date) }).sorted()
        let importedCardsByMonth = Dictionary(grouping: previewEntries, by: { SpendMonth($0.date) })
            .mapValues { Set($0.compactMap(\.cardID)) }

        var beforeGoalsByMonth: [SpendMonth: [SpendGoal]] = [:]
        for m in importedMonths { beforeGoalsByMonth[m] = SpendCatalog(library: library, month: m).goals }

        var removeFieldsByKey: [String: Set<String>] = [:]
        var originalByKey: [String: SpendCheckpoint] = [:]
        var clearedGoalIDs = Set<String>()

        for m in importedMonths {
            let cardsInMonth = importedCardsByMonth[m] ?? []
            for g in beforeGoalsByMonth[m] ?? [] {
                guard let cp = g.progress.checkpoint, !g.cardIDs.isEmpty,
                      !cardsInMonth.isDisjoint(with: g.cardIDs) else { continue }
                let nonManualIDs = Set(g.progress.fields.filter { !$0.isManualOnly }.map(\.id))
                guard !nonManualIDs.isEmpty, cp.values.keys.contains(where: nonManualIDs.contains) else { continue }
                let isMonthly = g.progress.interval == SpendMonth(g.progress.interval.start).interval && !g.carryover
                let shouldClear = isMonthly ? resetMonthlyManual : resetCrossPeriodManual
                guard shouldClear else { continue }
                removeFieldsByKey[g.progress.key, default: []].formUnion(nonManualIDs)
                originalByKey[g.progress.key] = cp
                clearedGoalIDs.insert(g.id)
            }
        }

        var beforeMap: [String: SpendCheckpoint] = [:]
        var afterMap: [String: SpendCheckpoint] = [:]
        var touchedKeys: [String] = []
        var simulated = library
        var sLedger = simulated.spending ?? SpendLedger()

        for key in removeFieldsByKey.keys.sorted() {
            guard let orig = originalByKey[key] else { continue }
            let rm = removeFieldsByKey[key] ?? []
            let remaining = orig.values.filter { !rm.contains($0.key) }
            beforeMap[key] = orig
            touchedKeys.append(key)
            if remaining.isEmpty {
                sLedger.setCheckpoint(nil, for: key)
            } else {
                let next = SpendCheckpoint(through: orig.through, values: remaining, includesCutoffWeek: orig.includesCutoffWeek)
                sLedger.setCheckpoint(next, for: key)
                afterMap[key] = next
            }
        }

        sLedger.entries.append(contentsOf: previewEntries)
        simulated.spending = sLedger

        var deltas: [BillGoalDelta] = []
        var afterGoalsByMonth: [SpendMonth: [SpendGoal]] = [:]
        for m in importedMonths {
            let beforeGoals = beforeGoalsByMonth[m] ?? []
            let afterGoals = SpendCatalog(library: simulated, month: m).goals
            afterGoalsByMonth[m] = afterGoals
            for b in beforeGoals {
                guard let a = afterGoals.first(where: { $0.id == b.id }) else { continue }
                var lines: [String] = []
                for field in b.progress.fields {
                    let bv = b.progress.value(field.id)
                    let av = a.progress.value(field.id)
                    if bv != av { lines.append("\(field.label)：\(field.unit.display(bv)) → \(field.unit.display(av))") }
                }
                let cleared = clearedGoalIDs.contains(b.id)
                guard !lines.isEmpty || cleared else { continue }
                if lines.isEmpty {
                    lines.append("已清除手填估算，改按账单流水计算（当前数值不变）")
                } else if cleared {
                    lines.insert("已清除手填估算，改按账单流水计算", at: 0)
                }
                deltas.append(BillGoalDelta(id: "\(m.id)|\(b.id)", monthLabel: m.label, title: b.title, bank: b.bank,
                                            lines: lines, readyBefore: b.ready, readyAfter: a.ready, clearedManual: cleared))
            }
        }
        deltas.sort { lhs, rhs in
            let lNew = lhs.readyAfter && !lhs.readyBefore
            let rNew = rhs.readyAfter && !rhs.readyBefore
            if lNew != rNew { return lNew }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }

        var tags: [String: [String]] = [:]
        let allCandidateMonths = Set(candidates.map { SpendMonth($0.row.transDate) })
        for m in allCandidateMonths where afterGoalsByMonth[m] == nil {
            afterGoalsByMonth[m] = SpendCatalog(library: simulated, month: m).goals
        }
        for c in candidates where c.row.kind == .purchase {
            guard let cid = c.cardID else { continue }
            let m = SpendMonth(c.row.transDate)
            let goals = afterGoalsByMonth[m] ?? []
            var names: [String] = []
            for g in goals {
                guard !g.cardIDs.isEmpty, g.cardIDs.contains(cid) else { continue }
                guard g.progress.interval.start <= c.row.transDate && c.row.transDate < g.progress.interval.end else { continue }
                let channelOK = c.channel == .unknown ? g.channels.contains(.unknown) : g.channels.contains(c.channel)
                guard channelOK else { continue }
                if names.count < 4, !names.contains(g.title) { names.append(g.title) }
            }
            tags[c.uid] = names
        }

        return BillImportPlan(previewEntries: previewEntries, goalDeltas: deltas, rowGoalTags: tags,
                              touchedCheckpointKeys: touchedKeys, beforeCheckpoints: beforeMap, afterCheckpoints: afterMap,
                              excludedByKind: excluded)
    }

    @discardableResult
    @MainActor
    static func commit(library: CardLibrary, candidates: [BillCandidateRow], statements: [BillStatement],
                       resetMonthlyManual: Bool, resetCrossPeriodManual: Bool,
                       extraProcessedMessageKeys: Set<String> = [],
                       defaults: UserDefaults = .standard) throws -> (added: Int, skippedCheckpoints: Int, message: String) {
        let plan = makePlan(library: library.data, candidates: candidates, statements: statements,
                            resetMonthlyManual: resetMonthlyManual, resetCrossPeriodManual: resetCrossPeriodManual)
        let oldRules = loadChannelRules(defaults: defaults)
        let oldProcessed = loadProcessedMessageKeys(defaults: defaults)

        var addedIDs: [UUID] = []
        var skippedCP = 0
        var appliedKeys: [String] = []
        var appliedBefore: [String: SpendCheckpoint] = [:]
        var appliedAfter: [String: SpendCheckpoint] = [:]

        try library.updateSpending { ledger in
            let existingFP = Set(ledger.entries.compactMap(\.receiptFingerprint))
            let existingIDs = Set(ledger.entries.map(\.id))
            let toAdd = plan.previewEntries.filter { entry in
                guard let fp = entry.receiptFingerprint else { return false }
                return !existingFP.contains(fp) && !existingIDs.contains(entry.id)
            }
            ledger.entries.append(contentsOf: toAdd)
            addedIDs = toAdd.map(\.id)

            for key in plan.touchedCheckpointKeys {
                let current = ledger.manualProgress?[key]
                if current == plan.beforeCheckpoints[key] {
                    ledger.setCheckpoint(plan.afterCheckpoints[key], for: key)
                    appliedKeys.append(key)
                    if let b = plan.beforeCheckpoints[key] { appliedBefore[key] = b }
                    if let a = plan.afterCheckpoints[key] { appliedAfter[key] = a }
                } else {
                    skippedCP += 1
                }
            }
        }

        let addedSet = Set(addedIDs)
        let addedStatementIDs = Set(candidates.filter { addedSet.contains(BillDigest.uuid(fromHex: $0.row.id)) }.map(\.statementID))
        let newMessageKeys = Set(statements.filter { addedStatementIDs.contains($0.id) }.map(\.messageKey)).union(extraProcessedMessageKeys)
        let mergedProcessed = oldProcessed.union(newMessageKeys)
        if let data = try? JSONEncoder().encode(mergedProcessed.sorted()) {
            defaults.set(data, forKey: BillStoreKeys.importedMessages)
        }

        var newRules = oldRules
        for c in candidates where c.userEditedChannel {
            newRules[ruleKey(bank: c.bank, memo: c.row.memo)] = c.channel
        }
        if let rdata = try? JSONEncoder().encode(newRules) {
            defaults.set(rdata, forKey: BillStoreKeys.channelRules)
        }

        if !addedIDs.isEmpty || !appliedKeys.isEmpty || !newMessageKeys.isEmpty {
            let snapshot = BillImportUndo(createdAt: Date(),
                                          summary: "新增 \(addedIDs.count) 笔流水" + (appliedKeys.isEmpty ? "" : "、更新 \(appliedKeys.count) 项手填校准"),
                                          addedEntryIDs: addedIDs, checkpointKeysTouched: appliedKeys,
                                          checkpointsBefore: appliedBefore, checkpointsAfter: appliedAfter,
                                          channelRulesBefore: oldRules, messageKeysAdded: newMessageKeys.sorted())
            if let udata = try? JSONEncoder().encode(snapshot) {
                defaults.set(udata, forKey: BillStoreKeys.undoSnapshot)
            }
        }

        let summary = "已导入 \(addedIDs.count) 笔账单消费流水" + (appliedKeys.isEmpty ? "" : "，并让 \(appliedKeys.count) 项进度改按账单流水计算")
        let fullMsg = skippedCP > 0 ? summary + "（\(skippedCP) 项手填校准因刚被改动而保留未动）" : summary
        library.announce(fullMsg, warning: skippedCP > 0 || addedIDs.isEmpty)
        return (addedIDs.count, skippedCP, fullMsg)
    }

    @discardableResult
    @MainActor
    static func undo(library: CardLibrary, defaults: UserDefaults = .standard) throws -> (removed: Int, restoredCheckpoints: Int, skippedCheckpoints: Int, message: String) {
        guard let snap = loadUndo(defaults: defaults) else {
            return (0, 0, 0, "没有可撤销的账单导入记录")
        }
        let oldProcessed = loadProcessedMessageKeys(defaults: defaults)
        var removed = 0
        var restored = 0
        var skipped = 0
        let keysToCheck = snap.checkpointKeysTouched.sorted()

        try library.updateSpending { ledger in
            let beforeCount = ledger.entries.count
            let ids = Set(snap.addedEntryIDs)
            ledger.entries.removeAll { ids.contains($0.id) }
            removed = beforeCount - ledger.entries.count
            for key in keysToCheck {
                let current = ledger.manualProgress?[key]
                if current == snap.checkpointsAfter[key] {
                    ledger.setCheckpoint(snap.checkpointsBefore[key], for: key)
                    restored += 1
                } else {
                    skipped += 1
                }
            }
        }

        if let rdata = try? JSONEncoder().encode(snap.channelRulesBefore) {
            defaults.set(rdata, forKey: BillStoreKeys.channelRules)
        }
        let remainingProcessed = oldProcessed.subtracting(snap.messageKeysAdded)
        if let pdata = try? JSONEncoder().encode(remainingProcessed.sorted()) {
            defaults.set(pdata, forKey: BillStoreKeys.importedMessages)
        }
        defaults.removeObject(forKey: BillStoreKeys.undoSnapshot)

        var message = "已撤销上次账单导入：移除 \(removed) 笔流水、恢复 \(restored) 项手填校准"
        if skipped > 0 { message += "（\(skipped) 项因导入后被再次修改而保留当前值）" }
        library.announce(message, warning: skipped > 0 || removed == 0)
        return (removed, restored, skipped, message)
    }
}
