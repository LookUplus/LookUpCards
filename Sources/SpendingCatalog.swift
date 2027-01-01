import Foundation

struct SpendCatalog {
    let library: Library
    let month: SpendMonth
    let ledger: SpendLedger

    private static let all = Set(SpendChannel.allCases)
    private static let shiguang = "https://finance.sina.com.cn/wm/2026-03-19/doc-inhrnzrn4144357.shtml"
    private static let ccbOctober = "https://post.smzdm.com/p/a26449kd/"
    private static let ccbDecember = "https://zhesong.com/p-4662649.html"
    private static let abcDecember = "https://www.abchina.com/cn/CreditCard/Special0ffers/All/yyfx20261201.htm"
    private static let citicJoy = "https://creditcard.ecitic.com/h5/info/220510/index.html?cardCenter=99-01-01-32"
    private static let safariShopping = "https://creditcard.ecitic.com/heyue/xieyi489.html"

    init(library: Library, month: SpendMonth) {
        self.library = library
        self.month = month
        ledger = library.spending ?? SpendLedger()
    }

    var goals: [SpendGoal] { availableGoals.filter { !ledger.isHidden($0.id) } }

    var availableGoals: [SpendGoal] {
        let saved = savedBenefitGoals()
        let replaced = Set(saved.compactMap(\.replacesTemplate))
        let templates = [cibDrawGoal()] + cibMileageGoals() + ccbGoals() + abcGoals() + citicGoals() + pingAnGoals() + otherGoals()
        return saved + templates.filter { !$0.cardIDs.isEmpty && !replaced.contains($0.id) }
    }

    private var renewal: SpendStatus { month.year == 2027 ? .provisional : .confirmed }

    private func cards(_ bank: String, containing product: String = "") -> [Card] {
        library.cards.filter {
            $0.kind == .credit && BankBrand.displayName(for: $0.bank) == bank && (product.isEmpty || $0.name.contains(product))
        }
    }

    private func transactions(_ cards: [Card], _ channels: Set<SpendChannel>, currency: SpendCurrency = .cny,
                              interval: DateInterval? = nil, issuerWide: Bool = false, includeGross: Bool = false) -> [SpendEntry] {
        guard !cards.isEmpty else { return [] }
        let ids = Set(cards.map(\.id))
        let banks = Set(cards.map { BankBrand.displayName(for: $0.bank) })
        let period = interval ?? month.interval
        return ledger.entries.filter { entry in
            let cardMatches = entry.cardID.map(ids.contains)
                ?? (issuerWide && banks.contains(BankBrand.displayName(for: entry.bankHint ?? "")))
            return entry.isPaid && entry.counts && cardMatches && channels.contains(entry.channel) && entry.currency == currency &&
                (includeGross || entry.grossOnly != true) && period.start <= entry.date && (entry.reportedBy ?? entry.date) < period.end
        }
    }

    private func progress(_ id: String, _ fields: SpendProgressField..., interval: DateInterval? = nil) -> SpendGoalProgress {
        progress(id, fields, interval: interval)
    }

    private func progress(_ id: String, _ fields: [SpendProgressField], interval: DateInterval?) -> SpendGoalProgress {
        let window = interval ?? month.interval
        let key = ledger.enrollmentKey(id, SpendMonth(window.start))
        let checkpoint = ledger.manualProgress?[key]
        let saved = checkpoint.flatMap { checkpoint -> SpendCheckpoint? in
            guard window.start <= checkpoint.through, checkpoint.through < window.end,
                  fields.contains(where: { checkpoint.values[$0.id] != nil }) else { return nil }
            return checkpoint
        }
        return SpendGoalProgress(goalID: id, key: key, interval: window, fields: fields, checkpoint: saved)
    }

    private func goal(_ progress: SpendGoalProgress, _ title: String, cards: [Card], channels: Set<SpendChannel> = Set(SpendChannel.allCases),
                      reward: String, rule: String, status: SpendStatus? = nil, source: String? = nil,
                      enroll: Bool = false, sharedEnrollment: String? = nil, enrollmentMonths: [SpendMonth]? = nil, carryover: Bool = false,
                      alternative: Bool = false, meters: [SpendMeter] = [], plan: String? = nil,
                      remaining: String? = nil, tiers: [String] = [], estimate: String? = nil,
                      achievedLabel: String? = nil) -> SpendGoal {
        let keys = enroll ? (enrollmentMonths ?? [month]).map {
            ledger.enrollmentKey(sharedEnrollment ?? progress.goalID, $0)
        } : []
        let enrolled = !ledger.enrolled.isDisjoint(with: keys)
        return SpendGoal(id: progress.goalID, bank: BankBrand.displayName(for: cards.first?.bank ?? ""), title: title, reward: reward, rule: rule,
                         status: status ?? renewal, cardIDs: Set(cards.map(\.id)), channels: channels,
                         progress: progress,
                         source: source.flatMap(URL.init(string:)), enrollmentKeys: keys, enrolled: enrolled,
                         carryover: carryover, alternative: alternative, meters: meters,
                         planningAmount: plan, remainingAmount: remaining, unlockedTiers: tiers, estimate: estimate,
                         achievedLabel: achievedLabel)
    }

    private func amount(_ label: String, _ cents: Int64, _ yuan: Int64, currency: SpendCurrency = .cny) -> SpendMeter {
        SpendMeter(label: label, value: cents, target: yuan * 100, unit: .currency(currency))
    }

    private func count(_ label: String, _ value: Int, _ target: Int, unit: SpendMeter.Unit = .transactions,
                       requiredForEligibility: Bool = true, purchaseMinimum: Int64? = nil) -> SpendMeter {
        SpendMeter(label: label, value: Int64(value), target: Int64(target), unit: unit,
                   requiredForEligibility: requiredForEligibility, purchaseMinimum: purchaseMinimum)
    }

    private func funds(_ cents: Int64, _ currency: SpendCurrency = .cny) -> String { SpendMoney.label(cents, currency) }

    private func firstDayOfMonth(_ year: Int, _ month: Int, day: Int = 1) -> Date {
        SpendMonth(year: year, month: month).date(day: day)
    }

    private func savedBenefitGoals() -> [SpendGoal] {
        library.visibleBenefits.compactMap { benefit in
            guard let rule = benefit.spendingRule, let interval = rule.interval(in: month) else { return nil }
            let eligible: [Card]
            if let id = benefit.cardID {
                eligible = library.cards.filter { $0.id == id && $0.kind == .credit }
            } else {
                eligible = cards(BankBrand.displayName(for: benefit.bank))
            }
            let channels = rule.channels.isEmpty ? Self.all : rule.channels
            let entries = transactions(eligible, channels, currency: rule.currency, interval: interval,
                                       issuerWide: benefit.cardID == nil)
            let aboveMinimum = entries.filter { $0.amount >= (rule.minimumPurchase ?? 0) }
            let amountEntries = rule.minimumForCountOnly == true ? entries : aboveMinimum
            let id = rule.progressKey ?? "benefit-spending-\(benefit.id.uuidString.lowercased())"
            var fields: [SpendProgressField] = []
            if rule.amount != nil { fields.append(.amount("合格消费", amountEntries, currency: rule.currency)) }
            if rule.purchases != nil { fields.append(.purchases("合格笔数", aboveMinimum)) }
            if rule.points != nil { fields.append(.entered("银行已发积分", id: "points", unit: .points)) }
            guard !eligible.isEmpty, !fields.isEmpty else { return nil }
            let progress = progress(id, fields, interval: interval)
            var meters: [SpendMeter] = []
            if let target = rule.amount {
                meters.append(SpendMeter(label: "合格消费", value: progress.value(), target: target, unit: .currency(rule.currency)))
            }
            if let target = rule.purchases {
                meters.append(SpendMeter(label: "合格笔数", value: progress.value("purchases"), target: target, unit: .transactions))
            }
            if let target = rule.points {
                meters.append(SpendMeter(label: "银行已发积分", value: progress.value("points"), target: target, unit: .points))
            }
            let summary = benefit.details.isEmpty ? "符合统计条件的已刷记录会自动累计。" : benefit.details
            var result = goal(progress, benefit.title, cards: eligible, channels: channels,
                              reward: rule.reward.isEmpty ? "消费达标" : rule.reward, rule: summary,
                              status: .confirmed, source: benefit.renewal?.sources.first?.absoluteString,
                              enroll: rule.requiresEnrollment, enrollmentMonths: [SpendMonth(interval.start)],
                              carryover: rule.period != .monthly, alternative: rule.anyTargetSuffices == true, meters: meters)
            result.benefitID = benefit.id
            result.replacesTemplate = rule.replacesTemplate
            return result
        }
    }

