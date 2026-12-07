import SwiftUI

struct BenefitRuleText: View {
    let text: String

    private static let headings: Set<String> = [
        "适用卡片", "活动对象", "活动时间", "范围", "报名", "参与方式", "达标", "门槛", "档位", "奖励",
        "发放", "领取", "领取方式", "使用", "有效期", "期限", "资格", "核对", "口径", "叠加", "入口", "注意"
    ]
    private static let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                if let url = URL(string: paragraph), Self.isWebURL(url), let host = url.host {
                    Link(destination: url) {
                        Label(host, systemImage: "arrow.up.right.square").font(.callout)
                    }.help(paragraph)
                } else if let (title, content) = Self.heading(in: paragraph) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Art.muted)
                        prose(content)
                    }
                } else {
                    prose(paragraph)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var paragraphs: [String] {
        text.components(separatedBy: .newlines).flatMap { line -> [String] in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            guard trimmed.count > 100, Self.heading(in: trimmed) == nil else { return [trimmed] }
            var parts: [String] = []
            var sentence = ""
            for character in trimmed {
                sentence.append(character)
                if "。；！？".contains(character), sentence.count >= 30 {
                    parts.append(sentence.trimmingCharacters(in: .whitespaces))
                    sentence = ""
                }
            }
            if !sentence.isEmpty { parts.append(sentence.trimmingCharacters(in: .whitespaces)) }
            return parts.filter { !$0.isEmpty }
        }
    }

    private static func heading(in paragraph: String) -> (String, String)? {
        guard let separator = paragraph.firstIndex(where: { "｜：:".contains($0) }) else { return nil }
        let title = paragraph[..<separator].trimmingCharacters(in: .whitespaces)
        let content = paragraph[paragraph.index(after: separator)...].trimmingCharacters(in: .whitespaces)
        guard headings.contains(title), !content.isEmpty else { return nil }
        return (title, content)
    }

    private static func isWebURL(_ url: URL) -> Bool {
        url.host != nil && ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    private func prose(_ paragraph: String) -> some View {
        var attributed = AttributedString(paragraph)
        let matches = Self.links?.matches(in: paragraph, range: NSRange(paragraph.startIndex..., in: paragraph)) ?? []
        for match in matches {
            guard let url = match.url, Self.isWebURL(url), let range = Range(match.range, in: paragraph),
                  let start = AttributedString.Index(range.lowerBound, within: attributed),
                  let end = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[start..<end].link = url
        }
        return Text(attributed).font(.callout).lineSpacing(4).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}
