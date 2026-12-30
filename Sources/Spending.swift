import Foundation

struct SpendMonth: Codable, Hashable, Comparable, Identifiable {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.firstWeekday = 2
        return calendar
    }()

    static let first = Self(year: 2026, month: 12)
    static let last = Self(year: 2027, month: 12)
    static let supported: [Self] = [first] + (1...12).map { Self(year: 2027, month: $0) }
    static var current: Self { min(last, max(first, Self(.now))) }

    static var entryDates: ClosedRange<Date> {
        let start = Self(year: 2026, month: 1).interval.start
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let end = max(last.interval.end, tomorrow).addingTimeInterval(-1)
        return start...end
    }

    let year: Int
    let month: Int

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    init(_ date: Date) {
        let parts = Self.calendar.dateComponents([.year, .month], from: date)
        self.init(year: parts.year!, month: parts.month!)
    }

    var id: String { String(format: "%04d.%02d", year, month) }
    var label: String { "\(year) 年 \(month) 月" }
    var interval: DateInterval { Self.calendar.dateInterval(of: .month, for: date(day: 1))! }
    var days: [Date] {
        let range = Self.calendar.range(of: .day, in: .month, for: interval.start)!
        return range.map { date(day: $0) }
    }

    func date(day: Int, hour: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    static func shortDay(_ date: Date) -> String {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return String(format: "%02d/%02d", parts.month!, parts.day!)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { (lhs.year, lhs.month) < (rhs.year, rhs.month) }

    var reviewID: UUID {
        UUID(uuidString: String(format: "6C510066-44C7-43CC-9C8E-2B97A1%04d%02d", year, month))!
    }

    static func fromReview(_ id: UUID) -> Self? { supported.first { $0.reviewID == id } }
}

enum SpendCurrency: String, CaseIterable, Codable, Identifiable, Sendable {
    case cny, hkd
    var id: Self { self }
    var label: String { self == .cny ? "人民币" : "港元" }
    var symbol: String { self == .cny ? "¥" : "HK$" }

    static func preferred(for bank: String?) -> Self {
        guard let bank, let brand = BankBrand.match(bank) else { return .cny }
        return ["hsbc", "za"].contains(brand.id) ? .hkd : .cny
    }
}

enum SpendGroup: String, CaseIterable, Codable, Identifiable {
    case alipay = "支付宝", wechat = "微信", other = "其他"
    var id: Self { self }
    var icon: String {
        switch self {
        case .alipay: "a.circle"
        case .wechat: "bubble.left.and.bubble.right"
        case .other: "creditcard"
        }
    }
}

enum SpendChannel: String, CaseIterable, Codable, Identifiable, Sendable {
    case alipay = "支付宝", wechat = "微信", jd = "京东支付", meituan = "美团支付"
    case douyin = "抖音支付", pinduoduo = "多多支付", cheng = "程支付"
    case applePay = "Apple Pay", unionPay = "云闪付 / 银联二维码", cardPresent = "实体刷卡"
    case other = "其他支付", unknown = "渠道待核对"

    var id: Self { self }
    var group: SpendGroup? {
        switch self {
        case .alipay: .alipay
        case .wechat: .wechat
        case .unknown: nil
        default: .other
        }
    }
    static let wallets: Set<Self> = [.alipay, .wechat]
    static let seven: Set<Self> = [.alipay, .wechat, .jd, .meituan, .douyin, .pinduoduo, .cheng]
}

enum SpendScene: String, CaseIterable, Codable, Identifiable {
    case ordinary = "普通消费", jd = "京东 App", tmall = "天猫 App", douyin = "抖音 App"
    case freshippo = "盒马 App / 门店", gfCafe = "广发指定茶咖", huazhu = "华住官方渠道"
    case huazhuOverseas = "境外华住官方渠道"
    case overseas = "境外线下", overseasOnline = "境外线上", pulseChinaMacau = "内地 / 澳门合格签账"
    var id: Self { self }
    static let safariShopping: Set<Self> = [.jd, .tmall, .douyin, .freshippo]
}

enum SpendMoney {
    private static let limit: Decimal = 999_999_999_999

    static func cents(_ text: String) -> Int64? {
        let cleaned = text.folding(options: .widthInsensitive, locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "¥", with: "")
        guard let decimal = literal(cleaned), decimal > 0 else { return nil }
        return NSDecimalNumber(decimal: decimal * 100).int64Value
    }

    static func expression(_ text: String) -> Int64? {
        let normalized = text.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
        guard normalized.utf8.count <= 160 else { return nil }
        var calculator = Calculator(input: Array(normalized))
        guard var result = calculator.sum(), calculator.finished, result >= 0, result <= limit else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &result, 2, .plain)
        return NSDecimalNumber(decimal: rounded * 100).int64Value
    }

    private static func literal(_ text: String) -> Decimal? {
        guard text.range(of: #"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]{1,2})?$"#,
                         options: .regularExpression) != nil,
              let decimal = Decimal(string: text.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")),
              decimal <= limit else { return nil }
        return decimal
    }

    static func editable(_ cents: Int64) -> String {
        NSDecimalNumber(decimal: Decimal(cents) / 100).stringValue
    }

    private struct Calculator {
        let input: [Character]
        private var index = 0

        var finished: Bool { index == input.count }

        init(input: [Character]) { self.input = input }

        mutating func sum() -> Decimal? {
            guard var amount = product() else { return nil }
            while let operation = peek(), operation == "+" || operation == "-" {
                index += 1
                guard let next = product() else { return nil }
                amount = operation == "+" ? amount + next : amount - next
            }
            return amount
        }

        private mutating func product() -> Decimal? {
            guard var amount = factor() else { return nil }
            while let operation = peek(), operation == "*" || operation == "/" {
                index += 1
                guard let next = factor(), operation != "/" || next != 0 else { return nil }
                amount = operation == "*" ? amount * next : amount / next
            }
            return amount
        }

        private mutating func factor() -> Decimal? {
            if peek() == "(" {
                index += 1
                guard let amount = sum(), peek() == ")" else { return nil }
                index += 1
                return amount
            }
            if peek() == "¥" {
                index += 1
                _ = peek()
            }
            let start = index
            while index < input.count, "0123456789,.".contains(input[index]) { index += 1 }
            return SpendMoney.literal(String(input[start..<index]))
        }

        private mutating func peek() -> Character? {
            while index < input.count, input[index].isWhitespace { index += 1 }
            return index == input.count ? nil : input[index]
        }
    }

    static func label(_ cents: Int64, _ currency: SpendCurrency = .cny) -> String {
        let amount = Decimal(cents) / 100
        return currency.symbol + amount.formatted(.number.precision(.fractionLength(cents % 100 == 0 ? 0 : 2)))
    }

    static func creditLimit(_ text: String?) -> Int64? {
        guard var text else { return nil }
        text = text.replacingOccurrences(of: "人民币", with: "").replacingOccurrences(of: "元", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("万"), let amount = cents(String(text.dropLast())) { return amount * 100 }
        return cents(text).map { $0 / 100 }
    }
}

enum SpendPaymentStatus: String, CaseIterable, Codable, Identifiable {
    case paid, planned

    var id: Self { self }
    var label: String { self == .paid ? "已刷" : "待刷" }
    var tag: String { self == .paid ? "✅" : "❌" }
    var title: String { "\(tag) \(label)" }
}

struct SpendEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var cardID: UUID?
    var amount: Int64
    var currency: SpendCurrency
    var date: Date
    var channel: SpendChannel
    var scene: SpendScene = .ordinary
    var counts = true
    var memo = ""
    var orderAmount: Int64?
    var bankHint: String?
    var reportedBy: Date?
    var grossOnly: Bool?
    var receiptFingerprint: String?
    var recipient: String?
    var paymentStatus: SpendPaymentStatus?

    var hasExactDate: Bool { reportedBy == nil }
    var status: SpendPaymentStatus { paymentStatus ?? .paid }
    var isPaid: Bool { status == .paid }
    var actualAmount: Int64 { isPaid && grossOnly != true ? amount : 0 }

    func suggestedPaymentDate(on today: Date = .now) -> Date {
        SpendMonth.calendar.startOfDay(for: today)
    }

    mutating func moveRecipientMarkersFromMemo() {
        let markers = memo.compactMap(Self.recipientMarker)
        guard !markers.isEmpty else { return }

        let existing = recipient?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var seen = Set(existing.compactMap(Self.recipientMarker))
        let newMarkers = markers.filter { seen.insert($0).inserted }
        recipient = ([existing] + newMarkers).filter { !$0.isEmpty }.joined(separator: " · ")

        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·｜|/、，,；;"))
        memo = memo.components(separatedBy: " · ")
            .map { segment in
                segment.filter { Self.recipientMarker($0) == nil }.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }.joined(separator: " · ")
            .trimmingCharacters(in: separators)
    }

    private static func recipientMarker(_ character: Character) -> String? {
        switch character {
        case "☀", "☀\u{FE0E}", "☀️": "☀️"
        case "☁", "☁\u{FE0E}", "☁️": "☁️"
        default: nil
        }
    }
}

struct SpendMemoFilter: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var keyword: String

    static let presets = [Self(keyword: "☀️"), Self(keyword: "☁️")]

    var title: String { name.isEmpty ? keyword : name }

    var isValid: Bool { !Self.searchable(keyword).isEmpty }

    func matches(_ entry: SpendEntry) -> Bool {
        let term = Self.searchable(keyword)
        guard !term.isEmpty else { return false }
        return [entry.recipient ?? "", entry.memo].contains {
            Self.searchable($0).localizedStandardContains(term)
        }
    }

    private static func searchable(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{FE0E}", with: "")
            .replacingOccurrences(of: "\u{FE0F}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SpendEntrySelection {
    let matching: [SpendEntry]
    let visible: [SpendEntry]

    init(entries: [SpendEntry], memo: SpendMemoFilter?, status: SpendPaymentStatus?) {
        let rows = memo.map { entries.filter($0.matches) } ?? entries
        matching = rows
        visible = status.map { target in rows.filter { $0.status == target } } ?? rows
    }
}

struct SpendLedger: Codable, Equatable {
    var entries: [SpendEntry] = []
    var enrolled: Set<String> = []
    var hiddenGoalIDs: Set<String>?
    var birthdayMonth: Int?
    var remindersEnabled = false
    var manualProgress: [String: SpendCheckpoint]?

    mutating func moveRecipientMarkersFromMemos() {
        for index in entries.indices {
            entries[index].moveRecipientMarkersFromMemo()
        }
    }

    func monthsForLedger(including selection: SpendMonth) -> [SpendMonth] {
        var months = Set(SpendMonth.supported)
        months.insert(selection)
        for entry in entries { months.insert(SpendMonth(entry.date)) }
        if let earliest = months.filter({ $0 < SpendMonth.first }).min() {
            var cursor = earliest
            while cursor < SpendMonth.first {
                months.insert(cursor)
                cursor = SpendMonth(SpendMonth.calendar.date(byAdding: .month, value: 1, to: cursor.interval.start)!)
            }
        }
        return months.sorted()
    }

    mutating func setEnrolled(_ enabled: Bool, for keys: [String]) {
        guard let first = keys.first else { return }
        enrolled.subtract(keys)
        if enabled { enrolled.insert(first) }
    }

    func isHidden(_ goalID: String) -> Bool { hiddenGoalIDs?.contains(goalID) == true }

    mutating func setHidden(_ hidden: Bool, goalID: String) {
        var ids = hiddenGoalIDs ?? []
        if hidden { ids.insert(goalID) } else { ids.remove(goalID) }
        hiddenGoalIDs = ids.isEmpty ? nil : ids
    }

    func enrollmentKey(_ id: String, _ month: SpendMonth) -> String { "\(id)/\(month.id)" }

    mutating func setCheckpoint(_ checkpoint: SpendCheckpoint?, for key: String) {
        var checkpoints = manualProgress ?? [:]
        checkpoints[key] = checkpoint
        manualProgress = checkpoints.isEmpty ? nil : checkpoints
    }
}

struct BenefitSpendingRule: Codable, Equatable {
    enum Period: String, CaseIterable, Identifiable, Codable {
        case monthly = "每月", yearly = "每年", fixed = "指定活动期"
        var id: Self { self }
    }

    var period: Period = .monthly
    var starts = SpendMonth.current.interval.start
    var ends = SpendMonth.current.days.last ?? Date.now
    var currency: SpendCurrency = .cny
    var channels: Set<SpendChannel> = []
    var amount: Int64?
    var purchases: Int64?
    var minimumPurchase: Int64?
    var points: Int64?
    var reward = ""
    var requiresEnrollment = false
    var anyTargetSuffices: Bool?
    var minimumForCountOnly: Bool?
    var progressKey: String?
    var replacesTemplate: String?

    func interval(in month: SpendMonth) -> DateInterval? {
        switch period {
        case .monthly: return month.interval
        case .yearly:
            return DateInterval(start: SpendMonth(year: month.year, month: 1).interval.start,
                                end: SpendMonth(year: month.year + 1, month: 1).interval.start)
        case .fixed:
            let calendar = SpendMonth.calendar
            let start = calendar.startOfDay(for: starts)
            guard let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: ends)),
                  start < end, start < month.interval.end, end > month.interval.start else { return nil }
            return DateInterval(start: start, end: end)
        }
    }
}