    private func cibDrawGoal() -> SpendGoal {
        let bank = cards("兴业银行")
        let channels = SpendChannel.seven.union([.unionPay])
        let entries = transactions(bank, channels, issuerWide: true)
        let p = progress("cib-six-draw", .amount("合格线上原始消费", entries.map { entry in
            var counted = entry
            counted.amount = entry.orderAmount ?? entry.amount
            return counted
        }), .purchases("合格线上笔数", entries))
        let purchases = p.value("purchases")
        let total = p.value()
        let tiers = purchases >= 6 ? [3000, 6000].filter { total >= $0 * 100 }.map { funds($0 * 100) + " 档" } : []
        return goal(p, "六积分月刷月有礼", cards: bank, channels: channels,
                    reward: "两档各付 6 积分抽刷卡金券包",
                    rule: month.year >= 2027 ? "核对｜官网 2027Q1 仅公布新户场（限 2026/4/1–2027/3/31 从未持卡新户，老户不符）；旧常规场官方期至 2026/12/31 结束，2027 常规场续期未挂官网。以下按旧档（满 6 笔且 ¥3,000／¥6,000 两档）估算，未在兴业生活确认当期常规场开启前勿按此刷。\n口径｜2026/12 达标资格最迟 2027/1/31 兑换，领券后 30 天有效。" : "活动按客户合并。每月线上消费满 6 笔，总额满 ¥3,000 或 ¥6,000 可解锁相应档，两档可兼得。刷卡金抵扣按原始金额，退款与未入账交易依银行进度校准。云闪付仅计合格线上二维码。第四季度消费至 2026/12/31，12 月取得的资格可至 2027/1/31 兑奖。2027 新一期需核实。",
                    status: month.year >= 2027 ? .check : renewal,
                    source: "https://creditcard.cib.com.cn/promotion/national/20261008.html", enroll: month.year >= 2027,
                    meters: [count("合格线上笔数", Int(purchases), 6), amount("线上累计", total, 6000)],
                    plan: "6 笔且 ¥3,000／¥6,000", tiers: tiers)
    }

    private func cibMileageGoals() -> [SpendGoal] {
        let eligible = cards("兴业银行").filter { card in
            card.name.contains("悠逸商旅") || (card.name.contains("行卡") && card.name.contains("悠"))
        }
        let year = month.year
        let interval = DateInterval(start: firstDayOfMonth(year, 1), end: firstDayOfMonth(year + 1, 1))
        let mileLimit: Int64 = 10_000
        let ratio: Int64 = 10
        let pointLimit = mileLimit * ratio
        return eligible.map { card in
            let progress = progress("cib-annual-miles-\(card.id.uuidString.lowercased())",
                                    .entered("本卡可用积分余额", id: "balance", unit: .points),
                                    .entered("本年已按 10:1 兑换", id: "redeemed", unit: .miles, maximum: mileLimit),
                                    .entered("本年已按 13:1 兑换厦航奖励积分", id: "xiamen", unit: .points, maximum: pointLimit / 13),
                                    interval: interval)
            let balance = progress.value("balance")
            let redeemed = progress.value("redeemed")
            let usedPoints = min(pointLimit, redeemed * ratio + progress.value("xiamen") * 13)
            let unusedPoints = pointLimit - usedPoints
            let missingPoints = max(0, unusedPoints - balance)
            let availablePoints = min(unusedPoints, balance)
            let redeemable = availablePoints / ratio / 500 * 500
            let hasBalance = progress.checkpoint?.values["balance"] != nil
            let detail: String?
            if unusedPoints == 0 {
                detail = "本年已用 \(pointLimit.formatted()) 分"
            } else if hasBalance {
                detail = "当前可兑 \(redeemable.formatted()) 里程，或 \((availablePoints / 13).formatted()) 厦航奖励积分"
            } else {
                detail = "填写本卡可用积分后查看差额"
            }
            let network = CardNetwork.match(card.network)?.name ?? card.network
            let title = "\(year) 里程 · " + [card.name, network].filter { !$0.isEmpty }.joined(separator: " · ")
            let source = card.name.contains("悠逸商旅")
                ? "https://creditcard.cib.com.cn/apply/products/BJseries/yysl.html"
                : "https://creditcard.cib.com.cn/apply/products/BJseries/XKseries/xing1.html"
            return goal(progress, title, cards: [card], reward: "每卡每年优惠兑换共用 100,000 银行积分", rule: """
                口径｜逐卡、按自然年记录。积分进度由本卡可用余额和本年两种比例已消耗的银行积分构成。仍有效的上年余额可以填入本年。
                达标｜每卡年度优惠积分上限为 100,000 分。国航、东航、南航、海航、国泰 10:1，500 里程起；厦航 13:1，1 奖励积分起。
                核对｜填入兴业生活 App 的本卡可用积分余额与本年兑换记录。兑前核对航司、余额及剩余额度。
                """, status: .confirmed, source: source, carryover: true,
                meters: [SpendMeter(label: "积分达标", value: pointLimit - missingPoints, target: pointLimit, unit: .points),
                         SpendMeter(label: "本年已用优惠额度", value: usedPoints, target: pointLimit, unit: .points, requiredForEligibility: false)],
                remaining: hasBalance && missingPoints > 0 ? "距用满优惠额度还差 \(missingPoints.formatted()) 分" : nil,
                estimate: detail, achievedLabel: unusedPoints == 0 ? "本年已兑完" : "积分已足 · 待兑换")
        }
    }

    private func ccbGoals() -> [SpendGoal] {
        month.year >= 2027 ? ccbGoals2027() : ccbGoals2026()
    }

