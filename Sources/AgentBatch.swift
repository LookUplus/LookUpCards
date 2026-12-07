import Foundation

struct AgentBatch: Codable {
    let version: Int
    var banks: [BankInput]?
    var cards: [CardInput]?
    var benefits: [BenefitInput]?

    struct BankInput: Codable {
        let name: String
        var website: String?
        var notes: String?
    }

    struct CardInput: Codable {
        var id: UUID?
        var name: String?
        var bank: String?
        var network: String?
        var type: CardKind?
        var annualFee: String?
    }

    struct BenefitInput: Codable {
        var id: UUID?
        var title: String?
        var bank: String?
        var cardID: UUID?
        var cardName: String?
        var category: BenefitKind?
        var details: String?
        var schedule: ScheduleInput?
        var renewal: RenewalReview?
    }

    struct ScheduleInput: Codable {
        var date: Date?
        var hasTime: Bool?
        var repeatRules: [RepeatInput]?

        init(_ schedule: Schedule) {
            date = schedule.date
            hasTime = schedule.hasTime
            repeatRules = schedule.repeatRules.map(RepeatInput.init)
        }

        func value(preserving old: Schedule) throws -> Schedule {
            let rules = try (repeatRules ?? []).map { try $0.value() }
            if date == nil && !rules.isEmpty { throw Problem("循环提醒需要开始日期。") }
            let time = hasTime ?? (date != nil || old.hasTime)
            let components = date == old.date && time == old.hasTime ? old.components : nil
            return Schedule(date: date, hasTime: time, repeatRules: rules, components: components)
        }
    }

    struct RepeatInput: Codable {
        let frequency: Frequency
        var interval: Int?
        var weekdays: [Int]?
        var weekdayOrdinals: [Int]?
        var monthDays: [Int]?
        var months: [Int]?
        var dayOfYear: [Int]?
        var weekOfYear: [Int]?
        var positions: [Int]?
        var firstWeekday: Int?
        var end: Date?
        var count: Int?

        init(_ rule: RepeatRule) {
            frequency = rule.frequency
            interval = rule.interval
            weekdays = rule.weekdays.isEmpty ? nil : rule.weekdays
            weekdayOrdinals = rule.weekdayOrdinals.isEmpty ? nil : rule.weekdayOrdinals
            monthDays = rule.monthDays.isEmpty ? nil : rule.monthDays
            months = rule.months.isEmpty ? nil : rule.months
            dayOfYear = rule.dayOfYear.isEmpty ? nil : rule.dayOfYear
            weekOfYear = rule.weekOfYear.isEmpty ? nil : rule.weekOfYear
            positions = rule.positions.isEmpty ? nil : rule.positions
            firstWeekday = rule.firstWeekday == 0 ? nil : rule.firstWeekday
            end = rule.end
            count = rule.count
        }

        func value() throws -> RepeatRule {
            func signed(_ values: [Int]?, limit: Int) -> Bool {
                (values ?? []).allSatisfy { $0 != 0 && (-limit...limit).contains($0) }
            }
            guard (interval ?? 1) > 0, (count ?? 1) > 0, (0...7).contains(firstWeekday ?? 0),
                  (weekdays ?? []).allSatisfy({ (1...7).contains($0) }),
                  (months ?? []).allSatisfy({ (1...12).contains($0) }),
                  (weekdayOrdinals ?? []).allSatisfy({ (-53...53).contains($0) }),
                  weekdayOrdinals?.isEmpty != false || weekdayOrdinals?.count == weekdays?.count,
                  signed(monthDays, limit: 31), signed(dayOfYear, limit: 366),
                  signed(weekOfYear, limit: 53), signed(positions, limit: 366) else {
                throw Problem("循环规则的间隔、日期或次数无效。")
            }
            return RepeatRule(frequency: frequency, interval: interval ?? 1, weekdays: weekdays ?? [],
                              monthDays: monthDays ?? [], end: end, count: count, weekdayOrdinals: weekdayOrdinals ?? [],
                              months: months ?? [], weekOfYear: weekOfYear ?? [], dayOfYear: dayOfYear ?? [],
                              positions: positions ?? [], firstWeekday: firstWeekday ?? 0)
        }
    }