struct SpendCheckpoint: Codable, Equatable {
    let through: Date
    let values: [String: Int64]
    var includesCutoffWeek: Bool? = nil

    // Earlier versions treated the cutoff week as part of every positive weekly total.
    var countsCutoffWeek: Bool { (values["weeks"] ?? 0) > 0 && (includesCutoffWeek ?? true) }
}

struct SpendProgressField: Identifiable {
    enum Unit {
        case money(SpendCurrency), purchases, days, weeks, points, miles

        var inputName: String {
            switch self {
            case .money: "累计"
            case .purchases: "笔数"
            case .days: "天数"
            case .weeks: "周数"
            case .points: "积分"
            case .miles: "里程"
            }
        }

        func display(_ value: Int64) -> String {
            switch self {
            case .money(let currency): SpendMoney.label(value, currency)
            case .purchases: "\(value.formatted()) 笔"
            case .days: "\(value.formatted()) 天"
            case .weeks: "\(value.formatted()) 周"
            case .points: "\(value.formatted()) 分"
            case .miles: "\(value.formatted()) 里程"
            }
        }

        func editable(_ value: Int64) -> String {
            switch self {
            case .money: SpendMoney.editable(value)
            case .purchases, .days, .weeks, .points, .miles: String(value)
            }
        }

