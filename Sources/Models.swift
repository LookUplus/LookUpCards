import Foundation

enum CardKind: String, CaseIterable, Codable {
    case credit, debit

    var title: String { self == .credit ? "信用卡" : "储蓄卡" }
    var icon: String { self == .credit ? "creditcard" : "wallet.bifold" }
    var limitTitle: String { self == .credit ? "信用额度" : "非柜面限额" }
}

struct Card: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var bank = ""
    var network = ""
    var expiry = ""
    var annualFee = ""
    var lastFour = ""
    var sourceID: String?
    var artworkID: Int?
    var type: CardKind?
    var nonCounterLimit: String?
    var creditLimit: String?
    var tailOnly: Bool?
    var customArtwork: Data?
    var customArtworkSource: CardArtworkSource?

    // Existing records and 1Password's Credit Card category use the credit default.
    var kind: CardKind { type ?? .credit }
    var displayBank: String { BankBrand.displayName(for: bank) }

    var limit: String? {
        get { kind == .credit ? creditLimit : nonCounterLimit }
        set {
            if kind == .credit { creditLimit = newValue }
            else { nonCounterLimit = newValue }
        }
    }

    mutating func normalizeImportedName() {
        if kind == .credit, BankBrand.match(bank)?.id == "hsbc",
           name.caseInsensitiveCompare("Pulse Diamond Credit Card") == .orderedSame {
            name = "Pulse 双币钻石卡"
        }
        guard kind == .debit, let separator = name.lastIndex(of: "·") else { return }
        let title = name[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = name[name.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:(?:[¥￥]|HK\$|US\$)\s*)?[0-9]+(?:[,，][0-9]{3})*(?:[.．][0-9]+)?\s*(?:[万萬千]\s*)?(?:元|[万萬千]|港币|港幣|港元|美元|人民币|人民幣)$"#
        guard !title.isEmpty, amount.folding(options: .widthInsensitive, locale: nil)
            .range(of: pattern, options: .regularExpression) != nil else { return }
        name = title
        nonCounterLimit = amount
    }
}

enum BenefitKind: String, CaseIterable, Codable, Identifiable {
    case annualFee = "年费"
    case spending = "消费达标"
    case points = "积分"
    case travel = "出行"
    case offer = "活动"
    case repayment = "还款"
    case other = "其他"

    var id: Self { self }

    var icon: String {
        switch self {
        case .annualFee: "calendar.badge.clock"
        case .spending: "chart.bar.xaxis"
        case .points: "sparkles"
        case .travel: "airplane"
        case .offer: "gift"
        case .repayment: "arrow.left.arrow.right"
        case .other: "bell"
        }
    }

    static func infer(_ title: String) -> Self {
        if title.contains("年费") || title.contains("刷免") { return .annualFee }
        if title.contains("还款") || title.contains("分期") { return .repayment }
        if ["延误", "机票", "机场", "贵宾", "酒店", "接送", "出行", "高铁"].contains(where: title.contains) { return .travel }
        if ["积分", "里程", "龙珠", "分享兑", "时光好礼"].contains(where: title.contains) { return .points }
        if ["达标", "消费", "满额", "满5笔", "满 5 笔"].contains(where: title.contains) { return .spending }
        if ["礼", "登记", "返利", "返现", "兑换", "领券", "活动", "立减"].contains(where: title.contains) { return .offer }
        return .other
    }
}

enum Frequency: String, Codable, CaseIterable {
    case daily, weekly, monthly, yearly

    var label: String {
        switch self {
        case .daily: "天"
        case .weekly: "周"
        case .monthly: "月"
        case .yearly: "年"
        }
    }
}

struct RepeatRule: Codable, Equatable {
    var frequency: Frequency
    var interval = 1
    var weekdays: [Int] = []
    var monthDays: [Int] = []
    var end: Date?
    var count: Int?
    var weekdayOrdinals: [Int] = []
    var months: [Int] = []
    var weekOfYear: [Int] = []
    var dayOfYear: [Int] = []
    var positions: [Int] = []
    var firstWeekday = 0