    private func ccbGoals2026() -> [SpendGoal] {
        let bank = cards("建设银行")
        let supplementary = bank.filter { $0.name.contains("附属") || $0.name.contains("附卡") }
        let fast = transactions(bank, SpendChannel.seven)
        let calendar = SpendMonth.calendar
        let eligibleDays = Set(fast.filter { $0.hasExactDate && $0.amount >= 1600 }.map { calendar.startOfDay(for: $0.date) })
        let doubleDays = month.days.filter {
            [6, 16, 26].contains(calendar.component(.day, from: $0)) || calendar.component(.weekday, from: $0) == 7
        }
        let suppIDs = Set(supplementary.map(\.id))
        let supplementaryEntries = fast.filter { $0.cardID.map(suppIDs.contains) == true }
        let addonEntries = supplementaryEntries.filter { $0.hasExactDate && $0.amount >= 1600 }
        let addonDays = Set(addonEntries.map { calendar.startOfDay(for: $0.date) })
        let weekStarts = month.days.filter { calendar.component(.weekday, from: $0) == 2 }
        let weeklyRange = weekStarts.first.map { DateInterval(start: $0, end: calendar.date(byAdding: .day, value: 7, to: weekStarts.last!)!) }
        let weeklyEntries = weeklyRange.map { transactions(bank, SpendChannel.seven, interval: $0) } ?? []
        let weeks = weekStarts.map { start in
            let end = calendar.date(byAdding: .day, value: 7, to: start)!
            return weeklyEntries.filter { $0.hasExactDate && start <= $0.date && $0.date < end }
        }
        let qualifiedWeekDates = weeks.compactMap { entries -> Date? in
            var cents: Int64 = 0
            for (index, entry) in entries.sorted(by: { $0.date < $1.date }).enumerated() {
                cents += entry.actualAmount
                if index >= 2 && cents >= 20_000 { return entry.date }
            }
            return nil
        }
        let weekLabels = weekStarts.map { date in
            let end = calendar.date(byAdding: .day, value: 6, to: date)!
            return "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))–\(calendar.component(.month, from: end))/\(calendar.component(.day, from: end))"
        }.joined(separator: "、")
        let monthTiers: [(Int64, String)] = [(3000,"¥20"), (6000,"¥50"), (15000,"¥100")]
        let baseRules = "口径｜主卡报名后，七渠道合格消费按客户合并主附卡，以实际入账为准。\n"
        let daily = progress("ccb-daily",
                             .occurrences("单笔满 ¥16（每天计 1 笔）", eligibleDays.sorted(),
                                          id: "purchases", unit: .purchases, maximum: month.days.count),
                             .occurrences("其中逢 6 或周六达标天数", doubleDays.filter(eligibleDays.contains),
                                          id: "bonusDays", unit: .days, maximum: doubleDays.count))
        let bonusCount = Int(daily.value("bonusDays"))
        let dailyCount = max(Int(daily.value("purchases")), bonusCount)
        let addon = progress("ccb-supplement",
                             .occurrences("附卡达标天数", addonDays.sorted(), id: "days", unit: .days,
                                          maximum: month.days.count))
        let weekly = progress("ccb-weekly",
                              .occurrences("已达标周数", qualifiedWeekDates, id: "weeks", unit: .weeks,
                                           maximum: weekStarts.count), interval: weeklyRange)
        let coupon = progress("ccb-coupon", .purchases("合格笔数", fast), .amount("合格消费", fast))
        let couponSpend = coupon.value()
        let couponCount = coupon.value("purchases")
        let pack = progress("ccb-pack", .amount("合格网购", fast))
        let wx = progress("ccb-wechat-base", .amount("合格微信消费", fast.filter { $0.channel == .wechat }))
        let treasure = progress("ccb-alipay-treasure", .entered("开通后合格支付宝消费", id: "amount", unit: .money(.cny)))
        return [
            goal(treasure, "支付宝宝藏特权", cards: bank, channels: [.alipay], reward: "每元 1 分、月上限 10,000 分；满 ¥20,000 可另领 20,000 分",
                 rule: "先选建行开通。按当期宝藏页的认可金额填写；达高档后还须领标志。12 月资料为当期规则，次月核对开通资格。",
                 status: .provisional, source: "https://www.sohu.com/a/1099577914_161795", enroll: true,
                 meters: [amount("已开通合格消费", treasure.value(), 20000)], plan: "¥10,000 基础分封顶，¥20,000 查额外领奖"),
            goal(daily, "时光好礼 · 日日积与逢 6", cards: bank, channels: SpendChannel.seven,
                 reward: "日日积 100 分／天，逢 6 或周六再加 100 分",
                 rule: baseRules + "达标｜每天一笔满 ¥16 即可计一次。16 笔为本月记录目标。\n叠加｜6、16、26 日与周六重合时，额外积分只加一次。",
                 source: Self.shiguang, enroll: true,
                 meters: [count("本月记录目标", dailyCount, 16, requiredForEligibility: false),
                          count("日日积", dailyCount, month.days.count, unit: .days),
                          count("逢 6 或周六", bonusCount, doubleDays.count, unit: .days)],
                 plan: "每天单笔满 ¥16"),
            goal(addon, "时光好礼 · 附卡加马", cards: supplementary, channels: SpendChannel.seven,
                 reward: "附卡每个达标日额外 100 分",
                 rule: "达标｜附卡本人单笔满 ¥16，每天计一次，积分计入主卡客户。\n叠加｜可同时参与日日积和逢 6。\n核对｜入口和奖池以当期页面为准。",
                 status: .provisional, source: Self.ccbOctober, enroll: true, sharedEnrollment: "ccb-daily",
                 meters: [count("附卡达标日", Int(addon.value("days")), month.days.count, unit: .days)],
                 plan: "附卡每天单笔 ¥16，可与日奖共用"),
            goal(weekly, "时光好礼 · 周周聚与周聚加马", cards: bank, channels: SpendChannel.seven,
                 reward: "每达标周 1,000 分，全期周周达标预计再加 1,000 分",
                 rule: baseRules + "达标｜每周至少 3 笔，合计满 ¥200。\n期限｜本期指定周为 \(weekLabels)，末周可跨月。\n核对｜周聚加马按近一期规则暂算。",
                 source: Self.shiguang, enroll: true, sharedEnrollment: "ccb-daily",
                 meters: [count("已达标指定周", Int(weekly.value("weeks")), weekStarts.count, unit: .weeks)],
                 plan: "每周至少 3 笔，合计满 ¥200",
                 remaining: nextWeekDescription(weekStarts: weekStarts, weeks: weeks)),
            goal(coupon, "时光好礼 · 月月享", cards: bank, channels: SpendChannel.seven,
                 reward: "最高 ¥100 建行生活京东专区券",
                 rule: baseRules + "报名｜月月享单独报名。\n达标｜合格消费至少 5 笔，再按月累计金额定档。\n档位｜满 ¥3,000 得 ¥20，满 ¥6,000 得 ¥50，满 ¥15,000 得 ¥100，最多一份。\n核对｜次月查看券到账和名额。",
                 source: Self.ccbDecember, enroll: true,
                 meters: [count("合格笔数", Int(couponCount), 5), amount("合格消费", couponSpend, 15000)],
                 plan: "至少 5 笔，最高档 ¥15,000", tiers: couponCount >= 5 ? monthTiers.filter { couponSpend >= $0.0 * 100 }.map(\.1) : []),
            goal(pack, "积分刷刷乐 · 5 倍积分包", cards: bank, channels: SpendChannel.seven,
                 reward: "最多 50,000 龙积分（额外奖励）",
                 rule: "有效期｜订购成功的次月生效。逐月核对实际订购记录。\n达标｜按近期规则，每合格 ¥1 额外 5 分，约 ¥10,000 触顶。\n口径｜七渠道合计封顶，排除跳云闪付。合格微信另满足财付通基础分规则，满 ¥10,000 时可合计 60,000 分。",
                 status: .check, source: "https://post.smzdm.com/p/ad7zlo2d/",
                 enroll: true, meters: [amount("合格网购", pack.value(wholeYuan: true), 10000)], plan: "约 ¥10,000"),
            goal(wx, "微信消费 · 基础龙积分", cards: bank, channels: [.wechat],
                 reward: "近一期微信 1 倍基础龙积分，月封顶约 10,000 分",
                 rule: "口径｜合并估算每月合格微信计分交易。\n叠加｜可与符合条件的活动奖励同时累计。\n核对｜支付宝宝藏特权的开通资格和上限以个人活动页为准。",
                 status: renewal, source: "https://insurance3.ccb.com/cn/creditcard/apply/new_mobile-beta/index.html?Rcmd_InsID=IC1001499&cardId=20230511_1683785889",
                 meters: [amount("合格微信消费", wx.value(wholeYuan: true), 10000)], plan: "约 ¥10,000 微信")
        ]
    }

