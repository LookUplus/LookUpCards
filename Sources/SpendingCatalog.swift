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

    var goals: [SpendGoal] {
        let saved = savedBenefitGoals()
        let replaced = Set(saved.compactMap(\.replacesTemplate))
        let templates = cibMileageGoals() + ccbGoals() + abcGoals() + citicGoals() + pingAnGoals() + otherGoals()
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
                       requiredForEligibility: Bool = true) -> SpendMeter {
        SpendMeter(label: label, value: Int64(value), target: Int64(target), unit: unit,
                   requiredForEligibility: requiredForEligibility)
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
                .filter { $0.amount >= (rule.minimumPurchase ?? 0) }
            let id = rule.progressKey ?? "benefit-spending-\(benefit.id.uuidString.lowercased())"
            var fields: [SpendProgressField] = []
            if rule.amount != nil { fields.append(.amount("合格消费", entries, currency: rule.currency)) }
            if rule.purchases != nil { fields.append(.purchases("合格笔数", entries)) }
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
                              carryover: rule.period != .monthly, meters: meters)
            result.benefitID = benefit.id
            result.replacesTemplate = rule.replacesTemplate
            return result
        }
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
                                    interval: interval)
            let balance = progress.value("balance")
            let redeemed = progress.value("redeemed")
            let milesLeft = mileLimit - redeemed
            let missingPoints = max(0, milesLeft * ratio - balance)
            let redeemable = min(milesLeft, balance / ratio) / 500 * 500
            let hasBalance = progress.checkpoint?.values["balance"] != nil
            let detail: String?
            if milesLeft == 0 {
                detail = "本年已用 \(pointLimit.formatted()) 分"
            } else if hasBalance {
                detail = "当前余额可兑 \(redeemable.formatted()) 里程 · 年度额度剩 \(milesLeft.formatted())"
            } else {
                detail = "填写本卡可用积分后查看差额"
            }
            let network = CardNetwork.match(card.network)?.name ?? card.network
            let title = "\(year) 里程 · " + [card.name, network].filter { !$0.isEmpty }.joined(separator: " · ")
            let source = card.name.contains("悠逸商旅")
                ? "https://creditcard.cib.com.cn/apply/products/BJseries/yysl.html"
                : "https://creditcard.cib.com.cn/apply/products/BJseries/XKseries/xing1.html"
            return goal(progress, title, cards: [card], reward: "10:1 兑换 · 每年优惠 10,000 里程", rule: """
                口径｜逐卡、按自然年记录。积分进度由本卡可用余额和本年已按 10:1 兑换所用积分构成。仍有效的上年余额可以填入本年。
                达标｜每卡年度优惠积分上限为 100,000 分。估算可兑里程按 500 里程的整数倍显示。
                核对｜填入兴业生活 App 的本卡可用积分余额与本年兑换记录。兑前核对航司、余额及剩余额度。
                """, status: .confirmed, source: source, carryover: true,
                meters: [SpendMeter(label: "积分达标", value: pointLimit - missingPoints, target: pointLimit, unit: .points),
                         SpendMeter(label: "本年已兑", value: redeemed, target: mileLimit, unit: .miles, requiredForEligibility: false)],
                remaining: hasBalance && missingPoints > 0 ? "距用满优惠额度还差 \(missingPoints.formatted()) 分" : nil,
                estimate: detail, achievedLabel: milesLeft == 0 ? "本年已兑完" : "积分已足 · 待兑换")
        }
    }

    private func ccbGoals() -> [SpendGoal] {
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
        let qualifiedWeekStarts = zip(weekStarts, weeks).compactMap { start, entries in
            entries.count >= 3 && entries.total >= 20_000 ? start : nil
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
                              .occurrences("已达标周数", qualifiedWeekStarts, id: "weeks", unit: .weeks,
                                           maximum: weekStarts.count), interval: weeklyRange)
        let coupon = progress("ccb-coupon", .purchases("合格笔数", fast), .amount("合格消费", fast))
        let couponSpend = coupon.value()
        let couponCount = coupon.value("purchases")
        let pack = progress("ccb-pack", .amount("合格网购", fast))
        let wx = progress("ccb-wechat-base", .amount("合格微信消费", fast.filter { $0.channel == .wechat }))
        return [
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
                 rule: "有效期｜订购成功的次月生效。逐月核对实际订购记录。\n达标｜按近期规则，每合格 ¥1 额外 5 分，约 ¥10,000 触顶。\n口径｜按当期指定支付路径和入账积分统计。",
                 status: .check, source: "https://post.smzdm.com/p/awwd53gk/",
                 enroll: true, meters: [amount("合格网购", pack.value(wholeYuan: true), 10000)], plan: "约 ¥10,000"),
            goal(wx, "微信消费 · 基础龙积分", cards: bank, channels: [.wechat],
                 reward: "近一期微信 1 倍基础龙积分，月封顶约 10,000 分",
                 rule: "口径｜合并估算每月合格微信计分交易。\n叠加｜可与符合条件的活动奖励同时累计。\n核对｜支付宝宝藏特权的开通资格和上限以个人活动页为准。",
                 status: .provisional, source: "https://post.smzdm.com/p/az872r85/",
                 meters: [amount("合格微信消费", wx.value(wholeYuan: true), 10000)], plan: "约 ¥10,000 微信")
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
                 rule: "报名｜在消费当月报名。\n档位｜合格净入账满 ¥5,000 领券。满 ¥10,000 或 ¥30,000 可抽对应一档。\n叠加｜最高档抽奖资格可与领券叠加，奖品以抽取结果为准。",
                 source: Self.abcDecember, enroll: true, meters: [amount("合格净消费", spend, 30000)],
                 plan: "¥30,000 达最高抽奖档", tiers: abcUnlocked),
            goal(online, "快捷支付 · 基础积分", cards: bank, channels: SpendChannel.seven, reward: "每合格 ¥1 计 1 分",
                 rule: "报名｜在掌银报名当年快捷支付积分累计。\n口径｜指定快捷渠道按农行实际发分统计。\n核对｜邀约和多倍券的生效日、加赠上限与叠加方式看各活动页。",
                 source: "https://www.abchina.com/cn/CreditCard/Special0ffers/All/kjzf20251230.htm", enroll: true,
                 enrollmentMonths: (1...12).map { SpendMonth(year: month.year, month: $0) },
                 estimate: "合格消费 \(funds(online.value())) · 基础积分约 \((online.value(wholeYuan: true) / 100).formatted()) 分")
        ]
        if month <= SpendMonth(year: 2027, month: 1) {
            let interval = DateInterval(start: SpendMonth.first.interval.start, end: firstDayOfMonth(2027, 2))
            let eligible = bank.filter { $0.network != "visa" || !$0.name.contains("全球支付") }
            let wx = transactions(eligible, [.wechat], interval: interval)
            let invite = progress("abc-invite-wechat", .amount("活动期合格微信", wx), interval: interval)
            goals.append(goal(invite, "邀约专享 · 微信 5 倍积分", cards: eligible, channels: [.wechat],
                              reward: "活动期最高 50,000 加赠分",
                              rule: "报名｜12 月受邀主卡须于月底前报名。\n期限｜从报名生效起至 2027/1/31，累计合格微信消费。\n口径｜同一活动窗口合计封顶，生效日及达标金额以银行统计为准。",
                              status: .limited, source: "https://www.abchina.com/cn/PersonalServices/ABCPromotion/National/jfwb20261130.htm",
                              enroll: true, enrollmentMonths: [.first], carryover: true,
                              meters: [amount("活动期合格微信", invite.value(wholeYuan: true), 10000)], plan: "约 ¥10,000 微信"))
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
                 rule: "口径｜名下合格中信卡交易按客户合并。\n档位｜¥1,999、¥3,999、¥9,999 各解锁一档。\n核对｜持卡年限、兑换资格与库存看动卡空间。",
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
        let channels = SpendChannel.wallets.union([.jd, .meituan, .cardPresent, .unionPay, .applePay])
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
                 alternative: true, meters: [count("单笔满 ¥388", Int(eliteProgress.value("purchases")), 5),
                                            amount("累计消费", eliteProgress.value(), 3000)], plan: "5 笔 ¥388，或累计 ¥3,000"),
            goal(pack, "至高 5 倍积分包", cards: bank, channels: SpendChannel.wallets, reward: "封顶 50,000 额外积分",
                 rule: "档位｜合格网络消费不足 ¥10,000 额外加赠 2 倍基础积分，满 ¥10,000 额外加赠 5 倍。\n口径｜拿满加赠还需约 10,000 基础积分。逐笔取整、券后实付和卡种计分会影响结果。\n期限｜生效后 30 天。跨月时可按有效期内已核实的金额填写进度。",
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
        let cmb = cards("招商银行", containing: "全币种国际白金")
        let overseas = transactions(cmb, [.cardPresent, .applePay]).filter { $0.scene == .overseas }
        let huazhu = cards("招商银行", containing: "华住会")
        let huazhuEntries = transactions(huazhu, Self.all)
        let hotel = huazhuEntries.filter { $0.scene == .huazhu }
        let huazhuOverseas = huazhuEntries.filter { $0.scene == .overseas || $0.scene == .overseasOnline }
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
        let libertyProgress = progress("cmb-liberty", .amount("合格支付宝 / 微信消费", transactions(liberty, SpendChannel.wallets)))
        let jdProgress = progress("abc-jd", .amount("合格 Apple Pay / 京东消费", transactions(abcJD, [.applePay, .jd])))
        let pulseProgress = progress("hsbc-pulse", .amount("半年合资格签账", pulseSpend, currency: .hkd), interval: half)
        return [
            goal(teaProgress, "臻萃白 · 茶咖返利", cards: cgb,
                 reward: "指定茶咖 10%，最高 ¥100／月",
                 rule: "达标｜按已记录的 2026 规则，指定茶咖消费约 ¥1,000 可达返利上限。\n领取｜另需微信或支付宝在非返利商户完成 10 笔各满 ¥28 的消费。\n核对｜录入前按当期银行名单区分指定茶咖和其他商户。",
                 meters: [amount("指定茶咖", teaProgress.value(), 1000), count("非返利商户满 ¥28", Int(teaProgress.value("purchases")), 10)],
                 plan: "指定茶咖 ¥1,000 ＋ 10 笔各 ¥28（理论共 ¥1,280）"),
            goal(overseasProgress, "全币种 Visa 白金 · 境外线下返现", cards: cmb, channels: [.cardPresent, .applePay],
                 reward: "1% 返现，月上限等值 ¥1,000",
                 rule: "报名｜先在活动页报名。\n口径｜按合格境外线下交易的人民币等值入账金额填写。Apple Pay 的交易分类以账单为准。",
                 source: "https://market.cmbchina.com/ccard/wap/qbbwap/index.html", enroll: true,
                 meters: [amount("境外线下入账等值", overseasProgress.value(), 100000)], plan: "等值 ¥100,000"),
            goal(huazhuProgress, "华住会联名 · 月消费礼", cards: huazhu,
                 reward: "近一期最高 20,000 华住会积分 + 金会员月卡",
                 rule: "报名｜每月在掌上生活报名。\n档位｜近一期全场景满 ¥10,000 得 5,000 分和金会员月卡。华住官方满 ¥500 和 ¥1,000 各得 5,000 分。\n叠加｜总额达 ¥10,000 且其中的合格境外消费满 ¥5,000，再得 5,000 分。\n核对｜名额和分档见当期活动页。",
                 status: .provisional, source: "https://www.sohu.com/a/1080246494_121754840", enroll: true,
                 meters: [amount("全场景合计", huazhuProgress.value(), 10000), amount("华住官方渠道", huazhuProgress.value("hotel"), 1000),
                          amount("境外消费", huazhuProgress.value("overseas"), 5000)],
                 plan: "总额 ¥10,000，含华住 ¥1,000 和境外 ¥5,000"),
            goal(libertyProgress, "鸟白 · 常规积分 / 当期加赠", cards: liberty, channels: SpendChannel.wallets,
                 reward: "常规合格消费累计积分",
                 rule: "口径｜支付宝普通积分按银行规则逐笔取整。\n核对｜受邀多倍、微信活动及积分上限查掌上生活。",
                 status: .check, source: "https://market.cmbchina.com/MPage/online/231127164821961/zyf02/index.html"),
            goal(jdProgress, "京东 PLUS · 查新一期消费优惠", cards: abcJD, channels: [.applePay, .jd],
                 reward: "指定路径的京东优惠",
                 rule: "使用｜从掌银或京东当期活动入口核对可用支付方式。\n核对｜Apple Pay、京东支付的适用条件、名额和优惠以结账页为准。",
                 status: .check, source: "https://www.abchina.com/cn/CreditCard/ApplyCard/cardinfo/202201/t20220126_2106136.htm?cardId=2022012609291372025"),
            goal(pulseProgress, "Pulse · 内地澳门额外奖赏", cards: pulse, channels: pulseChannels,
                 reward: "2026 下半年额外 2% 奖赏钱，半年合资格上限 HK$80,000",
                 rule: "报名｜先登记。在内地、澳门使用绑定该卡的合资格移动支付或银联二维码。\n口径｜将银行折算后的港元金额填入，按半年度活动窗口累计。\n核对｜2027 年按近期档位暂排，续期与上限看 Reward+。",
                 source: "https://www.redhotoffers.hsbc.com.hk/sc/latest-offers/red-hot-overseas-spending-rewards/", enroll: true,
                 enrollmentMonths: (0..<6).map { SpendMonth(year: month.year, month: SpendMonth(halfStart).month + $0) }, carryover: true,
                 meters: [amount("半年合资格签账", pulseProgress.value(), 80000, currency: .hkd)], plan: "半年共 HK$80,000")
        ]
    }
}