    static let example = """
    {
      "version": 1,
      "banks": [{"name": "示例银行", "website": "https://example.com"}],
      "cards": [{"name": "示例白金卡", "bank": "示例银行", "network": "银联", "type": "credit"}],
      "benefits": [{
        "title": "核对本月奖励",
        "bank": "示例银行",
        "cardName": "示例白金卡",
        "category": "活动",
        "details": "核对合资格消费和奖励到账情况。",
        "schedule": {
          "date": "2027-01-25T09:00:00+08:00",
          "repeatRules": [{"frequency": "monthly", "monthDays": [25]}]
        }
      }]
    }
    """

    private static let fields: [String: Set<String>] = [
        "批量资料": ["version", "banks", "cards", "benefits"],
        "banks": ["name", "website", "notes"],
        "cards": ["id", "name", "bank", "network", "type", "annualFee"],
        "benefits": ["id", "title", "bank", "cardID", "cardName", "category", "details", "schedule", "renewal"],
        "schedule": ["date", "hasTime", "repeatRules"],
        "repeatRules": ["frequency", "interval", "weekdays", "weekdayOrdinals", "monthDays", "months",
                        "dayOfYear", "weekOfYear", "positions", "firstWeekday", "end", "count"],
        "renewal": ["year", "status", "summary", "sources"]
    ]

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 2_000_000 else { throw Problem("这份资料超过 2 MB，请拆成几批再导入。") }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Problem("请输入一个有效的 JSON 对象。")
        }
        try checkKeys(object, section: "批量资料")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let result = try decoder.decode(Self.self, from: data)
            guard result.version == 1 else { throw Problem("支持的资料版本为 1。") }
            return result
        } catch let failure as DecodingError {
            let path: [CodingKey]
            switch failure {
            case .keyNotFound(let key, let context): path = context.codingPath + [key]
            case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
                path = context.codingPath
            @unknown default: path = []
            }
            let field = path.map { key in key.intValue.map { "第 \($0 + 1) 项" } ?? key.stringValue }
                .joined(separator: " › ")
            throw Problem(field.isEmpty ? "资料格式有误。" : "请核对 \(field) 的字段和格式。")
        }
    }

    private static func checkKeys(_ object: [String: Any], section: String) throws {
        guard let allowed = fields[section] else { return }
        if !Set(object.keys).isSubset(of: allowed) {
            throw Problem("\(section) 含有未支持的字段，请核对示例。")
        }
        for (key, value) in object where fields[key] != nil {
            if let entries = value as? [[String: Any]] {
                for entry in entries { try checkKeys(entry, section: key) }
            } else if let entry = value as? [String: Any] {
                try checkKeys(entry, section: key)
            }
        }
    }

    static func shareableText(_ library: Library) throws -> String {
        let snapshot = Self(
            version: 1,
            banks: library.bankProfiles?.map {
                BankInput(name: $0.name, website: $0.website?.absoluteString, notes: $0.notes)
            },
            cards: library.cards.map {
                CardInput(id: $0.id, name: $0.name, bank: $0.bank, network: $0.network,
                          type: $0.kind, annualFee: $0.annualFee)
            },
            benefits: library.visibleBenefits.filter { !$0.isCompleted && SpendMonth.fromReview($0.id) == nil }.map {
                BenefitInput(id: $0.id, title: $0.title, bank: $0.bank, cardID: $0.cardID,
                             category: $0.category, details: $0.details, schedule: ScheduleInput($0.schedule),
                             renewal: $0.renewal)
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(snapshot), as: UTF8.self)
    }

    func plan(in library: Library) throws -> AgentBatchPlan {
        var updated = library
        var changes: [AgentBatchPlan.Row] = []
        var seenBanks = Set<String>()
        for (offset, input) in (banks ?? []).enumerated() {
            let name = BankBrand.displayName(for: input.name)
            guard !name.isEmpty, seenBanks.insert(Self.key(name)).inserted else {
                throw Problem("第 \(offset + 1) 家银行的名称为空或重复。")
            }
            var profiles = updated.bankProfiles ?? []
            let index = profiles.firstIndex { Self.key($0.name) == Self.key(name) }
            let old = index.map { profiles[$0] }
            var item = old ?? BankProfile(name: name)
            if let website = input.website {
                item.website = website.trimmed.isEmpty ? nil : try Self.website(website)
            }
            if let notes = input.notes { item.notes = notes.trimmed }
            if old == item { continue }
            if let index { profiles[index] = item } else { profiles.append(item) }
            updated.bankProfiles = profiles
            let fields = [old?.website != item.website ? "官网" : nil, (old?.notes ?? "") != item.notes ? "备注" : nil]
                .compactMap { $0 }
            changes.append(.init(symbol: "building.columns", title: name, isNew: old == nil, fields: fields))
        }
        var seenCards = Set<UUID>()
        for (offset, input) in (cards ?? []).enumerated() {
            let row = "第 \(offset + 1) 张卡片"
            let index = try Self.find(id: input.id, in: updated.cards, row: row) {
                Self.key($0.name) == Self.key(input.name ?? "")
                    && Self.bankKey($0.bank) == Self.bankKey(input.bank ?? "")
                    && Self.networkKey($0.network) == Self.networkKey(input.network ?? "")
                    && $0.kind == (input.type ?? .credit)
            }
            let old = index.map { updated.cards[$0] }
            var item = old ?? Card()
            if let name = input.name { item.name = name.trimmed }
            if let bank = input.bank, bank != old?.bank { item.bank = BankBrand.displayName(for: bank) }
            if let network = input.network { item.network = network.trimmed }
            if let type = input.type, item.kind != type || old == nil { item.type = type }
            if let annualFee = input.annualFee { item.annualFee = annualFee.trimmed }
            guard !item.name.isEmpty, seenCards.insert(item.id).inserted else {
                throw Problem("\(row)的名称为空，或同一张卡片已在本批次出现。")
            }
            let artworkContextChanged = old?.bank != item.bank || old?.network != item.network || old?.kind != item.kind
            if artworkContextChanged, let art = item.artworkID, art != CardArtwork.genericID,
               !CardArtwork.choices(for: item).contains(where: { $0.id == art }) {
                item.artworkID = nil
            }
            if old == item { continue }
            if let index { updated.cards[index] = item } else { updated.cards.append(item) }
            let fields = [
                old?.name != item.name ? "卡名" : nil, (old?.bank ?? "") != item.bank ? "银行" : nil,
                (old?.network ?? "") != item.network ? "卡组织" : nil, old?.kind != item.kind ? "卡片类型" : nil,
                (old?.annualFee ?? "") != item.annualFee ? "年费" : nil, old?.artworkID != item.artworkID ? "卡面匹配" : nil
            ].compactMap { $0 }
            changes.append(.init(symbol: item.kind.icon, title: Self.title(item.bank, item.name),
                                 isNew: old == nil, fields: fields))
        }
        var seenBenefits = Set<UUID>()
        for (offset, input) in (benefits ?? []).enumerated() {
            let row = "第 \(offset + 1) 条权益"
            let linking = input.cardID != nil || input.cardName != nil
            let associated = try Self.associatedCard(for: input, cards: updated.cards, row: row)
            let index = try Self.find(id: input.id, in: updated.benefits, row: row) {
                Self.key($0.title) == Self.key(input.title ?? "")
                    && Self.bankKey($0.bank) == Self.bankKey(associated?.bank ?? input.bank ?? "")
                    && $0.cardID == associated?.id && !$0.isCompleted && $0.sourceUnavailable != true
            }
            let old = index.map { updated.benefits[$0] }
            var item = old ?? Benefit()
            if let title = input.title { item.title = title.trimmed }
            if let bank = input.bank, bank != old?.bank { item.bank = BankBrand.displayName(for: bank) }
            if linking { item.cardID = associated?.id }
            if let associated, old?.cardID != associated.id || item.bank != old?.bank {
                item.bank = associated.displayBank
            }
            if let category = input.category { item.category = category }
            if let details = input.details { item.details = details.trimmed }
            if let schedule = input.schedule { item.schedule = try schedule.value(preserving: item.schedule) }
            if let renewal = input.renewal {
                for source in renewal.sources { _ = try Self.website(source.absoluteString) }
                item.renewal = renewal
            }
            guard !item.title.isEmpty, seenBenefits.insert(item.id).inserted else {
                throw Problem("\(row)的标题为空，或同一条权益已在本批次出现。")
            }
            if old == item { continue }
            item = CardLibrary.editedBenefit(item, replacing: old)
            if let index { updated.benefits[index] = item } else { updated.benefits.append(item) }
            let fields = [
                old?.title != item.title ? "标题" : nil, (old?.bank ?? "") != item.bank ? "银行" : nil,
                old?.cardID != item.cardID ? "关联卡片" : nil, old?.category != item.category ? "类别" : nil,
                (old?.details ?? "") != item.details ? "权益细则" : nil, old?.schedule != item.schedule ? "提醒设置" : nil,
                old?.renewal != item.renewal ? "续期记录" : nil
            ].compactMap { $0 }
            changes.append(.init(symbol: item.category.icon, title: Self.title(item.bank, item.title),
                                 isNew: old == nil, fields: fields))
        }
        return AgentBatchPlan(base: library, updated: updated, rows: changes)
    }

    private static func associatedCard(for input: BenefitInput, cards: [Card], row: String) throws -> Card? {
        if let id = input.cardID {
            guard input.cardName == nil, let card = cards.first(where: { $0.id == id }) else {
                throw Problem("\(row)的 cardID 无法对应唯一卡片，请核对关联字段。")
            }
            return card
        }
        guard let name = input.cardName?.trimmed, !name.isEmpty else { return nil }
        let issuer = input.bank.map(bankKey)
        let matches = cards.filter { key($0.name) == key(name) && (issuer == nil || bankKey($0.bank) == issuer) }
        guard matches.count == 1 else { throw Problem("\(row)的卡名无法对应唯一卡片，请改用 cardID。") }
        return matches.first
    }

    private static func find<T: Identifiable>(id: UUID?, in records: [T], row: String,
                                               matches: (T) -> Bool) throws -> Int? where T.ID == UUID {
        if let id {
            guard let index = records.firstIndex(where: { $0.id == id }) else {
                throw Problem("\(row)的 ID 不在当前档案中。")
            }
            return index
        }
        let indexes = records.indices.filter { matches(records[$0]) }
        guard indexes.count <= 1 else { throw Problem("\(row)与多条记录同名，请使用对应 ID。") }
        return indexes.first
    }

    private static func website(_ text: String) throws -> URL {
        guard let url = URL(string: text.trimmed), url.host != nil, url.user == nil, url.password == nil,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            throw Problem("官网和续期来源需要填写有效的网址。")
        }
        return url
    }

    private static func title(_ bank: String, _ name: String) -> String { bank.isEmpty ? name : bank + " · " + name }
    private static func key(_ text: String) -> String { text.trimmed.folding(options: [.widthInsensitive, .caseInsensitive], locale: .current) }
    private static func bankKey(_ bank: String) -> String { key(BankBrand.displayName(for: bank)) }
    private static func networkKey(_ network: String) -> String { CardNetwork.match(network)?.rawValue ?? key(network) }

    struct Problem: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

struct AgentBatchPlan {
    struct Row: Identifiable {
        let id = UUID()
        let symbol: String
        let title: String
        let isNew: Bool
        let fields: [String]
    }

    fileprivate let base: Library
    fileprivate let updated: Library
    let rows: [Row]

    func apply(to library: Library) throws -> Library {
        guard library.cards == base.cards, library.benefits == base.benefits,
              library.bankProfiles == base.bankProfiles else {
            throw AgentBatch.Problem("档案已更新，请重新预览这份资料。")
        }
        var copy = library
        copy.cards = updated.cards
        copy.benefits = updated.benefits
        copy.bankProfiles = updated.bankProfiles
        return copy
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
