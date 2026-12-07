import AppKit
import SwiftUI

private func cardArtworkKey(_ text: String) -> String {
    text.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        .filter { $0.isLetter || $0.isNumber }
}

enum CardNetwork: String, CaseIterable {
    case unionpay, visa, mastercard, amex, jcb, discover

    private var aliases: [String] {
        switch self {
        case .unionpay: ["unionpay", "银联", "銀聯"]
        case .visa: ["visa"]
        case .mastercard: ["mastercard", "master", "万事达", "萬事達"]
        case .amex: ["amex", "americanexpress", "运通", "運通"]
        case .jcb: ["jcb"]
        case .discover: ["discover"]
        }
    }

    var name: String {
        switch self {
        case .unionpay: "银联"
        case .visa: "Visa"
        case .mastercard: "Mastercard"
        case .amex: "American Express"
        case .jcb: "JCB"
        case .discover: "Discover"
        }
    }

    static func match(_ text: String) -> Self? {
        let key = cardArtworkKey(text)
        let tokens = text.split { !$0.isLetter && !$0.isNumber }.map { cardArtworkKey(String($0)) }
        let matches = allCases.filter { network in
            network.aliases.contains(where: key.contains) || (network == .mastercard && tokens.contains("mc"))
        }
        return matches.count == 1 ? matches.first : nil
    }

    @MainActor private static let logos: [Self: NSImage] = allCases.reduce(into: [:]) { cache, network in
        if let url = Bundle.main.url(forResource: network.rawValue, withExtension: "svg", subdirectory: "NetworkMarks"),
           let image = NSImage(contentsOf: url) {
            cache[network] = image
        }
    }

    @MainActor var logo: NSImage? { Self.logos[self] }
}

struct CardArtwork: Decodable, Identifiable {
    let id: Int
    let bankID: String
    let name: String
    let network: String
    let file: String
    let source: String
    let aliases: [String]
    let automatic: Bool
    let type: CardKind?

    // zero means the user explicitly chose the app's built-in generic design.
    static let genericID = 0
    static let sourceURL = URL(string: "https://cards.no2.ac/")!

    var catalogLink: URL? { ["ArkFlow", "LookUp Cards"].contains(source) ? nil : Self.sourceURL }

    static let catalog: [CardArtwork] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "CardFaces"),
              let data = try? Data(contentsOf: url),
              let cards = try? JSONDecoder().decode([CardArtwork].self, from: data) else { return [] }
        return cards
    }()

    @MainActor private static let images: [Int: NSImage] = catalog.reduce(into: [:]) { cache, artwork in
        if let url = Bundle.main.resourceURL?.appendingPathComponent("CardFaces").appendingPathComponent(artwork.file),
           let image = NSImage(contentsOf: url) {
            cache[artwork.id] = image
        }
    }

    @MainActor var image: NSImage? { Self.images[id] }

    static func choices(for card: Card) -> [CardArtwork] {
        guard let bank = BankBrand.match(card.bank) else { return [] }
        let network = CardNetwork.match(card.network)
        return catalog.filter { item in
            (item.type ?? .credit) == card.kind && item.bankID == bank.id
                && (network == nil || network == CardNetwork.match(item.network))
        }
    }

    static func matching(_ card: Card) -> CardArtwork? {
        let choices = choices(for: card)
        if let selected = card.artworkID {
            return choices.first { $0.id == selected }
        }
        guard CardNetwork.match(card.network) != nil else { return nil }
        let name = cardArtworkKey(card.name)
        let candidates = choices.filter { item in
            item.automatic && ([item.name] + item.aliases).contains { cardArtworkKey($0) == name }
        }
        return candidates.count == 1 ? candidates.first : nil
    }
}

struct CardArtworkImage: View {
    let artwork: CardArtwork

    var body: some View {
        if let image = artwork.image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .accessibilityLabel(artwork.name + "卡面")
        }
    }
}

struct CardNetworkMark: View {
    let network: CardNetwork
    let image: NSImage
    var expanded = false

    private var markSize: CGSize {
        switch network {
        case .unionpay: CGSize(width: 54, height: 34)
        case .mastercard: CGSize(width: 50, height: 31)
        case .visa: CGSize(width: 48, height: 16)
        case .amex: CGSize(width: 32, height: 32)
        case .jcb: CGSize(width: 43, height: 33)
        case .discover: CGSize(width: 54, height: 34)
        }
    }

    var body: some View {
        let scale: CGFloat = expanded ? 1.12 : 1
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: markSize.width * scale, height: markSize.height * scale)
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .fixedSize()
            .accessibilityLabel(network.name + "卡组织")
    }
}