    var label: String {
        var parts = [interval == 1 ? "每\(frequency.label)" : "每 \(interval) \(frequency.label)"]
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        if !weekdays.isEmpty {
            parts.append(weekdays.enumerated().compactMap { index, day -> String? in
                guard (1...7).contains(day) else { return nil }
                let ordinal = weekdayOrdinals.indices.contains(index) ? weekdayOrdinals[index] : 0
                let week = ordinal > 0 ? "第 \(ordinal) 个" : (ordinal == -1 ? "最后一个" : (ordinal < 0 ? "倒数第 \(-ordinal) 个" : ""))
                return week + "周" + names[day - 1]
            }.joined(separator: "、"))
        }
        if !monthDays.isEmpty {
            parts.append(monthDays.map { $0 == -1 ? "月末" : ($0 > 0 ? "\($0) 日" : "倒数第 \(-$0) 日") }.joined(separator: "、"))
        }
        if !months.isEmpty { parts.append(months.map { "\($0) 月" }.joined(separator: "、")) }
        if let end { parts.append("至 " + Dates.day(end)) }
        if let count { parts.append("共 \(count) 次") }
        return parts.joined(separator: " · ")
    }
}

struct Schedule: Codable, Equatable {
    var date: Date?
    var hasTime = true
    var repeatRules: [RepeatRule] = []
    var components: DateComponents?

    var dateLabel: String {
        guard let date else { return "未设日期" }
        return Dates.label(date, time: hasTime)
    }

    var repeatLabel: String {
        repeatRules.isEmpty ? "单次" : repeatRules.map(\.label).joined(separator: " / ")
    }
}

struct RenewalReview: Codable, Equatable {
    enum Status: String, Codable, CaseIterable, Identifiable {
        case confirmed, provisional, ongoing, limited, ended

        var id: Self { self }

        var label: String {
            switch self {
            case .confirmed: "已公布规则"
            case .provisional: "按续期暂排"
            case .ongoing: "常设规则"
            case .limited: "本批次有效"
            case .ended: "本期已结束"
            }
        }
    }

    var year: Int
    var status: Status
    var summary: String
    var sources: [URL] = []
}

struct Benefit: Identifiable, Codable, Equatable {
    var id = UUID()
    var cardID: UUID?
    var bank = ""
    var title = ""
    var details = ""
    var category: BenefitKind = .other
    var schedule = Schedule()
    var reminderID: String?
    var isCompleted = false
    var sourceTitle: String?
    var source: ReminderSnapshot?
    var detailsEdited = false
    var localScheduleOverride = false
    var localTitleOverride = false
    var isCondensed = false
    var archiveTitle: String?
    var archiveNotes: String?
    var progress: Double?
    var target: Double?
    var progressUnit = "元"
    var reminderTitle: String?
    var renewal: RenewalReview?
    var spendingRule: BenefitSpendingRule?
    var sourceUnavailable: Bool?
    // A link on another device is a status indicator only, never an EventKit identifier.
    var linked: Bool?

    var shortTitle: String {
        let clean = (reminderTitle ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.count <= 44 { return clean }
        return String(clean.prefix(42)) + "…"
    }
}

struct Library: Codable, Equatable {
    var cards: [Card] = []
    var benefits: [Benefit] = []
    var lastImport: Date?
    var activeImported = 0
    var completeImported = 0
    var spending: SpendLedger?
    var mileageComparison: MileageComparison?
    var benefitNoteLinks: [UUID: BenefitNoteLink]?
    var suppressedMonthlyReviewIDs: Set<UUID>?
    var bankProfiles: [BankProfile]?

    var visibleBenefits: [Benefit] {
        benefits.filter { $0.sourceUnavailable != true || SpendMonth.fromReview($0.id) == nil }
    }

    mutating func removeUnavailableMonthlyReviews() {
        let missing = benefits.filter { $0.sourceUnavailable == true && SpendMonth.fromReview($0.id) != nil }
        guard !missing.isEmpty else { return }
        let ids = Set(missing.map(\.id))
        suppressedMonthlyReviewIDs = (suppressedMonthlyReviewIDs ?? []).union(ids)
        benefits.removeAll { ids.contains($0.id) }
    }
}

enum Dates {
    static func day(_ date: Date) -> String { label(date, time: false) }

    static func label(_ date: Date, time: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = time ? "yyyy/M/d HH:mm" : "yyyy/M/d"
        return formatter.string(from: date)
    }

    static func badge(_ date: Date?) -> String {
        guard let date else { return "未排期" }
        let difference = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now),
                                                         to: Calendar.current.startOfDay(for: date)).day ?? 0
        switch difference {
        case ..<0: return "已到期"
        case 0: return "今天"
        case 1: return "明天"
        default:
            return "\(Calendar.current.component(.month, from: date))/\(Calendar.current.component(.day, from: date))"
        }
    }
}