    private func ccbGoals2027() -> [SpendGoal] {
        let bank = cards("建设银行")
        let openChannels = Self.all.subtracting([.unknown])
        let monthEntries = transactions(bank, openChannels)
        let calendar = SpendMonth.calendar
        let eligibleDays = Set(monthEntries.filter { $0.hasExactDate && $0.amount >= 1600 }.map { calendar.startOfDay(for: $0.date) })
        let doubleDays = month.days.filter {
            [6, 16, 26].contains(calendar.component(.day, from: $0)) || calendar.component(.weekday, from: $0) == 7
        }
        let doubleLabels = doubleDays.map {
            "\(calendar.component(.month, from: $0))/\(calendar.component(.day, from: $0))"
        }.joined(separator: "、")
        let weekStarts = month.days.filter { date in
            guard calendar.component(.weekday, from: date) == 2,
                  let lastDay = calendar.date(byAdding: .day, value: 6, to: date) else { return false }
            return calendar.component(.year, from: lastDay) == month.year &&
                calendar.component(.month, from: lastDay) == month.month
        }
        let weeklyRange = weekStarts.first.map { first -> DateInterval in
            let last = weekStarts.last!
            return DateInterval(start: first, end: calendar.date(byAdding: .day, value: 7, to: last)!)
        }
        let weeklyEntries = weeklyRange.map { transactions(bank, openChannels, interval: $0) } ?? []
        let weeks = weekStarts.map { start in
            let end = calendar.date(byAdding: .day, value: 7, to: start)!
            return weeklyEntries.filter { $0.hasExactDate && start <= $0.date && $0.date < end }
        }
        let qualifiedWeekDates = weeks.compactMap { entries -> Date? in
            var cents: Int64 = 0
            for (index, entry) in entries.sorted(by: { $0.date < $1.date }).enumerated() {
                cents += entry.actualAmount
                if index >= 2 && cents >= 20_000 { return entry.date }
            }
            return nil
        }
        let weekLabels = weekStarts.map { date -> String in
            let end = calendar.date(byAdding: .day, value: 6, to: date)!
            return "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))–\(calendar.component(.month, from: end))/\(calendar.component(.day, from: end))"
        }.joined(separator: "、")
        let janConfirmed = month.year == 2027 && month.month == 1
        let shiguangStatus: SpendStatus = janConfirmed ? .confirmed : .provisional
        let periodNote = janConfirmed
            ? "适用期｜2027/1/1–1/31，已按 1 月官方细则核对（核对日 2027-01-01）。"
            : "适用期｜按 2027 年 1 月官方细则预排，当月门槛、名额与是否延续以建行 App 当期页为准。"
        let officialDetail = "https://mobile.ccb.com/e_report/MerchantDiscount/activity/activity_d.html?DcCp_Avy_ID=YHHD2026121527701&intent=1"
        let jfHelp = "https://jf.ccb.com/exchangecenter/help/index.jhtml?pid=p22"
        let baseRules = "报名｜主卡每月在中国建设银行手机银行 App 搜「时光好礼」（或 信用卡→最新优惠→更多→龙卡信用卡时光好礼）报名一次，四项共用一次报名；主附卡消费合并计算，附卡无需单独报名，未在活动期间报名不可补加。\n渠道｜1 月起活动消费不限制渠道（含微信/支付宝等快捷、云闪付、Apple Pay、实体刷卡等；「渠道待核对」需先确认渠道）。剔除预授权、消费/账单/现金分期、现金转出、取现、年费及手续费/利息/违约金、退款退货金额；以建行账单「交易时间」与金额为准。App 无法获知银行侧报名日，日奖进度按全月流水估算，未报名前日期以银行页为准。\n"
        let daily = progress("ccb-daily",
                             .occurrences("单笔满 ¥16（每天计 1 笔）", eligibleDays.sorted(),
                                          id: "purchases", unit: .purchases, maximum: month.days.count),
                             .occurrences("其中逢 6 或周六达标天数", doubleDays.filter(eligibleDays.contains),
                                          id: "bonusDays", unit: .days, maximum: doubleDays.count))
        let bonusCount = Int(daily.value("bonusDays"))
        let dailyCount = max(Int(daily.value("purchases")), bonusCount)
        let maxDailyPoints = month.days.count * 100 + doubleDays.count * 100
        let weekly = progress("ccb-weekly",
                              .occurrences("已达标周数", qualifiedWeekDates, id: "weeks", unit: .weeks,
                                           maximum: weekStarts.count), interval: weeklyRange)
        let monthly = progress("ccb-coupon", .purchases("合格笔数", monthEntries), .amount("合格消费", monthEntries))
        let monthlySpend = monthly.value()
        let monthlyCount = Int(monthly.value("purchases"))
        let pack = progress("ccb-pack", .amount("合格网购", transactions(bank, SpendChannel.seven)))
        let wx = progress("ccb-wechat-base", .amount("合格微信消费", transactions(bank, [.wechat])))
        let treasure = progress("ccb-alipay-treasure", .entered("开通后合格支付宝消费", id: "amount", unit: .money(.cny)))
        let packRuleCommon = "有效期｜订购成功后次月 1 日生效、有效期一个自然月、到期不自动续订；每月 16 日查看订购的是次月包。请核对个人订单的生效月份。\n达标｜近期规则为七渠道合格消费额外 5 分/元、月上限 50,000 分（约 ¥10,000 拿满）。\n渠道｜仅限微信财付通、支付宝、京东、美团、抖音、拼多多、携程七渠道快捷支付，渠道内跳云闪付不计；注意这与时光好礼 1 月「不限渠道」不同（七渠道消费可同时计入两边）。\n叠加｜微信财付通 1 倍、五渠道各 1 万及宝藏特权 2026 期已于 12/31 到期，2027 未确认续期前不要按「1 万元合计 6 万分」预算。\n核对｜2027 各月售价（近期 36.9 元）与名额以建行 App「增值礼遇 → 积分刷刷乐」当期页为准。"
        let packPersonal = ""
        return [
            goal(daily, "时光好礼 · 日日积与逢 6", cards: bank, channels: openChannels,
                 reward: "日日积 100 分／天，逢 6 或周六再加 100 分（当月满算至高 \(maxDailyPoints.formatted()) 分）",
                 rule: periodNote + "\n" + baseRules + "达标｜日日积自报名之日起（不早于当月 1 日）每天一笔满 ¥16 得 100 分，每户每日 1 次；逢 6（6、16、26 日）及周六当天额外再得 100 分（一笔满 16 当天可拿 200 分）。\n日期｜本月逢 6/周六去重后共 \(doubleDays.count) 天：\(doubleLabels)；周六恰逢 6/16/26 只加一次。\n上限｜旧「附卡加马」1 月官方未列出，无需另用附卡刷（附卡消费本已合并计入主卡四项）。日日积与逢 6 各每日限量 1,000 万龙积分，按达标时间排序送完即止。\n到账｜通常达标后 5 个自然日内（延迟可能 15 日）发至主卡人龙积分账户，五年期积分（可计入 40 万抵年费池），在「我的 → 龙积分 → 明细查询」核对。",
                 status: shiguangStatus, source: officialDetail, enroll: true,
                 meters: [count("本月记录目标", dailyCount, 16, requiredForEligibility: false),
                          count("日日积", dailyCount, month.days.count, unit: .days),
                          count("逢 6 或周六", bonusCount, doubleDays.count, unit: .days)],
                 plan: "每天单笔满 ¥16，逢 6/周六优先"),
            goal(weekly, "时光好礼 · 周周聚", cards: bank, channels: openChannels,
                 reward: "每达标周 1,000 分（本月 \(weekStarts.count) 个活动周，满算 \(weekStarts.count * 1_000) 分）",
                 rule: periodNote + "\n" + baseRules + "达标｜每个活动周消费满 3 笔且累计满 ¥200 得 1,000 分，每户每周 1 次（3 笔合计满 200 即可，单笔不要求满 16）。当周任意时间报名可追溯该整周。\n周次｜从当月首个周一开始，至该月最后一个自然周周日；本月活动周共 \(weekStarts.count) 周：\(weekLabels)。首个周一之前的日期（如 1 月 1–3 日）不计入周周聚，但计入月月享。\n上限｜每周限量 1.4 亿龙积分，送完即止；1 月官方未列旧「周聚加马」额外 1,000 分，本项只统计周周聚本身。",
                 status: shiguangStatus, source: officialDetail, enroll: true, sharedEnrollment: "ccb-daily",
                 meters: [count("已达标活动周", Int(weekly.value("weeks")), weekStarts.count, unit: .weeks)],
                 plan: "每周至少 3 笔，合计满 ¥200",
                 remaining: nextWeekDescription(weekStarts: weekStarts, weeks: weeks)),
            goal(monthly, "时光好礼 · 月月享", cards: bank, channels: openChannels,
                 reward: "满 3 笔且累计满 ¥5,000，赠 10,000 龙积分",
                 rule: periodNote + "\n" + baseRules + "达标｜报名后按整个自然月统计（如 1/10 报名可追溯 1/1 起）：当月合格消费满 3 笔且累计满 ¥5,000，赠 10,000 龙积分，每户每月限 1 次（主附合并）。笔数与金额须同时满足（如 1 笔 ¥5,000 笔数不够，5 笔 ¥4,000 金额不够）。\n变化｜2027 年 1 月起月月享不再发 20/50/100 元京东券，改为直接赠 10,000 龙积分（进主卡人龙积分账户、五年有效期，可计入 40 万抵年费池），并与日日积等共用主活动报名，无需去建行生活单独报名。2026 年 12 月期的京东券仍按旧规则于 1/20 前发放（见单独查券提醒）。\n名额｜每月限量 14 亿龙积分，按达标时间排序送完即止。积分通常达标后 5 个自然日内（延迟 15 日）发放。",
                 status: shiguangStatus, source: officialDetail, enroll: true, sharedEnrollment: "ccb-daily",
                 meters: [count("合格笔数", monthlyCount, 3), amount("合格消费", monthlySpend, 5000)],
                 plan: "满 3 笔且合计满 ¥5,000",
                 tiers: monthlyCount >= 3 && monthlySpend >= 500_000 ? ["10,000 龙积分"] : []),
            goal(pack, "积分刷刷乐 · 5 倍积分包", cards: bank, channels: SpendChannel.seven,
                 reward: "最多 50,000 龙积分（七渠道额外奖励 5 分/元）",
                 rule: packPersonal + packRuleCommon,
                 status: .check, source: "https://post.smzdm.com/p/ad7zlo2d/", enroll: true,
                 meters: [amount("七渠道合格消费", pack.value(wholeYuan: true), 10000)], plan: "约 ¥10,000"),
            goal(wx, "微信消费 · 基础龙积分（2027 待核）", cards: bank, channels: [.wechat],
                 reward: "2026 期微信 1 倍（月 1 万分）已于 12/31 到期，2027 续期待查",
                 rule: "核对｜建行官方不计积分规则仍规定网上交易和第三方快捷支付默认不累计积分（参加营销活动除外）。微信财付通 1 倍（月上限 1 万分）以及京东/美团/抖音/多多/程支付五渠道各 1 万分/月均为 2026 年活动，已于 2026-12-31 到期；截至 2027-01-01 未查到官方 2027 续期公告。\n建议｜刷微信前先在建行 App 查「财付通/微信支付积分」当期活动页确认是否已开 2027 新期，未确认前不要预加 1 倍基础分。微信收银台内选云闪付不算财付通。已购 5 倍包与时光好礼活动分按各自规则另算。",
                 status: .check, source: jfHelp,
                 meters: [amount("微信消费（核对计分）", wx.value(wholeYuan: true), 10000)], plan: "先查活动页是否续期"),
            goal(treasure, "支付宝宝藏特权（2027 待核）", cards: bank, channels: [.alipay],
                 reward: "2026 期（月 1 万分 + 满 2 万领 2 万）已于 12/31 到期，2027 续期待查",
                 rule: "核对｜2026 年支付宝宝藏特权活动期至 2026-12-31，截至 2027-01-01 未查到官方 2027 续期公告。宝藏特权为邀请制、同一时间只能选一家银行，若 2027 重开需重新确认报名建行及当期规则。\n建议｜在支付宝搜「宝藏特权」查看当期是否可报名建行及奖励上限；未确认前，支付宝普通快捷消费默认无基础 1 倍分（但已购 5 倍包额外 5 分/元与时光好礼活动奖励仍按各自规则可拿）。",
                 status: .check, source: jfHelp, enroll: true,
                 meters: [amount("已开通合格消费", treasure.value(), 20000)], plan: "先查支付宝当期活动页")
        ]
    }