        func parse(_ input: String) -> Int64? {
            switch self {
            case .money:
                return SpendMoney.expression(input)
            case .points, .miles:
                guard let amount = SpendMoney.expression(input), amount.isMultiple(of: 100) else { return nil }
                return amount / 100
            case .purchases, .days, .weeks:
                let text = input.folding(options: .widthInsensitive, locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let count = Int64(text), (0...1_000_000).contains(count) else { return nil }
                return count
            }
        }
    }

    private enum Source {
        case amounts([SpendEntry])
        case occurrences([Date])
        case entered
    }

    let id: String
    let label: String
    let unit: Unit
    private let source: Source
    let singleCardMaximum: Bool
    let maximumCount: Int64?

    var isManualOnly: Bool {
        if case .entered = source { return true }
        return false
    }

    static func entered(_ label: String, id: String, unit: Unit, maximum: Int64? = nil) -> Self {
        .init(id: id, label: label, unit: unit, source: .entered, singleCardMaximum: false, maximumCount: maximum)
    }

    static func amount(_ label: String, _ entries: [SpendEntry], id: String = "amount",
                       currency: SpendCurrency = .cny, singleCardMaximum: Bool = false) -> Self {
        .init(id: id, label: label, unit: .money(currency), source: .amounts(entries),
              singleCardMaximum: singleCardMaximum, maximumCount: nil)
    }

