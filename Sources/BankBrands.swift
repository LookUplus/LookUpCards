import AppKit
import SwiftUI

struct BankBrand: Identifiable {
    let id: String
    let name: String
    let tint: Int
    let aliases: [String]

    var logoName: String { id == "hsbc-cn" ? "hsbc" : id }

    private init(_ id: String, _ name: String, _ tint: Int, _ aliases: [String]) {
        self.id = id
        self.name = name
        self.tint = tint
        self.aliases = aliases
    }

    static let all: [BankBrand] = [
        .init("icbc", "工商银行", 0xCC0C24, ["工行", "工商", "中国工商银行", "中國工商銀行", "ICBC", "Industrial and Commercial Bank of China"]),
        .init("abc", "农业银行", 0x087C6C, ["农行", "農行", "农业", "农银", "中國農業銀行", "中国农业银行", "農業銀行", "ABC", "Agricultural Bank of China"]),
        .init("boc", "中国银行", 0xAA0C3A, ["中行", "中國銀行", "BOC", "Bank of China"]),
        .init("ccb", "建设银行", 0x00538A, ["建行", "建设", "建設銀行", "中国建设银行", "中國建設銀行", "CCB", "China Construction Bank"]),
        .init("bocom", "交通银行", 0x12477C, ["交行", "交通", "交通銀行", "BCM", "BOCOM", "Bank of Communications"]),
        .init("psbc", "邮储银行", 0x007653, ["邮储", "郵儲", "邮政银行", "邮政储蓄银行", "中国邮政储蓄银行", "中國郵政儲蓄銀行", "PSBC", "Postal Savings Bank of China"]),
        .init("cmb", "招商银行", 0xD41135, ["招行", "招商", "招商銀行", "CMB", "China Merchants Bank"]),
        .init("citic", "中信银行", 0xC90A21, ["中信", "中信銀行", "CITIC", "CNCB", "China CITIC Bank"]),
        .init("pingan", "平安银行", 0xED4F27, ["平安", "平安銀行", "Ping An", "Ping An Bank"]),
        .init("cib", "兴业银行", 0x005AA9, ["兴业", "興業", "興業銀行", "CIB", "Industrial Bank", "Industrial Bank Co Ltd"]),
        .init("cgb", "广发银行", 0xCC172A, ["广发", "廣發", "廣發銀行", "CGB", "China Guangfa Bank"]),
        .init("spd", "浦发银行", 0x003869, ["浦发", "浦發", "浦發銀行", "上海浦东发展银行", "上海浦東發展銀行", "SPD", "SPDB", "SPD Bank"]),
        .init("cmbc", "民生银行", 0x008A6E, ["民生", "民生銀行", "中国民生银行", "中國民生銀行", "CMBC", "China Minsheng Bank"]),
        .init("ceb", "光大银行", 0x9C498D, ["光大", "光大銀行", "中国光大银行", "中國光大銀行", "CEB", "China Everbright Bank"]),
        .init("hxb", "华夏银行", 0xCC1426, ["华夏", "華夏", "華夏銀行", "HXB", "Huaxia Bank"]),
        .init("czb", "浙商银行", 0xD5112B, ["浙商", "浙商銀行", "CZB", "CZBANK", "China Zheshang Bank"]),
        .init("hsbc-cn", "汇丰银行", 0xDE002B, ["汇丰中国", "汇丰银行中国", "汇丰银行中国有限公司", "HSBC China"]),
        .init("hsbc", "滙豐銀行", 0xDE002B, ["汇丰香港", "汇丰", "滙豐", "匯豐", "匯豐銀行", "香港上海汇丰银行", "香港上海滙豐銀行", "HSBC", "HSBC 汇丰", "HSBC 香港", "HSBC HK", "滙豐 HSBC", "香港汇丰", "香港滙豐", "滙豐香港", "匯豐香港"]),
        .init("sc", "渣打银行", 0x086AC5, ["渣打", "渣打銀行", "渣打香港", "SCB", "Standard Chartered", "Standard Chartered Bank"]),
        .init("za", "眾安銀行", 0x10B990, ["众安银行", "ZA Bank", "ZA Bank Limited"]),
    ]

    private static let byAlias: [String: BankBrand] = {
        var profiles: [String: BankBrand] = [:]
        for brand in all {
            for alias in [brand.name] + brand.aliases { profiles[key(alias)] = brand }
        }
        return profiles
    }()

    private static func key(_ text: String) -> String {
        text.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    static func match(_ text: String) -> BankBrand? {
        byAlias[key(text)]
    }

    static func displayName(for text: String) -> String {
        match(text)?.name ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
struct BankMark: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.bankProfiles) private var profiles
    let bank: String
    var size: CGFloat = 30

    private static let icons = BankBrand.all.reduce(into: [String: NSImage]()) { cache, brand in
        if let url = Bundle.main.url(forResource: brand.logoName, withExtension: "png", subdirectory: "BankMarks"),
           let icon = NSImage(contentsOf: url) {
            cache[brand.id] = icon
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26)
        let brand = BankBrand.match(bank)
        let profile = profiles.first { $0.name == BankBrand.displayName(for: bank) }
        let customLogo = profile?.logo.flatMap(NSImage.init(data:))
        Group {
            if let icon = customLogo ?? brand.flatMap({ Self.icons[$0.id] }) {
                let dark = scheme == .dark
                let tint = brand.map { Art.color($0.tint, $0.tint) } ?? Art.lavender
                Image(nsImage: icon)
                    .resizable()
                    .renderingMode(.original)
                    .interpolation(.high)
                    .scaledToFit()
                    .brightness(dark ? 0.17 : 0)
                    .saturation(dark ? 0.86 : 1)
                    .padding(size * 0.085)
                    .background {
                        if dark {
                            shape.fill(Art.surface)
                                .overlay { shape.fill(tint.opacity(0.09)) }
                        } else { shape.fill(.white) }
                    }
                    .overlay { shape.strokeBorder(dark ? Art.stroke.opacity(0.62) : Art.logoStroke, lineWidth: 1) }
            } else {
                Image(systemName: "building.columns.fill")
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(Art.lavender)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Art.coolWash, in: shape)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct BankProfile: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name = ""
    var website: URL?
    var notes = ""
    var logo: Data?
}

private struct BankProfilesKey: EnvironmentKey {
    static let defaultValue: [BankProfile] = []
}

extension EnvironmentValues {
    var bankProfiles: [BankProfile] {
        get { self[BankProfilesKey.self] }
        set { self[BankProfilesKey.self] = newValue }
    }
}