    private func nextWeekDescription(weekStarts: [Date], weeks: [[SpendEntry]]) -> String? {
        let calendar = SpendMonth.calendar
        let today = calendar.startOfDay(for: .now)
        if let index = weekStarts.firstIndex(where: { $0 <= today && today < calendar.date(byAdding: .day, value: 7, to: $0)! }) {
            let entries = weeks[index]
            return "本周流水 \(entries.count) / 3 笔 · \(funds(entries.total)) / ¥200"
        }
        return nil
    }

    private func abcGoals() -> [SpendGoal] {
        let bank = cards("农业银行")
        let entries = transactions(bank, Self.all, issuerWide: true)
        let fast = transactions(bank, SpendChannel.seven, issuerWide: true)
        let draw = progress("abc-draw", .amount("合格净消费", entries))
        let online = progress("abc-online", .amount("合格快捷消费", fast))
        let spend = draw.value()
        let abcTiers: [(Int64, String)] = [(5000,"双倍积分券"), (10000,"1 万抽奖档"), (30000,"3 万抽奖档")]
        let abcUnlocked = spend >= 3_000_000 ? [abcTiers[0].1, abcTiers[2].1] : abcTiers.filter { spend >= $0.0 * 100 }.map(\.1)
        var goals = [
            goal(draw, "月月返现 · 积分加速", cards: bank, reward: "双倍积分券 + 最高抽奖档",
                 rule: month.year >= 2027 ? "核对｜截至 2027-01-01 官网静态库未挂出 2027 新期正式细则页；第三方 1 月汇总另载「满 5,000/1万/3万报名抽 10–300 元刷卡金或快捷 3 倍」口径。档位以掌银搜「月月返现」当期页为准。\n档位参考｜下方进度按 2026/12 口径估算（满 ¥5,000 领单笔满 ¥2,000 双倍券、满 ¥10,000／¥30,000 抽奖），未在掌银确认开启并报名前勿按此刷。" : "报名｜在消费当月报名。\n档位｜合格净入账满 ¥5,000 可领双倍券，使用时另须一笔合格快捷支付满 ¥2,000。满 ¥10,000 或 ¥30,000 可抽对应一档。\n叠加｜最高档抽奖资格可与领券叠加，奖品以抽取结果为准。",
                 source: month.year >= 2027 ? "https://www.abchina.com/cn/PersonalServices/ABCPromotion/National/" : Self.abcDecember, enroll: true, meters: [amount("合格净消费", spend, 30000)],
                 plan: "¥30,000 达最高抽奖档", tiers: abcUnlocked),
            goal(online, "快捷支付 · 基础积分", cards: bank, channels: SpendChannel.seven, reward: "每合格 ¥1 计 1 分",
                 rule: month.year >= 2027 ? "报名｜2027 全年活动（2027/1/1–12/31）官方已公布：掌银报名后自报名当日起算（部分卡免报名，以「我的-礼券/优惠券」核对）。\n口径｜微信、支付宝、抖音、京东、美团、多多、程支付七渠道「网上消费/网上支付」每 ¥1 积 1 分，活动积分有效至 2031-12-31；排除收银台选云闪付、缴税与分期，单标外币卡不参加。可与五倍包叠加，与其他多倍券择优。" : "报名｜在掌银报名当年快捷支付积分累计。\n口径｜指定快捷渠道按农行实际发分统计。\n核对｜邀约和多倍券的生效日、加赠上限与叠加方式看各活动页。",
                 source: month.year >= 2027 ? "https://www.abchina.com/cn/CreditCard/Special0ffers/All/xsxfjflj20261224.htm" : "https://www.abchina.com/cn/CreditCard/Special0ffers/All/kjzf20251230.htm", enroll: true,
                 enrollmentMonths: (1...12).map { SpendMonth(year: month.year, month: $0) },
                 estimate: "合格消费 \(funds(online.value())) · 基础积分约 \((online.value(wholeYuan: true) / 100).formatted()) 分")
        ]
        // A qualifying UnionPay product is identifiable from card metadata. Keep
        // excluded co-brands and unidentified currencies out of the automatic tally.
        let excluded = ["航空", "国航", "东航", "南航", "海航", "厦航", "百联", "华润通", "单位", "准贷记"]
        let eligible = bank.filter { card in
            CardNetwork.match(card.network) == .unionpay && !excluded.contains(where: card.name.contains)
        }
        let january = SpendMonth(year: 2027, month: 1)
        let hasWeChatInvite = !ledger.isHidden("abc-invite-wechat") && ledger.enrolled.contains(ledger.enrollmentKey("abc-invite-wechat", .first)) && month <= january
        let alipayStart = SpendMonth(year: 2026, month: 11)
        let hasAlipayInvite = !ledger.isHidden("abc-invite-alipay") && ledger.enrolled.contains(ledger.enrollmentKey("abc-invite-alipay", alipayStart)) && month == .first
        let packEntries = transactions(eligible, SpendChannel.seven).filter {
            !($0.channel == .wechat && hasWeChatInvite) && !($0.channel == .alipay && hasAlipayInvite)
        }
        let pack = progress("abc-pack", .amount("本月计入积分包的交易额", packEntries))
        goals.append(goal(pack, "多渠道五倍积分月包", cards: eligible, channels: SpendChannel.seven,
                          reward: "每元额外 5 分，每月最多 100,000 分",
                          rule: month.year >= 2027 ? "核对｜先在掌银「我的优惠券-代金券」确认本月有生效中的积分包；无本月生效包则忽略本目标、不要刷。\n规则｜2027Q1 官方购买窗口 1/1–3/31，¥48.60/月（原价 58 限时优惠），次月 1 日生效、服务期一个自然月、不可退订（1 月买管 2 月、2 月买管 3 月）。七渠道每元额外 5 分、月上限 10 万额外分（¥20,000 拿满额外分）；与快捷基础 1 倍可叠、与其他多倍活动择优；一笔只触发一个包。主附合并，排除跳云闪付、分期、单标外币与航空等指定卡。" : "每期 ¥48.60，上月购买、本月生效。七渠道共用 ¥20,000 目标，主附卡合并。快捷基础分另计；其他赠分择优。已登记邀约的重叠渠道请按积分明细手填实际分配给本包的消费。跳云闪付、分期及特殊税费排除。四季度订单最晚覆盖 2027 年 1 月。",
                          status: month <= january ? .limited : .provisional,
                          source: month.year >= 2027 ? "https://www.abchina.com/cn/CreditCard/Special0ffers/All/dqdwbjfyb20261228.htm" : "https://www.abchina.com/cn/CreditCard/Special0ffers/All/dqdwbjfyb20260917.htm", enroll: true,
                          meters: [amount("本月合格消费", pack.value(wholeYuan: true), 20000)], plan: "七渠道合计 ¥20,000"))
        if month <= january {
            let interval = DateInterval(start: SpendMonth.first.interval.start, end: firstDayOfMonth(2027, 2))
            let field = SpendProgressField.entered("报名后实际计入邀约的微信消费", id: "amount", unit: .money(.cny))
            let invite = progress("abc-invite-wechat", field, interval: interval)
            goals.append(goal(invite, "邀约专享 · 微信 5 倍积分", cards: eligible, channels: [.wechat],
                              reward: "活动期合计额外最多 50,000 分",
                              rule: "核对｜2027 新期「邀约客户微信支付享多倍积分」（2027/1/1–3/31）须收到邀约短信或掌银推送并报名成功才享，倍数（2/3/4/5 倍）与月上限（2 万或 5 万）以短信/券面为准。与快捷基础 1 倍可叠、与五倍包择优不叠加；未受邀未领券不计收益，按掌银明细填写实际计入金额。",
                              status: .limited, source: "https://www.abchina.com/cn/PersonalServices/ABCPromotion/National/yykhwxzfxdb20261231.htm",
                              enroll: true, enrollmentMonths: [.first], carryover: true,
                              meters: [amount("活动期合格微信", invite.value(), 10000)], plan: "活动期合计 ¥10,000"))
        }
        if month == .first {
            let interval = DateInterval(start: firstDayOfMonth(2026, 11, day: 23), end: firstDayOfMonth(2027, 1))
            let field = SpendProgressField.entered("银行认定的邀约支付宝消费", id: "amount", unit: .money(.cny))
            let invite = progress("abc-invite-alipay", field, interval: interval)
            goals.append(goal(invite, "邀约专享 · 支付宝 3 倍积分", cards: eligible, channels: [.alipay],
                              reward: "活动期合计额外最多 50,000 分",
                              rule: "受邀主卡以短信和报名页为准。11/23–12/31 期间自报名成功起的本期消费合并，按银行明细填写实际计入本活动的金额，其他多倍包与本活动择优。",
                              status: .limited, source: "https://www.abchina.com.cn/cn/PersonalServices/ABCPromotion/National/yykhzfbxdb20261210.htm",
                              enroll: true, enrollmentMonths: [alipayStart], carryover: true,
                              meters: [amount("活动期合格支付宝", invite.value(wholeYuan: true), 16667)], plan: "约 ¥16,667"))
        }
        return goals
    }