    static func purchases(_ label: String, _ entries: [SpendEntry]) -> Self {
        occurrences(label, entries.map(\.date), id: "purchases", unit: .purchases)
    }

    static func occurrences(_ label: String, _ dates: [Date], id: String, unit: Unit, maximum: Int? = nil) -> Self {
        .init(id: id, label: label, unit: unit, source: .occurrences(dates),
              singleCardMaximum: false, maximumCount: maximum.map(Int64.init))
    }

    func weekQualified(through date: Date) -> Bool {
        let calendar = SpendMonth.calendar
        guard case .weeks = unit, case .occurrences(let dates) = source,
              let week = calendar.dateInterval(of: .weekOfYear, for: date),
              let day = calendar.dateInterval(of: .day, for: date) else { return false }
        return dates.contains { $0 >= week.start && $0 < day.end }
    }

    func value(_ checkpoint: SpendCheckpoint? = nil, wholeYuan: Bool = false) -> Int64 {
        guard let checkpoint, let amount = checkpoint.values[id] else { return subtotal(wholeYuan: wholeYuan) }
        let base = wholeYuan ? amount / 100 * 100 : amount
        if singleCardMaximum { return max(base, subtotal(wholeYuan: wholeYuan)) }
        let start = SpendMonth.calendar.startOfDay(for: checkpoint.through)
        let later: Date
        if case .weeks = unit, let week = SpendMonth.calendar.dateInterval(of: .weekOfYear, for: start) {
            later = checkpoint.countsCutoffWeek ? week.end : week.start
        } else {
            later = SpendMonth.calendar.date(byAdding: .day, value: 1, to: start)!
        }
        let count = base + subtotal(since: later, wholeYuan: wholeYuan)
        return maximumCount.map { min($0, count) } ?? count
    }

