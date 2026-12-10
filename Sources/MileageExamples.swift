import Foundation

enum MileageExamples {
    static func comparison(cards: [Card]) -> MileageComparison {
        MileageComparison(plans: [citic(cards), industrial(cards), agricultural(cards)])
    }

    static func templates(cards: [Card]) -> [MileagePlan] {
        comparison(cards: cards).plans + [pingAn(cards), huazhu(cards)]
    }

    private static func card(in cards: [Card], bank: String, containing word: String, network: String? = nil) -> Card? {
        cards.first {
            $0.kind == .credit && BankBrand.match($0.bank)?.id == bank &&
                $0.name.localizedCaseInsensitiveContains(word) && (network == nil || $0.network == network)
        }
    }

    private static func citic(_ cards: [Card]) -> MileagePlan {
        let yue = card(in: cards, bank: "citic", containing: "悦卡")
        let safari = card(in: cards, bank: "citic", containing: "Safari")
        let limit = SpendMoney.creditLimit(yue?.creditLimit).map(Double.init)
        let cap = min((limit ?? 25_000) * 8, 200_000)
        return MileagePlan(
            id: UUID(uuidString: "086C6C40-5A20-4418-BA14-3CD82C2730F1")!,
            title: "中信 Safari + 悦卡金卡",
            earningCardID: yue?.id, redemptionCardID: safari?.id, bank: "中信银行",
            annualFee: MileageAnnualFee(cash: 480),
            earning: MileageEarning(bonusTiers: [
                MileageBonusTier(through: 5_000, pointsPerYuan: 3),
                MileageBonusTier(through: 10_000, pointsPerYuan: 5),
                MileageBonusTier(pointsPerYuan: 7)
            ], bonusMonthlyLimit: cap, birthdayExtraPointsPerYuan: 7),
            redemption: MileageRedemption(pointsPerMile: 50, annualMileLimit: 50_000, step: 500),
            notes: "示例按悦卡金卡免年费已达标、Safari 实付 480 元、月日均资产大于 20 万测算。11 个普通月按 4、6、8 倍分档，生日月按 8 倍，奖励积分月封顶取固定额度的 8 倍与 20 万分较小者。按 Safari 的厦航档每 25,000 分兑换 500 里程估算，年度兑换上限为客户合计。资产机会成本另行考虑。",
            sources: [
                source("悦卡积分和固定额度上限", "https://creditcard.ecitic.com/h5/info/220510/index.html?cardCenter=99-01-01-32"),
                source("厦航白鹭积分合作伙伴兑换表", "https://ffp.xiamenair.com/zh-CN/upload/files/2026/d870c752d4c08202.pdf#page=12"),
                source("中信里程比例和年度上限", "https://creditcard.ecitic.com/gonggao/news_200320.shtml"),
                source("中信积分合并使用规则", "https://creditcard.ecitic.com/h5/jifenjihua/index.html")
            ]
        )
    }

    private static func industrial(_ cards: [Card]) -> MileagePlan {
        let held = card(in: cards, bank: "cib", containing: "悠逸商旅", network: "mc")
            ?? card(in: cards, bank: "cib", containing: "悠逸商旅")
        let recordedOlderBatch = held?.annualFee.contains("满 5 万元") == true
        let spend: Double = recordedOlderBatch ? 50_000 : 80_000
        let batch = recordedOlderBatch ? "按本机卡片已记录的旧批次，合格线上消费满 5 万元免当年 900 元年费。"
            : "按示例活动批次，合格线上消费满 8 万元免 900 元年费。"
        return MileagePlan(
            id: UUID(uuidString: "086C6C40-5A20-4418-BA14-3CD82C2730F2")!,
            title: "兴业悠逸商旅白金卡",
            earningCardID: held?.id, bank: "兴业银行",
            annualFee: MileageAnnualFee(method: .spend, cash: 900, spend: spend),
            redemption: MileageRedemption(tiered: true, pointsPerMile: 10, firstLimit: 10_000, step: 500),
            notes: batch + "假设 1 元积 1 分，只估算 10∶1 的年度优惠档，至多 10,000 里程，500 里程一档。超出优惠档的普通兑换价值暂未计入。年费批次与里程可用额度请按所选卡核对。",
            sources: [
                source("兴业悠逸商旅卡产品与兑换档", "https://creditcard.cib.com.cn/apply/products/BJseries/yysl.html"),
                source("兴业优惠档年度积分上限", "https://creditcard.cib.com.cn/news/notice/2020/20201102.html"),
                recordedOlderBatch
                    ? source("兴业旧批次 5 万元免年费", "https://m.cib.com.cn/creditcard/promotion/national/20251211.html")
                    : source("兴业新批次 8 万元免年费", "https://mobile.cib.com.cn/creditcard/promotion/national/20260928_1.html")
            ]
        )
    }

