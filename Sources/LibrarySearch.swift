import Foundation

struct LibrarySearch {
    private let cards: [(Card, String)]
    private let benefits: [(Benefit, String)]

    init(library: Library, agenda: ReminderAgenda) {
        var cardText: [UUID: String] = [:]
        cards = library.cards.map { card in
            let productAliases = CardMatching.productAliases.filter { card.name.localizedCaseInsensitiveContains($0.0) }
                .flatMap { $0.1 }
            let fields = [Self.bankText(card.bank), card.name, card.network, card.lastFour, card.kind.title,
                          card.annualFee, card.limit ?? ""] + productAliases
            let text = Self.normalize(fields.joined(separator: "\n"))
            cardText[card.id] = text
            return (card, text)
        }
        benefits = library.visibleBenefits.compactMap { benefit in
            guard !agenda.continuationIDs.contains(benefit.id) else { return nil }
            let fields = [benefit.title, benefit.details, benefit.category.rawValue, Self.bankText(benefit.bank),
                          benefit.cardID.flatMap { cardText[$0] } ?? ""]
            return (benefit, Self.normalize(fields.joined(separator: "\n")))
        }
    }

    func results(for query: String) -> (cards: [Card], benefits: [Benefit]) {
        let terms = Self.normalize(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return ([], []) }
        func matches(_ text: String) -> Bool { terms.allSatisfy { text.contains($0) } }
        return (cards.compactMap { matches($0.1) ? $0.0 : nil },
                benefits.compactMap { matches($0.1) ? $0.0 : nil })
    }

    private static func bankText(_ name: String) -> String {
        guard let brand = BankBrand.match(name) else { return name }
        return ([brand.name] + brand.aliases).joined(separator: "\n")
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }
}