    private func citicGoals() -> [SpendGoal] {
        let bank = cards("中信银行")
        let joy = cards("中信银行", containing: "悦卡")
        let safari = cards("中信银行", containing: "Safari").filter { !$0.name.contains("附") }
        let safariEntries = transactions(safari, Self.all)
        let allEntries = transactions(bank, Self.all, issuerWide: true)
        // The cashier payment rail and the qualifying merchant are independent.
        let shopping = safariEntries.filter { SpendScene.safariShopping.contains($0.scene) }
        let nine = progress("citic-nine", .amount("名下中信卡合格消费", allEntries))
        let safariPoint = progress("citic-safari-point", .amount("本卡合格消费", safariEntries))
        var results: [SpendGoal] = [
            goal(nine, "9 分享兑", cards: bank, reward: "最高解锁三档 9 积分兑换资格",
                 rule: "口径｜名下合格中信卡交易按客户合并（进度仅供参考）。\n档位｜历史期次为 ¥1,999／¥3,999／¥9,999 解锁三档权益；奖励形式与门槛以当期页为准。\n资格｜近期期次限持卡满 12 个月客户；截至 2027-01-01 官方公开页未挂可核验的 2027 新期完整细则（第三方「月月享兑」日期说法不一）。首卡未满 12 个月大概率无资格，先在动卡空间确认有权益再刷。",
                 source: "https://creditcard.ecitic.com/jieshao/jieshao06.html",
                 meters: [amount("名下中信卡合格消费", nine.value(), 9999)], plan: "¥9,999",
                 tiers: [1999, 3999, 9999].filter { nine.value() >= $0 * 100 }.map { funds($0 * 100) }),
            goal(safariPoint, "Safari · 36+1 权益点", cards: safari, reward: "月达标 1 点，全年最多 9 点（含赠点）",
                 rule: "达标｜每自然月合格消费满 ¥2,000。\n核对｜年度已领权益点和开卡赠点见动卡空间。2027 年起酒店按权益点兑换优惠券。",
                 status: .confirmed, source: "https://creditcard.ecitic.com/h5/shenqing/220613/xize.html",
                 meters: [amount("本卡合格消费", safariPoint.value(), 2000)], plan: "¥2,000")
        ]
        do {
            let safariShop = progress("citic-safari-shop", .amount("本卡合格消费", safariEntries),
                                      .amount("其中指定购物消费", shopping, id: "shopping"))
            results.append(goal(safariShop, "Safari · 首年购物场景返利", cards: safari, reward: "指定购物 15%，最高 ¥100／月",
                                rule: "达标｜Safari 主卡自然月合格交易满 ¥3,000，指定购物消费包含在月总额内。\n口径｜在京东 App、天猫 App、抖音 App 和盒马付款后按场景录入，合格金额以银行识别结果为准。\n期限｜按领取状态核对实际可参与的月份。",
                                status: .check, source: Self.safariShopping,
                                meters: [amount("本卡合格消费", safariShop.value(), 3000),
                                         SpendMeter(label: "指定购物消费", value: safariShop.value("shopping"), target: 66_667, unit: .currency(.cny))],
                                plan: "总额 ¥3,000，其中指定购物约 ¥666.67"))
        }
        if let card = joy.first { results.append(joyGoal(card)) }
        return results
    }

    private func joyGoal(_ card: Card) -> SpendGoal {
        let channels = SpendChannel.seven.union([.cardPresent, .unionPay, .applePay])
        let eligible = transactions([card], channels)
        let progress = progress("citic-joy", .amount("本卡合格计分消费", eligible))
        guard let limit = SpendMoney.creditLimit(card.creditLimit), limit > 0 else {
            return goal(progress, "悦卡金 · 奖励积分上限", cards: [card], channels: channels,
                        reward: "固定额度 × 8，最多 20 万额外分",
                        rule: "资格｜按月日均资产超过 ¥200,000 的档位。\n口径｜在我的卡片填入固定信用额度，即可计算个人积分上限。",
                        status: .check, source: Self.citicJoy)
        }
        let cap = min(200_000, limit * 8)
        let birthday = month.month == (ledger.birthdayMonth ?? inferredBirthdayMonth())
        let spend = progress.value(wholeYuan: true) / 100
        let bonus = min(cap, joyBonus(spend, birthday: birthday))
        let target = joyRequired(cap, birthday: birthday)
        return goal(progress, "悦卡金 · 奖励积分上限", cards: [card], channels: channels,
                    reward: "额外奖励上限 \(cap.formatted()) 分",
                    rule: "资格｜按月日均资产超过 ¥200,000、固定额度 \(funds(limit * 100)) 估算。\n档位｜非生日月按 ¥5,000 和 ¥10,000 将消费分段，分别按 4、6、8 倍计总积分。生日月按 8 倍。\n口径｜已刷流水逐笔取整，手填累计按整元估算，实际发分看账单。",
                    status: .confirmed, source: Self.citicJoy,
                    meters: [SpendMeter(label: "额外奖励积分", value: bonus, target: cap, unit: .points)],
                    plan: "\(birthday ? "生日月" : "非生日月")约 \(funds(target * 100)) 触顶",
                    remaining: spend < target ? "合格消费还差约 \(funds((target - spend) * 100))" : "已达额外奖励上限",
                    estimate: "预计共 \((spend + bonus).formatted()) 分 · 基础 \(spend.formatted()) 分")
    }