    private func subtotal(since start: Date? = nil, wholeYuan: Bool) -> Int64 {
        switch source {
        case .entered:
            return 0
        case .occurrences(let dates):
            return Int64(start.map { start in dates.count { $0 >= start } } ?? dates.count)
        case .amounts(let recorded):
            let entries = start.map { start in recorded.filter { $0.date >= start } } ?? recorded
            if singleCardMaximum {
                return Dictionary(grouping: entries, by: \.cardID).values.map(\.total).max() ?? 0
            }
            return wholeYuan ? entries.wholeYuan * 100 : entries.total
        }
    }
}

struct SpendGoalProgress {
    let goalID: String
    let key: String
    let interval: DateInterval
    let fields: [SpendProgressField]
    let checkpoint: SpendCheckpoint?

    var isManualOnly: Bool { !fields.isEmpty && fields.allSatisfy(\.isManualOnly) }

    var inputName: String { fields.first?.unit.inputName ?? "累计" }
    var editAction: String { (checkpoint == nil ? "填" : "改") + inputName }

    var dates: ClosedRange<Date> {
        let end = SpendMonth.calendar.date(byAdding: .day, value: -1, to: interval.end)!
        return interval.start...end
    }

    var suggestedDate: Date {
        min(max(SpendMonth.calendar.startOfDay(for: .now), dates.lowerBound), dates.upperBound)
    }