enum CardMatching {
    static let names: [(bank: String, aliases: [String])] = [
        ("建设银行", ["建行", "建设", "大山白", "尊享白金", "龙卡", "正青春", "时光好礼"]),
        ("招商银行", ["招行", "招商", "鸟白", "华住", "自由人生"]),
        ("农业银行", ["农行", "农业", "农银"]),
        ("中信银行", ["中信", "悦卡", "9分享兑", "9 分享兑"]),
        ("平安银行", ["平安", "精英白", "悦享", "支付升级礼"]),
        ("兴业银行", ["兴业", "行悠白", "悠逸", "龙珠"]),
        ("汇丰银行", ["汇丰银行（中国）", "汇丰银行(中国)", "汇丰中国", "HSBC China"]),
        ("滙豐銀行", ["汇丰香港", "滙豐", "匯豐", "HSBC", "Pulse", "最紅自主", "最红自主"]),
        ("汇丰银行", ["汇丰银行"]),
        ("眾安銀行", ["众安银行", "眾安銀行", "ZA Bank"]),
        ("广发银行", ["广发", "臻萃"]),
        ("工商银行", ["工行", "工商", "新锐未来"]),
        ("中国银行", ["中国银行", "中行"]),
        ("交通银行", ["交通银行", "交行"]),
        ("浦发银行", ["浦发"]),
        ("民生银行", ["民生"]),
        ("浙商银行", ["浙商"]),
        ("渣打银行", ["渣打"]),
        ("邮储银行", ["邮储", "邮政储蓄", "郵儲", "郵政儲蓄"]),
        ("华夏银行", ["华夏", "華夏"]),
        ("光大银行", ["光大"])
    ]

    static let productAliases = [
        ("尊享白金", ["大山白", "尊享白金"]),
        ("自由人生", ["鸟白", "自由人生"]),
        ("华住会", ["华住"]),
        ("京东 PLUS", ["农业京东", "京东 PLUS"]),
        ("星巴克", ["星巴克"]),
        ("正青春", ["正青春"]),
        ("臻萃", ["臻萃"]),
        ("新锐未来", ["新锐未来"]),
        ("Safari", ["Safari"]),
        ("精英白金", ["精英白", "精英白金"]),
        ("悦享白金", ["悦享"]),
        ("行卡白金", ["行悠白", "悠系列", "行卡白金", "运通行卡"]),
        ("悠逸商旅", ["悠逸"]),
        ("全球支付", ["全球支付"]),
        ("全币种国际白金", ["全币种白金", "全币种国际白金"]),
        ("悦卡金", ["悦卡"]),
        ("Pulse", ["Pulse", "最紅自主", "最红自主"])
    ]

    static func bank(in text: String) -> String {
        if let brand = BankBrand.match(text) { return brand.name }
        let issuer = text.split(separator: "｜", maxSplits: 1).first.map(String.init) ?? text
        if let brand = BankBrand.match(issuer) { return brand.name }
        // Prefer a named issuer over a product nickname shared by multiple banks.
        let prefix = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        let brand = BankBrand.all.compactMap { brand -> (name: String, length: Int)? in
            let length = ([brand.name] + brand.aliases).filter { alias in
                guard let match = prefix.range(of: alias, options: [.anchored, .caseInsensitive, .widthInsensitive]) else { return false }
                if alias.last?.isASCII == true, let next = prefix[match.upperBound...].first,
                   next.isASCII && next.isLetter { return false }
                return true
            }.map(\.count).max()
            return length.map { (brand.name, $0) }
        }.max { $0.length < $1.length }
        if let brand { return brand.name }
        return names.first(where: { entry in entry.aliases.contains { text.localizedCaseInsensitiveContains($0) } })?.bank ?? ""
    }

    static func card(in title: String, from cards: [Card]) -> Card? {
        let bankName = bank(in: title)
        let identity = title.split(separator: "｜", maxSplits: 1).first.map(String.init) ?? title
        let network = CardNetwork.match(identity)
        let pool = cards.filter {
            $0.kind == .credit &&
                (bankName.isEmpty || $0.displayBank == bankName || bank(in: $0.bank) == bankName) &&
                (network == nil || CardNetwork.match($0.network) == network)
        }
        let direct = pool.filter { !$0.name.isEmpty && title.localizedCaseInsensitiveContains($0.name) }
        if direct.count == 1 { return direct.first }
        for (product, aliases) in productAliases where aliases.contains(where: { title.localizedCaseInsensitiveContains($0) }) {
            let matches = pool.filter { $0.name.localizedCaseInsensitiveContains(product) }
            if matches.count == 1 { return matches.first }
            if matches.count > 1, !title.contains("附卡"), !title.contains("附属") {
                let main = matches.filter { !$0.name.contains("附卡") && !$0.name.contains("附属") }
                if main.count == 1 { return main.first }
            }
        }
        return nil
    }
}