    private func inferredBirthdayMonth() -> Int? {
        let months = Set(library.benefits.filter { $0.title.contains("生日当天双倍积分") }.compactMap { $0.schedule.components?.month })
        return months.count == 1 ? months.first : nil
    }

    private func joyBonus(_ spend: Int64, birthday: Bool) -> Int64 {
        if birthday { return spend * 7 }
        return min(spend, 5000) * 3 + min(max(0, spend - 5000), 5000) * 5 + max(0, spend - 10000) * 7
    }

    private func joyRequired(_ cap: Int64, birthday: Bool) -> Int64 {
        if birthday { return (cap + 6) / 7 }
        if cap <= 15_000 { return (cap + 2) / 3 }
        if cap <= 40_000 { return 5000 + (cap - 15_000 + 4) / 5 }
        return 10000 + (cap - 40_000 + 6) / 7
    }

    private func pingAnGoals() -> [SpendGoal] {
        let bank = cards("平安银行")
        let elite = cards("平安银行", containing: "精英白金")
        let easy = cards("平安银行", containing: "悦享白金")
        let eliteEntries = transactions(elite, Self.all)
        let easyEntries = transactions(easy, Self.all)
        let packEntries = transactions(bank, SpendChannel.wallets, issuerWide: true)
        let eliteProgress = progress("pa-elite", .amount("累计消费", eliteEntries),
                                     .purchases("已核对单笔满 ¥388 的笔数", eliteEntries.filter { $0.amount >= 38_800 }))
        let pack = progress("pa-pack", .amount("合格网购", packEntries))
        let packSpend = pack.value()
        let countedYuan = pack.value(wholeYuan: true) / 100
        var results: [SpendGoal] = [
            goal(eliteProgress, "精英白 · 旅行包消费", cards: elite, reward: "取得当月旅行包兑换资格",
                 rule: "达标｜当月 5 笔各满 ¥388，或累计消费满 ¥3,000，满足一项即可。\n口径｜通过笔数达标时，5 笔至少合计 ¥1,940。",
                 alternative: true, meters: [count("单笔满 ¥388", Int(eliteProgress.value("purchases")), 5, purchaseMinimum: 38_800),
                                            amount("累计消费", eliteProgress.value(), 3000)], plan: "5 笔 ¥388，或累计 ¥3,000"),
            goal(pack, "至高 5 倍积分包", cards: bank, channels: SpendChannel.wallets, reward: "封顶 50,000 额外积分",
                 rule: "档位｜合格网络消费（微信/支付宝）不足 ¥10,000 额外加赠 2 倍基础积分，满 ¥10,000 额外加赠 5 倍，加赠上限 50,000 分。\n口径｜包内有效期内自动报名微信/支付宝积分奖励；拿满加赠还需约 10,000 基础积分。逐笔取整、券后实付与卡种计分影响结果。\n期限｜个人订单自开通起 30 天有效、跨月时以订单起止日为准（按订单到期日与明细核对跨月部分；月度模板按所选月份流水估算）。",
                 status: .check, source: "https://b.pingan.com.cn/kuaizhan/v2/5K1459/20231208/k86771/index.html",
                 enroll: true,
                 meters: [amount("合格网购", packSpend, 10000),
                          SpendMeter(label: "预计加赠积分", value: min(50_000, countedYuan * (packSpend >= 1_000_000 ? 5 : 2)), target: 50_000, unit: .points)],
                 plan: "至少 ¥10,000，基础积分足 10,000")
        ]
        do {
            let easyProgress = progress("pa-easy", .amount("月累计", easyEntries),
                                        .purchases("已核对单笔满 ¥18 的笔数", easyEntries.filter { $0.amount >= 1800 }))
            let recorded = Int(easyProgress.value("purchases"))
            results.append(goal(easyProgress, "悦享白 · 百变好礼", cards: easy, reward: "最多 3 张兑换券",
                                rule: "达标｜5 笔各满 ¥18 得前两张，月累计满 ¥3,888 得第三张。同一笔可同时满足两项条件。\n期限｜请按活动页核对可参与的月份与资格。",
                                status: .check, source: "https://www.flyert.com.cn/t-4828034-1-1.html?mobile=2",
                                meters: [amount("月累计", easyProgress.value(), 3888), count("单笔满 ¥18", recorded, 5)],
                                plan: "¥3,888，包含 5 笔 ≥¥18"))
        }
        return results
    }