    func value(_ id: String = "amount", wholeYuan: Bool = false) -> Int64 {
        fields.first { $0.id == id }?.value(checkpoint, wholeYuan: wholeYuan) ?? 0
    }
}

enum SpendStatus: Equatable {
    case confirmed, provisional, limited, check
    var label: String {
        switch self {
        case .confirmed: "已有规则"
        case .provisional: "按续期暂排"
        case .limited: "个人有效期"
        case .check: "查当期门槛"
        }
    }
}

struct SpendMeter: Identifiable {
    enum Unit { case currency(SpendCurrency), transactions, days, weeks, points, miles }
    let label: String
    let value: Int64
    let target: Int64
    let unit: Unit
    var requiredForEligibility = true
    var purchaseMinimum: Int64?
    var id: String { label }
    var fraction: Double { target > 0 ? min(1, Double(value) / Double(target)) : 1 }
    var met: Bool { value >= target }
    var text: String { "\(display(value)) / \(display(target))" }
    var remaining: String { met ? "已达到" : "还差 \(display(target - value))" }

    func display(_ amount: Int64) -> String {
        switch unit {
        case .currency(let currency): SpendMoney.label(amount, currency)
        case .transactions: "\(amount.formatted()) 笔"
        case .days: "\(amount.formatted()) 天"
        case .weeks: "\(amount.formatted()) 周"
        case .points: "\(amount.formatted()) 分"
        case .miles: "\(amount.formatted()) 里程"
        }
    }
}

struct SpendGoal: Identifiable {
    let id: String
    let bank: String
    let title: String
    let reward: String
    let rule: String
    let status: SpendStatus
    let cardIDs: Set<UUID>
    let channels: Set<SpendChannel>
    let progress: SpendGoalProgress
    var source: URL?
    var enrollmentKeys: [String] = []
    var enrolled = false
    var carryover = false
    var alternative = false
    var meters: [SpendMeter] = []
    var planningAmount: String?
    var remainingAmount: String?
    var unlockedTiers: [String] = []
    var estimate: String?
    var achievedLabel: String?
    var benefitID: UUID?
    var replacesTemplate: String?

    var editableRule: BenefitSpendingRule {
        let dates = progress.dates
        var rule = BenefitSpendingRule(period: carryover ? .fixed : .monthly,
                                     starts: dates.lowerBound, ends: dates.upperBound,
                                     channels: channels, reward: reward,
                                     requiresEnrollment: enroll, replacesTemplate: id)
        rule.anyTargetSuffices = alternative ? true : nil
        for meter in meters where meter.requiredForEligibility {
            switch meter.unit {
            case .currency(let currency) where rule.amount == nil:
                rule.amount = meter.target
                rule.currency = currency
            case .transactions where rule.purchases == nil:
                rule.purchases = meter.target
                rule.minimumPurchase = meter.purchaseMinimum
                rule.minimumForCountOnly = meter.purchaseMinimum == nil ? nil : true
            case .points where rule.points == nil: rule.points = meter.target
            default: break
            }
        }
        return rule
    }

    var groups: Set<SpendGroup> { Set(channels.compactMap(\.group)) }
    var enroll: Bool { !enrollmentKeys.isEmpty }
    var met: Bool {
        let requirements = meters.filter(\.requiredForEligibility)
        guard !requirements.isEmpty else { return false }
        return alternative ? requirements.contains(where: \.met) : requirements.allSatisfy(\.met)
    }
    var ready: Bool { met && (!enroll || enrolled) }
    var stage: String {
        if meters.isEmpty { return status == .check ? "待核对" : "随消费累积" }
        if enroll && !enrolled { return met ? "条件已达 · 查报名" : "待确认报名" }
        return met ? achievedLabel ?? "达标待查奖励" : "进行中"
    }
}

extension Sequence where Element == SpendEntry {
    var total: Int64 { reduce(0) { $0 + $1.actualAmount } }
    var wholeYuan: Int64 { reduce(0) { $0 + $1.actualAmount / 100 } }
}