    private static func agricultural(_ cards: [Card]) -> MileagePlan {
        let plus = card(in: cards, bank: "abc", containing: "京东")
        return MileagePlan(
            id: UUID(uuidString: "086C6C40-5A20-4418-BA14-3CD82C2730F3")!,
            title: "农行普通卡 + 多渠道积分包",
            earningCardID: plus?.id, bank: "农业银行",
            annualFee: MileageAnnualFee(method: .purchases, cash: 580, purchaseTarget: 10, expectedPurchases: 10),
            package: MileagePointsPackage(enabled: true, price: 48.6, extraPointsPerYuan: 5, monthlyLimit: 100_000),
            redemption: MileageRedemption(pointsPerMile: 60, step: 500),
            notes: "消费用符合活动资格的农行京东 PLUS 联名卡，预计达标免年费。以四季度 48.6 元月包的参数估算连用 12 期，按 7 个合格渠道和已报名基础 1 倍测算，积分包另加 5 倍、每月最多赠 10 万分。兑换用 2027 年起普通档海航 60∶1 作参考。新一期积分包、基础积分活动、兑换限额及库存按实际情况调整。",
            sources: [
                source("农行多渠道五倍积分月包", "https://www.abchina.com.cn/cn/CreditCard/Special0ffers/All/dqdwbjfyb20260917.htm"),
                source("农行快捷支付基础积分说明", "https://www.abchina.com.cn/cn/CreditCard/cjwt/202609/t20260924_2681253.htm"),
                source("农行 2027 年里程兑换调整", "https://www.abchina.com/CN/CreditCard/AboutUs/Update/202608/t20260824_2657935.htm")
            ]
        )
    }

    private static func source(_ title: String, _ url: String) -> MileageRuleSource {
        MileageRuleSource(title: title, url: URL(string: url)!)
    }

    private static func pingAn(_ cards: [Card]) -> MileagePlan {
        let elite = card(in: cards, bank: "pingan", containing: "精英白金")
        return MileagePlan(title: "平安精英白金 · 次年年费", earningCardID: elite?.id, bank: "平安银行",
            annualFee: MileageAnnualFee(method: .spend, cash: 600, spend: 120_000),
            redemption: MileageRedemption(pointsPerMile: 0, enabled: false, platform: "壹钱包"),
            perks: [.init(kind: .transfer, uses: 0, monthlySpendMinimum: 3_000, usageLimit: 6, copay: 66,
                          alternativeMonthlyPurchases: .init(count: 5, minimum: 388)),
                    .init(kind: .delayInsurance)],
            notes: "合格消费按每元 1 分万里通积分测算。打开里程估值后，按壹钱包所选航司填写兑换比例及当期加赠。接送机按月累计 3,000 元达标路径估算，也可按当期规则通过 5 笔各满 388 元达标。按实际预计使用次数和估值填写。航延保障按保单条件，年度保障估值由你填写。",
            sources: [source("平安精英白金权益与年费", "https://b.pingan.com.cn/creditcard/huodong/jhadjybj/index.shtml"),
                      source("平安航班延误保障", "https://xyk.pingan.com/news/28564544")])
    }

    private static func huazhu(_ cards: [Card]) -> MileagePlan {
        let hotelCard = card(in: cards, bank: "cmb", containing: "华住会")
        return MileagePlan(title: "招行华住会 · 指定消费积分", earningCardID: hotelCard?.id, bank: "招商银行",
            annualFee: MileageAnnualFee(method: .purchases, cash: 300, purchaseTarget: 6, expectedPurchases: 6),
            earning: .init(basePointsPerYuan: 0), redemption: .init(enabled: false),
            notes: "2026 年第四季度每月报名。按公开分档估算，全场景满 10,000 元得 5,000 分，华住指定消费另按最高档得分，境外加赠需同时达到总额和境外门槛。初始按 1 期，名额和商户以掌上生活当期页为准。",
            hotelSettings: MileageHotelReward(enabled: true, name: "华住会积分", monthlyTotal: 10_000,
                monthlyDesignated: 500, baseMonthlyPoints: 5_000,
                tiers: [.init(spend: 500, points: 5_000), .init(spend: 1_000, points: 10_000)],
                independentDesignatedReward: true, overseasSettings: .init(minimum: 5_000, points: 5_000)))
    }
}