    private func otherGoals() -> [SpendGoal] {
        let cgb = cards("广发银行", containing: "臻萃")
        let cgbEntries = transactions(cgb, Self.all)
        let tea = cgbEntries.filter { $0.scene == .gfCafe }
        let other = cgbEntries.filter { $0.scene != .gfCafe && SpendChannel.wallets.contains($0.channel) && $0.amount >= 2800 }
        let cmb = cards("招商银行", containing: "全币种国际白金").filter { CardNetwork.match($0.network) == .visa }
        let overseas = transactions(cmb, [.cardPresent, .applePay]).filter { $0.scene == .overseas }
        let huazhu = cards("招商银行", containing: "华住会")
        let huazhuEntries = transactions(huazhu, Self.all)
        let hotel = huazhuEntries.filter { $0.scene == .huazhu || $0.scene == .huazhuOverseas }
        let huazhuOverseas = huazhuEntries.filter { $0.scene == .overseas || $0.scene == .overseasOnline || $0.scene == .huazhuOverseas }
        let liberty = cards("招商银行", containing: "自由人生")
        let abcJD = cards("农业银行", containing: "京东 PLUS")
        let pulse = cards("滙豐銀行", containing: "Pulse")
        let pulseChannels: Set<SpendChannel> = [.applePay, .unionPay]
        let halfStart = firstDayOfMonth(month.year, month.month <= 6 ? 1 : 7)
        let halfEnd = firstDayOfMonth(month.month <= 6 ? month.year : month.year + 1, month.month <= 6 ? 7 : 1)
        let half = DateInterval(start: halfStart, end: halfEnd)
        let pulseSpend = transactions(pulse, pulseChannels, currency: .hkd, interval: half)
            .filter { $0.scene == .pulseChinaMacau }
        let teaProgress = progress("cgb-tea", .amount("指定茶咖消费", tea), .purchases("已核对非返利商户满 ¥28 的笔数", other))
        let overseasProgress = progress("cmb-overseas", .amount("境外线下入账等值", overseas))
        let huazhuProgress = progress("cmb-huazhu", .amount("全场景合计", huazhuEntries),
                                      .amount("其中华住官方渠道", hotel, id: "hotel"),
                                      .amount("其中境外消费", huazhuOverseas, id: "overseas"))
        let hasTotal = huazhuProgress.value() >= 1_000_000
        var hotelTiers: [String] = []
        if hasTotal { hotelTiers.append("全场景 ¥10,000") }
        if huazhuProgress.value("hotel") >= 50_000 { hotelTiers.append("华住 ¥500") }
        if huazhuProgress.value("hotel") >= 100_000 { hotelTiers.append("华住 ¥1,000") }
        if hasTotal && huazhuProgress.value("overseas") >= 500_000 { hotelTiers.append("境外 ¥5,000") }
        let hotelEnrolled = ledger.enrolled.contains(ledger.enrollmentKey("cmb-huazhu", month))
        let libertyProgress = progress("cmb-liberty", .amount("合格支付宝 / 微信消费", transactions(liberty, SpendChannel.wallets)))
        let jdProgress = progress("abc-jd", .amount("合格 Apple Pay / 京东消费", transactions(abcJD, [.applePay, .jd])))
        let pulseProgress = progress("hsbc-pulse", .amount("半年合资格签账", pulseSpend, currency: .hkd), interval: half)
        var results = [
            goal(teaProgress, "臻萃白 · 茶咖返利", cards: cgb,
                 reward: "指定茶咖 10%，最高 ¥100／月",
                 rule: "比例｜官方产品页载 10 大茶咖品牌指定交易 10% 返现、携程 2%，返利金一年高至 ¥1,200（月约 ¥100，指定茶咖约 ¥1,000 触顶）。\n核对｜「10 笔各满 ¥28」属臻萃专区个人兑换门槛（不在通用返利金细则内），2027 以发现精彩臻萃专区当期页为准；水电缴费是否计入看银行后台，本页仅按非茶咖微信/支付宝 ≥¥28 流水估算笔数。",
                 status: .check, source: "https://card.cgbchina.com.cn/Info/27235518",
                 meters: [amount("指定茶咖", teaProgress.value(), 1000), count("非返利商户满 ¥28", Int(teaProgress.value("purchases")), 10)],
                 plan: "指定茶咖 ¥1,000 ＋ 10 笔各 ¥28（理论共 ¥1,280）"),
            goal(overseasProgress, "全币种 Visa 白金 · 境外线下返现", cards: cmb, channels: [.cardPresent, .applePay],
                 reward: "1% 返现，月上限等值 ¥1,000",
                 rule: month.year >= 2027 ? "核对｜官方条款页当前仍写明活动期为 2026/7/1–12/31（1/4 提醒已勾完成但新期未确认挂网）。未在掌上生活搜「全币种国际白金卡」确认 2027 新期报名券前，不要按 1% 预期刷。\n旧档参考｜2026 期为境外线下刷/插/拍（含线下 Apple Pay）1%，月上限等值 ¥1,000（147 美元），需先报名，线上/二维码不计。" : "报名｜先在活动页报名。\n口径｜按合格境外线下交易的人民币等值入账金额填写。Apple Pay 的交易分类以账单为准。",
                 source: "https://market.cmbchina.com/MPage/online/260630150808970/ctfo.html", enroll: true,
                 meters: [amount("境外线下入账等值", overseasProgress.value(), 100000)], plan: "等值 ¥100,000"),
            goal(huazhuProgress, "华住会联名 · 月消费礼", cards: huazhu,
                 reward: "近一期最高 20,000 华住会积分 + 金会员月卡",
                 rule: "报名｜每月在掌上生活报名。\n档位｜近一期全场景满 ¥10,000 得 5,000 分和金会员月卡。华住官方满 ¥500 和 ¥1,000 各得 5,000 分。\n叠加｜总额达 ¥10,000 且其中的合格境外消费满 ¥5,000，再得 5,000 分。\n核对｜名额和分档见当期活动页。",
                 status: .provisional, source: "https://post.smzdm.com/p/a3m47r8n/", enroll: true,
                 meters: [amount("全场景合计", huazhuProgress.value(), 10000), amount("华住官方渠道", huazhuProgress.value("hotel"), 1000),
                          amount("境外消费", huazhuProgress.value("overseas"), 5000)],
                 plan: "总额 ¥10,000，含华住 ¥1,000 和境外 ¥5,000", tiers: hotelEnrolled ? hotelTiers : [],
                 estimate: hotelEnrolled ? "依已录金额预计 \((hotelTiers.count * 5000).formatted()) 华住会积分，以当月奖池为准" : "请先核对掌上生活当月报名记录"),
            goal(libertyProgress, "鸟白 · 常规积分 / 当期加赠", cards: liberty, channels: SpendChannel.wallets,
                 reward: "常规合格消费累计积分",
                 rule: "口径｜支付宝普通积分按银行规则逐笔取整。\n核对｜受邀多倍、微信活动及积分上限查掌上生活。",
                 status: .check, source: "https://market.cmbchina.com/MPage/online/231127164821961/zyf02/index.html"),
            goal(jdProgress, "京东 PLUS · 查新一期消费优惠", cards: abcJD, channels: [.applePay, .jd],
                 reward: "指定路径的京东优惠",
                 rule: "使用｜从掌银或京东当期活动入口核对可用支付方式。\n核对｜Apple Pay、京东支付的适用条件、名额和优惠以结账页为准。",
                 status: .check, source: "https://www.abchina.com/cn/CreditCard/ApplyCard/cardinfo/202201/t20220126_2106136.htm?cardId=2022012609291372025"),
            goal(pulseProgress, "Pulse · 内地澳门额外奖赏", cards: pulse, channels: pulseChannels,
                 reward: month.year >= 2027 ? "2027 新期待核（2026 下半年曾为额外 2%、半年上限 HK$80,000）" : "2026 下半年额外 2% 奖赏钱，半年合资格上限 HK$80,000",
                 rule: month.year >= 2027 ? "核对｜2026/7/1–12/31 期已结束；截至 2027-01-01 官方页仍挂 2026 期条款（参考号 Y26-U8-CAMH0307），未挂 2027 新条款。未在 Reward+ 确认新一期已开启并完成登记前，不要按 2% 预期刷。\n旧档参考｜2026 期为内地人民币/澳门元合资格移动支付或二维码额外 2%、半年首 HK$80,000，一般微信/支付宝绑卡不适用。" : "渠道｜2026/7/1–12/31 内地人民币、澳门元合资格移动支付或银联二维码。同一持卡人主附卡共用额度。\n口径｜将银行折算后的港元金额填入，按半年度活动窗口累计。",
                 source: month.year >= 2027 ? "https://www.redhotoffers.hsbc.com.hk/sc/latest-offers/red-hot-overseas-spending-rewards/" : "https://www.hsbc.com.hk/content/dam/hsbc/hk/docs/credit-cards/unionpay-dual-currency/diamond-card-terms-and-conditions.pdf", enroll: month.year >= 2027,
                 enrollmentMonths: (0..<6).map { SpendMonth(year: month.year, month: SpendMonth(halfStart).month + $0) }, carryover: true,
                 meters: [amount("半年合资格签账", pulseProgress.value(), 80000, currency: .hkd)], plan: "半年共 HK$80,000")
        ]
        let dining = progress("hsbc-dining",
                              .entered("登记后本月合资格内地签账", id: "amount", unit: .money(.hkd)),
                              .entered("其中合资格餐饮", id: "dining", unit: .money(.hkd)))
        let enrollmentMonths = (0..<6).map { SpendMonth(year: month.year, month: SpendMonth(halfStart).month + $0) }
        let diningAmount = min(dining.value(), dining.value("dining"))
        results.append(goal(dining, "Pulse · 内地餐饮额外奖赏", cards: pulse, reward: "餐饮额外 3%，每月最多 HK$80 奖赏钱",
                            rule: month.year >= 2027 ? "核对｜2026 期（7/1–12/31）已结束，2027-01-01 复查官方页仍挂 2026 期未出新条款；须先在 Reward+ 确认新一期开启并完成登记，未登记前之消费不计。\n旧档参考｜2026 规则为月内地合格签账满 HK$1,200 后，其中合资格餐饮额外 3%、月上限 HK$80；当前仅作参考估算。" : "先在 Reward+ 登记，填写登记后银行认可的港元等值金额。本月内地合资格签账满 HK$1,200 后，按其中合资格餐饮计算。内地澳门额外 2% 另计。本期截至 2026/12/31。",
                            source: "https://www.redhotoffers.hsbc.com.hk/sc/latest-offers/red-hot-overseas-spending-rewards/",
                            enroll: true, enrollmentMonths: enrollmentMonths,
                            meters: [amount("本月内地签账", dining.value(), 1200, currency: .hkd),
                                     SpendMeter(label: "其中餐饮", value: diningAmount, target: 266_667, unit: .currency(.hkd))],
                            plan: "触发 HK$1,200，合格餐饮约 HK$2,666.67 封顶"))
        if month.year == 2027 {
            let year = DateInterval(start: firstDayOfMonth(2027, 1), end: firstDayOfMonth(2028, 1))
            let choice = progress("hsbc-choice", .entered("已选类别合资格签账", id: "amount", unit: .money(.hkd)), interval: year)
            results.append(goal(choice, "最红自主奖赏 · 年度类别额度", cards: pulse,
                                reward: "五类可分配额外 5X，首 HK$100,000 合资格签账",
                                rule: "2027/1/1–12/31 合资格卡共用年度额度。一般登记于 10/31 截止，成功后三个工作天内生效。按 Reward+ 已选类别、分配倍数及合资格签账更新；填入年度已用额度。",
                                status: .confirmed, source: "https://www.hsbc.com.hk/zh-cn/help/faq/credit-cards/rewards/", enroll: true,
                                enrollmentMonths: [SpendMonth(year: 2027, month: 1)], carryover: true,
                                meters: [amount("本年已用额度", choice.value(), 100000, currency: .hkd)], plan: "本年共 HK$100,000"))
        }
        return results
    }
}
