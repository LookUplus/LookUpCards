import CoreFoundation
import Foundation

final class BillRegexCache {
    var patterns: [String: NSRegularExpression] = [:]

    func regex(_ pattern: String) -> NSRegularExpression? {
        if let cached = patterns[pattern] { return cached }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        patterns[pattern] = compiled
        return compiled
    }

    func firstMatch(_ text: String, _ pattern: String) -> NSTextCheckingResult? {
        guard let r = regex(pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return r.firstMatch(in: text, options: [], range: range)
    }

    func matches(_ text: String, _ pattern: String) -> Bool {
        firstMatch(text, pattern) != nil
    }

    func group(_ text: String, _ pattern: String, index: Int = 1) -> String? {
        guard let m = firstMatch(text, pattern), m.numberOfRanges > index,
              let r = Range(m.range(at: index), in: text) else { return nil }
        return String(text[r])
    }
}

enum BillMoneyParse {
    static func cents(_ text: String) -> Int64? {
        let t = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "，", with: "")
        guard let m = t.range(of: #"[-+]?\d+(?:\.\d+)?"#, options: .regularExpression),
              var dec = Decimal(string: String(t[m]), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &dec, 2, .plain)
        return NSDecimalNumber(decimal: rounded * 100).int64Value
    }

    static func currencyCode(_ text: String) -> String {
        let upper = text.uppercased()
        for code in ["CNY", "RMB", "USD", "HKD", "JPY", "EUR", "GBP"] where upper.contains(code) {
            return code
        }
        if text.contains("人民币") { return "CNY" }
        if text.contains("港币") || text.contains("港元") { return "HKD" }
        if text.contains("美元") { return "USD" }
        return ""
    }

    static func spendCurrency(_ code: String) -> (SpendCurrency, Bool) {
        switch code.uppercased() {
        case "CNY", "RMB", "人民币": return (.cny, true)
        case "HKD", "港币", "港元": return (.hkd, true)
        default: return (.cny, false)
        }
    }
}

enum BillDates {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        c.firstWeekday = 2
        return c
    }()

    static func makeDay(_ y: Int, _ m: Int, _ d: Int) -> Date? {
        guard (1990...2200).contains(y), (1...12).contains(m), (1...31).contains(d) else { return nil }
        guard let date = calendar.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard parts.year == y, parts.month == m, parts.day == d else { return nil }
        return calendar.startOfDay(for: date)
    }

    static func fullDate(_ token: String, cache: BillRegexCache) -> Date? {
        let t = token.trimmingCharacters(in: .whitespaces)
        if let m = cache.firstMatch(t, #"^\s*(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})日?(?:\s+\d{1,2}:\d{2}(?::\d{2})?)?\s*$"#),
           let r1 = Range(m.range(at: 1), in: t), let r2 = Range(m.range(at: 2), in: t), let r3 = Range(m.range(at: 3), in: t),
           let y = Int(t[r1]), let mo = Int(t[r2]), let d = Int(t[r3]) {
            return makeDay(y, mo, d)
        }
        if cache.matches(t, #"^2\d(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])$"#),
           let yy = Int(t.prefix(2)), let mo = Int(t.dropFirst(2).prefix(2)), let d = Int(t.suffix(2)) {
            return makeDay(2000 + yy, mo, d)
        }
        return nil
    }

    static func monthDay(_ token: String, cache: BillRegexCache) -> (Int, Int)? {
        let t = token.trimmingCharacters(in: .whitespaces)
        if cache.matches(t, #"^(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])$"#),
           let m = Int(t.prefix(2)), let d = Int(t.suffix(2)) {
            return (m, d)
        }
        if cache.matches(t, #"^(?:0?[1-9]|1[0-2])/(?:0?[1-9]|[12]\d|3[01])$"#),
           let slash = t.firstIndex(of: "/"), let m = Int(t[..<slash]), let d = Int(t[t.index(after: slash)...]) {
            return (m, d)
        }
        return nil
    }

    static func resolveMonthDay(_ md: (Int, Int), near reference: Date) -> Date? {
        let refYear = calendar.component(.year, from: reference)
        let candidates = [-1, 0, 1].compactMap { makeDay(refYear + $0, md.0, md.1) }
        return candidates.min { abs($0.timeIntervalSince(reference)) < abs($1.timeIntervalSince(reference)) }
    }

    static func dateFromRFC2822(_ header: String) -> Date? {
        let cleaned = header.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let stripped = cleaned.replacingOccurrences(of: #"^[A-Za-z]{3},\s*"#, with: "", options: .regularExpression)
        for format in ["d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm Z", "d MMM yy HH:mm:ss Z"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = format
            if let d = f.date(from: stripped) { return d }
        }
        return nil
    }

    static func shortLabel(_ date: Date) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return String(format: "%02d/%02d", c.month ?? 0, c.day ?? 0)
    }
}

enum BillMIME {
    struct Parsed {
        let html: String
        let plain: String
        let sender: String
        let subject: String
        let messageID: String
        let date: Date?
        let hasPDF: Bool
    }

    private struct HeaderInfo {
        var fields: [String: String] = [:]
        var body: String
    }

    static func parse(emlData: Data) -> Parsed {
        let latin = String(data: emlData, encoding: .isoLatin1) ?? String(decoding: emlData, as: UTF8.self)
        var htmls: [String] = []
        var plains: [String] = []
        var hasPDF = false
        walk(latin, htmls: &htmls, plains: &plains, hasPDF: &hasPDF, depth: 0)
        let headers = headerInfo(latin).fields
        let subject = decodeHeaderValue(headers["subject"] ?? "")
        let messageID = (headers["message-id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let date = BillDates.dateFromRFC2822(headers["date"] ?? "")
        return Parsed(html: htmls.joined(separator: "\n"), plain: plains.joined(separator: "\n"),
                      sender: decodeHeaderValue(headers["from"] ?? ""), subject: subject, messageID: messageID, date: date, hasPDF: hasPDF)
    }

    private static func headerInfo(_ raw: String) -> HeaderInfo {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        guard let sep = normalized.range(of: "\n\n") else { return HeaderInfo(body: normalized) }
        let head = String(normalized[..<sep.lowerBound])
        let body = String(normalized[sep.upperBound...])
        var fields: [String: String] = [:]
        var lastKey: String?
        for line in head.components(separatedBy: "\n") where !line.isEmpty {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), let key = lastKey {
                fields[key] = (fields[key] ?? "") + " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].lowercased().trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if fields[key] == nil { fields[key] = value } else { fields[key] = (fields[key] ?? "") + ", " + value }
                lastKey = key
            }
        }
        return HeaderInfo(fields: fields, body: body)
    }

    private static func param(_ header: String, _ name: String) -> String? {
        let pattern = "(?i)" + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?:"([^"]*)"|([^;\s]*))"#
        guard let range = header.range(of: pattern, options: .regularExpression) else { return nil }
        let match = String(header[range])
        if let q1 = match.firstIndex(of: "\""), let q2 = match.lastIndex(of: "\""), q1 != q2 {
            return String(match[match.index(after: q1)..<q2])
        }
        guard let eq = match.firstIndex(of: "=") else { return nil }
        return match[match.index(after: eq)...].trimmingCharacters(in: .whitespaces)
    }

    private static func walk(_ raw: String, htmls: inout [String], plains: inout [String], hasPDF: inout Bool, depth: Int) {
        guard depth < 12 else { return }
        let info = headerInfo(raw)
        let ct = (info.fields["content-type"] ?? "text/plain").lowercased()
        let cte = (info.fields["content-transfer-encoding"] ?? "").lowercased()
        let disp = (info.fields["content-disposition"] ?? "").lowercased()
        let filename = info.fields["content-disposition"].flatMap { param($0, "filename") }
            ?? info.fields["content-type"].flatMap { param($0, "name") }

        if ct.hasPrefix("multipart/"), let boundary = param(info.fields["content-type"] ?? "", "boundary"), !boundary.isEmpty {
            let delimiter = "--" + boundary
            let parts = info.body.components(separatedBy: delimiter)
            for (index, part) in parts.enumerated() where index > 0 {
                if part.hasPrefix("--") { break }
                var bodyPart = part
                if bodyPart.hasPrefix("\n") { bodyPart.removeFirst() }
                if bodyPart.hasSuffix("\n") { bodyPart.removeLast() }
                walk(bodyPart, htmls: &htmls, plains: &plains, hasPDF: &hasPDF, depth: depth + 1)
            }
            return
        }

        if ct.contains("pdf") || (filename?.lowercased().hasSuffix(".pdf") == true) { hasPDF = true }
        let isAttachment = disp.contains("attachment") || (filename != nil && !ct.hasPrefix("text/"))
        guard !isAttachment else { return }
        guard let bytes = decodeTransfer(info.body, encoding: cte) else { return }
        if ct.hasPrefix("text/html") {
            let declared = info.fields["content-type"].flatMap { param($0, "charset") }
            htmls.append(decodeText(bytes: bytes, declared: declared))
        } else if ct.hasPrefix("text/plain") {
            let declared = info.fields["content-type"].flatMap { param($0, "charset") }
            plains.append(decodeText(bytes: bytes, declared: declared))
        }
    }

    private static func decodeTransfer(_ body: String, encoding: String) -> Data? {
        if encoding.contains("base64") {
            var b64 = body.filter { !$0.isWhitespace && $0 != "\r" && $0 != "\n" }
            let rem = b64.count % 4
            if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
            if let data = Data(base64Encoded: b64, options: []) { return data }
            return Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
        }
        guard let latinBytes = body.data(using: .isoLatin1) ?? body.data(using: .utf8) else { return nil }
        if encoding.contains("quoted-printable") {
            var out = [UInt8]()
            out.reserveCapacity(latinBytes.count)
            let arr = Array(latinBytes)
            var i = 0
            func hexVal(_ b: UInt8) -> UInt8? {
                switch b {
                case 48...57: return b - 48
                case 65...70: return b - 65 + 10
                case 97...102: return b - 97 + 10
                default: return nil
                }
            }
            while i < arr.count {
                if arr[i] == 0x3D {
                    if i + 1 < arr.count, arr[i + 1] == 0x0A { i += 2; continue }
                    if i + 2 < arr.count, arr[i + 1] == 0x0D, arr[i + 2] == 0x0A { i += 3; continue }
                    if i + 2 < arr.count, let h1 = hexVal(arr[i + 1]), let h2 = hexVal(arr[i + 2]) {
                        out.append(h1 * 16 + h2)
                        i += 3
                        continue
                    }
                }
                out.append(arr[i])
                i += 1
            }
            return Data(out)
        }
        return latinBytes
    }

    private static func cfEncoding(_ iana: String) -> String.Encoding {
        let cf = CFStringConvertIANACharSetNameToEncoding(iana as CFString)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    private static var gb18030: String.Encoding { cfEncoding("GB18030") }

    private static func stringEncoding(_ name: String) -> String.Encoding? {
        let n = name.lowercased().replacingOccurrences(of: "_", with: "-")
        switch n {
        case "utf-8", "utf8": return .utf8
        case "gbk", "gb2312", "gb18030", "cp936", "windows-936":
            return gb18030
        case "iso-8859-1", "latin1", "latin-1", "us-ascii", "ascii": return .isoLatin1
        case "big5", "big-5":
            return cfEncoding("Big5")
        default: return nil
        }
    }

    static func decodeText(bytes: Data, declared: String?) -> String {
        var candidates: [String] = []
        var encodings: [String.Encoding] = []
        if let declared, let e = stringEncoding(declared) { encodings.append(e) }
        if let metaRange = String(data: bytes.prefix(4096), encoding: .isoLatin1)?.range(of: #"charset\s*=\s*["']?([A-Za-z0-9_-]+)"#, options: .regularExpression) {
            let metaStr = String(String(data: bytes.prefix(4096), encoding: .isoLatin1)!)[metaRange]
            let cs = metaStr.replacingOccurrences(of: #"charset\s*=\s*["']?"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            if let e = stringEncoding(cs) { encodings.insert(e, at: 0) }
        }
        encodings.append(gb18030)
        encodings.append(.utf8)
        for e in encodings {
            if let s = String(data: bytes, encoding: e), !candidates.contains(s) { candidates.append(s) }
        }
        if let u = String(data: bytes, encoding: .utf8), let gbBytes = u.data(using: .isoLatin1),
           let fixed = String(data: gbBytes, encoding: gb18030), !candidates.contains(fixed) {
            candidates.append(fixed)
        }
        if candidates.isEmpty { return String(decoding: bytes, as: UTF8.self) }
        func score(_ s: String) -> Int {
            var good = 0
            for w in ["信用卡", "账单", "交易", "金额", "银行", "还款", "明细", "人民币"] {
                good += max(0, s.components(separatedBy: w).count - 1)
            }
            var bad = s.unicodeScalars.filter { $0.value == 0xFFFD }.count * 20
            for ch in "脨脣脪碌脜篓ÕËµ¥" where s.contains(ch) {
                bad += max(0, s.components(separatedBy: String(ch)).count - 1) * 3
            }
            return good * 10 - bad
        }
        return candidates.max { score($0) < score($1) } ?? candidates[0]
    }

    private static func decodeRawSegment(_ segment: String) -> String {
        guard segment.unicodeScalars.contains(where: { $0.value > 127 }) else { return segment }
        guard let bytes = segment.data(using: .isoLatin1) else { return segment }
        if let u = String(data: bytes, encoding: .utf8) { return u }
        if let gb = String(data: bytes, encoding: gb18030) { return gb }
        return decodeText(bytes: bytes, declared: nil)
    }

    private static func decodeHeaderValue(_ input: String) -> String {
        let pattern = #"=\?([^?]+)\?([bBqQ])\?([^?]*)\?="#
        guard let r = try? NSRegularExpression(pattern: pattern, options: []) else { return decodeRawSegment(input) }
        let ns = input as NSString
        let matches = r.matches(in: input, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return decodeRawSegment(input) }
        var out = ""
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                out += decodeRawSegment(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            let charset = ns.substring(with: m.range(at: 1))
            let enc = ns.substring(with: m.range(at: 2)).uppercased()
            let payload = ns.substring(with: m.range(at: 3))
            var data: Data?
            if enc == "B" {
                var b64 = payload
                let rem = b64.count % 4
                if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
                data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
            } else {
                let q = payload.replacingOccurrences(of: "_", with: " ")
                data = decodeTransfer(q, encoding: "quoted-printable")
            }
            if let data { out += decodeText(bytes: data, declared: charset) }
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length { out += decodeRawSegment(ns.substring(from: cursor)) }
        return out
    }
}

private final class BillHTMLNode {
    let tag: String
    var children: [BillHTMLNode] = []
    var textParts: [String] = []
    init(tag: String) { self.tag = tag }
}

struct BillHTMLTables {
    let tables: [[[String]]]
    let stream: [String]
    let plainText: String

    init(html: String) {
        let parser = _BillHTMLDOM()
        parser.parse(html)
        let dom = parser
        var allTables: [BillHTMLNode] = []
        var stream: [String] = []
        var allText: [String] = []

        func hasTable(_ n: BillHTMLNode) -> Bool {
            n.children.contains { $0.tag == "table" || hasTable($0) }
        }

        func walk(_ n: BillHTMLNode) {
            for ch in n.children {
                if ch.tag == "table" { allTables.append(ch) }
                if (ch.tag == "td" || ch.tag == "th"), !hasTable(ch) {
                    let t = cellText(ch)
                    if !t.isEmpty { stream.append(t) }
                }
                walk(ch)
            }
        }

        func collectText(_ n: BillHTMLNode) {
            allText.append(contentsOf: n.textParts)
            for ch in n.children {
                if ch.tag != "table" { collectText(ch) }
            }
        }

        func cellText(_ td: BillHTMLNode) -> String {
            var parts: [String] = []
            func collect(_ n: BillHTMLNode) {
                parts.append(contentsOf: n.textParts)
                for c in n.children where c.tag != "table" { collect(c) }
            }
            collect(td)
            return BillHTMLTables.cleanWS(parts.joined(separator: " "))
        }

        func rows(of table: BillHTMLNode) -> [[String]] {
            var trs: [BillHTMLNode] = []
            func findTr(_ n: BillHTMLNode) {
                for ch in n.children {
                    if ch.tag == "tr" { trs.append(ch) }
                    else if ch.tag != "table" && ch.tag != "td" && ch.tag != "th" { findTr(ch) }
                }
            }
            findTr(table)
            var out: [[String]] = []
            for tr in trs {
                let cells = tr.children.filter { $0.tag == "td" || $0.tag == "th" }.map(cellText)
                if cells.contains(where: { !$0.isEmpty }) { out.append(cells) }
            }
            return out
        }

        walk(dom.root)
        let tableRows = allTables.map(rows(of:)).filter { !$0.isEmpty }
        collectText(dom.root)

        var plain = BillHTMLTables.cleanWS(allText.joined(separator: " "))
        let rawPlain = BillHTMLTables.stripTags(html)
        if !rawPlain.isEmpty { plain = rawPlain }

        self.tables = tableRows
        self.stream = stream
        self.plainText = plain
    }

    static func stripTags(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)</?(br|tr|p|div|table|h[1-6])\b[^>]*>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
        s = entities(s)
        return s.components(separatedBy: .newlines).map(cleanWS).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func cleanWS(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named: [String: String] = [
            "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "middot": "·",
            "bull": "•", "yen": "¥", "copy": "©", "reg": "®", "hellip": "…", "mdash": "—", "ndash": "–",
            "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "minus": "−"
        ]
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].firstIndex(of: ";"), s.distance(from: i, to: semi) <= 12 {
                let token = String(s[s.index(after: i)..<semi])
                var replacement: String?
                if let mapped = named[token.lowercased()] { replacement = mapped }
                else if token.hasPrefix("#x") || token.hasPrefix("#X") {
                    if let code = UInt32(token.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code), code != 0 {
                        replacement = String(scalar)
                    }
                } else if token.hasPrefix("#") {
                    if let code = UInt32(token.dropFirst()), let scalar = Unicode.Scalar(code), code != 0 {
                        replacement = String(scalar)
                    }
                }
                if let replacement {
                    out += replacement
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }
}

private final class _BillHTMLDOM {
    let root = BillHTMLNode(tag: "root")
    private var stack: [BillHTMLNode] = []

    init() { stack = [root] }

    func parse(_ html: String) {
        var i = html.startIndex
        while i < html.endIndex {
            guard let lt = html[i...].firstIndex(of: "<") else {
                appendData(String(html[i...]))
                break
            }
            if lt > i { appendData(String(html[i..<lt])) }
            if html[lt...].hasPrefix("<!--") {
                if let close = html[lt...].range(of: "-->") {
                    i = close.upperBound
                    continue
                } else { break }
            }
            guard let gt = findTagEnd(from: lt, in: html) else { break }
            let rawTag = String(html[html.index(after: lt)..<gt])
            i = html.index(after: gt)
            let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("!"), !trimmed.hasPrefix("?") else { continue }
            let isClosing = trimmed.hasPrefix("/")
            var namePart = isClosing ? String(trimmed.dropFirst()) : trimmed
            if namePart.hasSuffix("/") { namePart = String(namePart.dropLast()) }
            let tag = namePart.prefix { $0.isLetter || $0.isNumber }.lowercased()
            guard !tag.isEmpty else { continue }
            if tag == "script" || tag == "style" {
                if !isClosing {
                    let closePattern = #"(?is)</\s*"# + tag + #"\s*>"#
                    if let closeRange = html[i...].range(of: closePattern, options: .regularExpression) {
                        i = closeRange.upperBound
                    } else { return }
                }
                continue
            }
            guard ["table", "tr", "td", "th"].contains(tag) else { continue }
            if isClosing {
                if let idx = stack.lastIndex(where: { $0.tag == tag }), idx > 0 {
                    stack.removeSubrange(idx..<stack.count)
                }
            } else {
                while stack.count > 1, shouldClose(tag, stack.last!.tag) { stack.removeLast() }
                let node = BillHTMLNode(tag: tag)
                stack.last!.children.append(node)
                if !(trimmed.hasSuffix("/") || trimmed.hasSuffix(" /")) { stack.append(node) }
            }
        }
    }

    private func findTagEnd(from start: String.Index, in s: String) -> String.Index? {
        var j = s.index(after: start)
        var quote: Character?
        while j < s.endIndex {
            let ch = s[j]
            if let q = quote {
                if ch == q { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == ">" {
                return j
            }
            j = s.index(after: j)
        }
        return nil
    }

    private func shouldClose(_ newTag: String, _ topTag: String) -> Bool {
        switch newTag {
        case "table": return ["td", "th", "tr"].contains(topTag)
        case "tr": return ["td", "th", "tr"].contains(topTag)
        case "td", "th": return ["td", "th"].contains(topTag)
        default: return false
        }
    }

    private func appendData(_ raw: String) {
        stack.last?.textParts.append(BillHTMLTables.entities(raw))
    }
}


enum BillStatementParser {
    static func parse(raw: String, mailID: String, receivedDate: Date? = nil, senderHint: String? = nil, subjectHint: String? = nil) -> BillStatement? {
        parse(data: Data(raw.utf8), mailID: mailID, receivedDate: receivedDate, senderHint: senderHint, subjectHint: subjectHint)
    }

    static func parse(data: Data, mailID: String, receivedDate: Date? = nil, senderHint: String? = nil, subjectHint: String? = nil) -> BillStatement? {
        let mime = BillMIME.parse(emlData: data)
        let sender = senderHint ?? mime.sender
        let subject = subjectHint ?? mime.subject
        guard let bank = BillBank.detect(sender: sender, subject: subject) else { return nil }
        let msgKey = BillDigest.sha256("msg|" + (mime.messageID.isEmpty ? sender + "|" + subject + "|" + String(mime.date?.timeIntervalSince1970 ?? 0) : mime.messageID.lowercased()))
        let received = mime.date ?? receivedDate
        let htmlForParsing = mime.html.isEmpty ? "<pre>\(escapeHTML(mime.plain))</pre>" : mime.html
        let doc = BillHTMLTables(html: htmlForParsing)
        let st = doc.stream
        let cache = BillRegexCache()
        let refDate = cycleReference(doc: doc, st: st, cache: cache, fallback: received)

        switch bank {
        case .cib:
            return parseCIB(doc: doc, st: st, cache: cache, bank: bank, mailID: mailID, msgKey: msgKey,
                            subject: subject, received: received, refDate: refDate)
        case .abc:
            return parseABC(doc: doc, st: st, cache: cache, bank: bank, mailID: mailID, msgKey: msgKey,
                            subject: subject, received: received, refDate: refDate)
        case .cmb:
            return parseCMB(doc: doc, st: st, cache: cache, bank: bank, mailID: mailID, msgKey: msgKey,
                            subject: subject, received: received, refDate: refDate)
        case .cgb:
            return parseCGB(doc: doc, st: st, cache: cache, bank: bank, mailID: mailID, msgKey: msgKey,
                            subject: subject, received: received, refDate: refDate)
        case .icbc:
            return parseICBC(doc: doc, st: st, cache: cache, bank: bank, mimeHasPDF: mime.hasPDF, mailID: mailID, msgKey: msgKey,
                             subject: subject, received: received, refDate: refDate)
        case .ccb:
            return parseCCB(doc: doc, st: st, cache: cache, bank: bank, mailID: mailID, msgKey: msgKey,
                            subject: subject, received: received, refDate: refDate)
        case .pingan:
            return parsePAB(doc: doc, st: st, cache: cache, bank: bank, mailID: mailID, msgKey: msgKey,
                            subject: subject, received: received, refDate: refDate)
        case .citic:
            return parseCITIC(doc: doc, st: st, cache: cache, bank: bank, mailID: mailID, msgKey: msgKey,
                              subject: subject, received: received, refDate: refDate)
        }
    }

    // MARK: - Shared helpers

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func cycleReference(doc: BillHTMLTables, st: [String], cache: BillRegexCache, fallback: Date?) -> (ref: Date, start: Date?, end: Date?, text: String) {
        let head = String(doc.plainText.prefix(3500))
        let joinedSt = st.prefix(80).joined(separator: " ")
        if let m = cache.firstMatch(head, #"(\d{4}[-/]\d{1,2}[-/]\d{1,2})\s*[-–—~至]+\s*(\d{4}[-/]\d{1,2}[-/]\d{1,2})"#),
           let r1 = Range(m.range(at: 1), in: head), let r2 = Range(m.range(at: 2), in: head),
           let d1 = BillDates.fullDate(String(head[r1]), cache: cache), let d2 = BillDates.fullDate(String(head[r2]), cache: cache) {
            return (d1, d1, d2, "\(ymdSlash(d1)) – \(ymdSlash(d2))")
        }
        let combined = head + " " + joinedSt
        if let m = cache.firstMatch(combined, #"(\d{4})年(\d{1,2})月(\d{1,2})日\s*(?:至|[-–—~])\s*(\d{4})年(\d{1,2})月(\d{1,2})日"#) {
            func part(_ i: Int) -> Int { Range(m.range(at: i), in: combined).flatMap { Int(combined[$0]) } ?? 0 }
            if let d1 = BillDates.makeDay(part(1), part(2), part(3)), let d2 = BillDates.makeDay(part(4), part(5), part(6)) {
                return (d1, d1, d2, "\(ymdSlash(d1)) – \(ymdSlash(d2))")
            }
        }
        if let m = cache.firstMatch(joinedSt, #"Statement Date\s+(20\d{2}年\d{1,2}月\d{1,2}日)"#), let r = Range(m.range(at: 1), in: joinedSt),
           let sd = BillDates.fullDate(String(joinedSt[r]), cache: cache) {
            return (sd, nil, sd, "账单日 " + ymdSlash(sd))
        }
        if let f = fallback {
            return (f, nil, nil, "收件 " + ymdSlash(f))
        }
        let now = Date.now
        return (now, nil, nil, "账单")
    }

    private static func ymdSlash(_ d: Date) -> String {
        let c = BillDates.calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func ymdDash(_ d: Date) -> String {
        let c = BillDates.calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func dueText(_ st: [String], cache: BillRegexCache, plain: String, ref: Date) -> String? {
        let joined = st.prefix(80).joined(separator: " ")
        if let m = cache.firstMatch(joined, #"(?:Payment Due Date|到期还款日|最后还款日|本期还款日)[^\d]{0,30}(20\d{2}[-/年]\d{1,2}[-/月]\d{1,2}日?)"#),
           let r = Range(m.range(at: 1), in: joined) {
            return ymdSlash(BillDates.fullDate(String(joined[r]), cache: cache) ?? ref)
                .replacingOccurrences(of: ymdSlash(ref), with: ymdSlash(BillDates.fullDate(String(joined[r]), cache: cache) ?? ref))
                .isEmpty ? nil : BillDates.fullDate(String(joined[r]), cache: cache).map(ymdSlash) ?? String(joined[r])
        }
        if let m = cache.firstMatch(plain, #"(?:最后还款日|到期还款日|本期还款日)[^0-9\n]{0,20}(20\d{2}[年/-]\d{1,2}[月/-]\d{1,2}日?)"#),
           let r = Range(m.range(at: 1), in: plain) {
            let token = String(plain[r])
            if let d = BillDates.fullDate(token, cache: cache) { return ymdSlash(d) }
            return token
        }
        if let m = cache.firstMatch(plain, #"最后还款日[^0-9]{0,20}(\d{1,2}月\d{1,2}日)"#), let r = Range(m.range(at: 1), in: plain) {
            return String(plain[r])
        }
        return nil
    }

    private static func isFourDigits(_ s: String, cache: BillRegexCache) -> Bool {
        cache.matches(s, #"^\d{4}$"#)
    }

    private static func makeRow(bank: BillBank, tail: String, trans: Date, post: Date?, desc: String,
                                kind: BillTxnKind, channel: SpendChannel, conf: BillChannelConfidence,
                                scene: SpendScene, currency: SpendCurrency, supportedCurrency: Bool,
                                settleCode: String, signed: Int64, origText: String, bankAppHint: Bool,
                                ordinal: inout [String: Int]) -> BillParsedRow {
        let cleanKey = desc.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let baseKey = "bill1|\(bank.rawValue)|\(tail)|\(ymdDash(trans))|\(abs(signed))|\(currency.rawValue)|\(kind == .purchase ? "P" : "N")|\(cleanKey)"
        let idx = ordinal[baseKey, default: 0]
        ordinal[baseKey] = idx + 1
        let rowID = BillDigest.sha256(baseKey + "#\(idx)")
        let personal = isPersonalPayee(desc: desc, kind: kind)
        return BillParsedRow(id: rowID, bank: bank, cardLast4: tail, transDate: trans, postDate: post,
                             rawDescription: desc, kind: kind, channel: channel, channelConfidence: conf,
                             scene: scene, currency: currency, supportedCurrency: supportedCurrency,
                             settleCurrencyCode: settleCode, amountCents: abs(signed), signedAmountCents: signed,
                             origAmountText: origText, personalPayeeHint: personal, bankAppHint: bankAppHint,
                             memo: makeMemo(raw: desc))
    }

    private static func isPersonalPayee(desc: String, kind: BillTxnKind) -> Bool {
        guard kind == .purchase, desc.contains("支付宝") || desc.contains("财付通") || desc.contains("微信") else { return false }
        let m = makeMemo(raw: desc)
        return m.range(of: #"^[\u4e00-\u9fa5]{2,3}$"#, options: .regularExpression) != nil
    }

    private static func makeMemo(raw: String) -> String {
        var s = BillHTMLTables.cleanWS(raw)
        s = s.replacingOccurrences(of: #"^\([^)]*\)\s*"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^(网上消费|境外消费)\s+"#, with: "", options: .regularExpression)
        let prefixPattern = #"^(支付宝快捷|财付通快捷|钱袋宝快捷支付|钱袋宝支付|微信支付|财付通|支付宝|抖音支付|多多支付|拼多多支付|京东支付|美团支付|微信)[\-—–－，,：:\s]+"#
        for _ in 0..<4 {
            let next = s.replacingOccurrences(of: prefixPattern, with: "", options: .regularExpression)
            if next == s { break }
            s = next
        }
        s = s.replacingOccurrences(of: #"^消费[-—–－，,：:\s]+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\d{10,}"#, with: "••••", options: .regularExpression)
        s = BillHTMLTables.cleanWS(s)
        if s.isEmpty { s = BillHTMLTables.cleanWS(raw) }
        return String(s.prefix(80))
    }

    private static let cashbackWords = ["月刷月有礼", "达标笔笔返", "周周有金喜", "周周刷", "6积分", "六积分", "回馈金",
                                       "还款券", "还款金抵扣", "积分抵扣还款", "分期利息优惠", "财政贴息", "消费赢返现",
                                       "立减金", "返现", "积分抵扣", "赠送"]
    private static let repaymentWords = ["还款", "自动购汇", "购汇转入", "转入外币账户", "银联入账", "卡卡转账"]
    private static let refundWords = ["退货", "退款", "撤销"]
    private static let feeWords = ["年费", "利息", "违约金", "手续费", "工本费", "服务费", "定制费", "积分刷刷乐"]
    private static let transferWords = ["转账", "取现", "预借现金"]

    private static func containsAny(_ text: String, _ words: [String]) -> Bool {
        words.contains { text.contains($0) }
    }

    private static func nonPurchaseCommon(_ desc: String, includeInstallment: Bool = true) -> BillTxnKind? {
        let dl = desc.lowercased()
        if containsAny(desc, cashbackWords) || dl.contains("cashback") || desc.hasPrefix("赠送") { return .cashback }
        if containsAny(desc, repaymentWords) { return .repayment }
        if containsAny(desc, refundWords) { return .refund }
        if containsAny(desc, feeWords) { return .fee }
        if includeInstallment, desc.contains("分期") { return .installment }
        if containsAny(desc, transferWords) { return .transfer }
        return nil
    }

    private static func channelFor(_ desc: String, kind: BillTxnKind) -> (SpendChannel, BillChannelConfidence, Bool) {
        let dl = desc.lowercased()
        if dl.contains("apple pay") || dl.contains("applepay") { return (.applePay, .high, false) }
        if desc.contains("云闪付扫码") || desc.hasPrefix("云闪付") || desc.prefix(8).contains("云闪付") {
            return (.unionPay, .high, false)
        }
        if desc.contains("财付通") || desc.contains("微信支付") { return (.wechat, .high, false) }
        if desc.contains("支付宝") { return (.alipay, .high, false) }
        if desc.contains("抖音支付") { return (.douyin, .high, false) }
        if desc.contains("多多支付") || desc.contains("拼多多支付") { return (.pinduoduo, .high, false) }
        if desc.contains("京东支付") { return (.jd, .high, false) }
        if desc.contains("美团支付") { return (.meituan, .high, false) }
        if desc.contains("程支付") { return (.cheng, .high, false) }
        if kind == .purchase, desc.contains("掌上生活优惠商户") || desc.contains("兴业生活支付") {
            return (.other, .medium, true)
        }
        if desc.contains("钱袋宝") || desc.contains("美团") { return (.meituan, .medium, false) }
        return (.unknown, .low, false)
    }

    private static func sceneFor(bank: BillBank, desc: String) -> SpendScene {
        guard bank == .cgb else { return .ordinary }
        let dl = desc.lowercased()
        let teaWords = ["霸王茶姬", "chagee", "瑞幸", "luckin", "星巴克", "starbucks", "茶百道", "喜茶", "奈雪",
                        "库迪", "cotti", "manner", "tims", "古茗", "蜜雪冰城", "沪上阿姨", "书亦烧仙草"]
        return teaWords.contains { dl.contains($0.lowercased()) } ? .gfCafe : .ordinary
    }

    private static func statementKey(_ bank: BillBank, tailKey: String, cycleStart: Date?, cycleEnd: Date?, ref: Date?) -> String {
        let cs = cycleStart.map(ymdDash) ?? ""
        let ce = cycleEnd.map(ymdDash) ?? ""
        let rf = ref.map(ymdDash) ?? ""
        return BillDigest.sha256("stmt|\(bank.rawValue)|\(tailKey)|\(cs)|\(ce)|\(rf)")
    }

    private static func makeStatement(id: String, msgKey: String, mailID: String, bank: BillBank, subject: String,
                                      received: Date?, cycleText: String, dueText: String?, cycleStart: Date?, cycleEnd: Date?,
                                      rows: [BillParsedRow], citicRows: [BillCiticRow] = [], totalDue: Int64? = nil, minDue: Int64? = nil,
                                      reconciliation: BillReconciliation, notice: String?) -> BillStatement {
        BillStatement(id: id, messageKey: msgKey, mailID: mailID, bank: bank, subject: subject, receivedDate: received,
                      cycleText: cycleText, dueText: dueText, cycleStart: cycleStart, cycleEnd: cycleEnd,
                      rows: rows, citicRows: citicRows, citicTotalDueCents: totalDue, citicMinDueCents: minDue,
                      reconciliation: reconciliation, notice: notice)
    }

    // MARK: - CIB

    private static func parseCIB(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank,
                                 mailID: String, msgKey: String, subject: String, received: Date?,
                                 refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        var tails = Set<String>()
        for t in st where t.contains("卡号末四位") {
            if let m = cache.firstMatch(t, #"卡号末四位\s*(\d{4})"#), let r = Range(m.range(at: 1), in: t) {
                tails.insert(String(t[r]))
            }
        }
        let tailList = tails.sorted()
        let defaultTail = tailList.first ?? ""
        var rows: [BillParsedRow] = []
        var ordinal: [String: Int] = [:]
        for tb in doc.tables {
            for r in tb where r.count == 5 {
                guard let d1 = BillDates.fullDate(r[0], cache: cache), let d2 = BillDates.fullDate(r[1], cache: cache),
                      let signed = BillMoneyParse.cents(r[4]) else { continue }
                let desc = r[2]
                let kind = nonPurchaseCommon(desc) ?? (signed < 0 ? .refund : .purchase)
                let (ch, conf, bankApp) = kind == .purchase ? channelFor(desc, kind: kind) : (.unknown, .low, false)
                let chFinal = bankApp ? ch : (kind == .purchase ? ch : .unknown)
                rows.append(makeRow(bank: bank, tail: defaultTail, trans: d1, post: d2, desc: desc, kind: kind,
                                    channel: chFinal, conf: kind == .purchase ? conf : .low,
                                    scene: sceneFor(bank: bank, desc: desc), currency: .cny, supportedCurrency: true,
                                    settleCode: "CNY", signed: signed, origText: r[3], bankAppHint: bankApp, ordinal: &ordinal))
            }
        }
        let joined = st.joined(separator: " ")
        var recon = BillReconciliation(state: .unverified, detail: "未找到汇总公式锚点")
        if let nbM = cache.firstMatch(joined, #"本期应缴余额\s*[:：]?\s*(-?[\d,]+\.\d+)\s*元"#) ?? cache.firstMatch(joined, #"本期应缴余额 New Balance\s+(-?[\d,]+\.\d+)"#),
           let pbM = cache.firstMatch(joined, #"上期账单余额\s*Previous Balance\s*(-?[\d,]+\.\d+)"#),
           let nbR = Range(nbM.range(at: 1), in: joined), let pbR = Range(pbM.range(at: 1), in: joined),
           let nb = BillMoneyParse.cents(String(joined[nbR])), let pb = BillMoneyParse.cents(String(joined[pbR])) {
            let net = rows.reduce(0) { $0 + $1.signedAmountCents }
            let target = nb - pb
            if abs(net - target) <= 2 {
                recon = BillReconciliation(state: .balanced, detail: "对账一致：\(rows.count) 行净变动 ¥\(fmt(net)) = 应缴余额差额")
            } else {
                recon = BillReconciliation(state: .mismatch, detail: "对账差额 ¥\(fmt(net - target))（明细净额 ¥\(fmt(net)) / 账单差额 ¥\(fmt(target))）")
            }
        }
        let id = statementKey(bank, tailKey: tailList.joined(separator: ","), cycleStart: refDate.start, cycleEnd: refDate.end ?? refDate.ref, ref: refDate.ref)
        let notice = rows.isEmpty ? (doc.plainText.isEmpty ? "未能解析正文" : nil) : (tailList.count > 1 ? "检测到多个卡尾号，请逐行核对卡归属" : nil)
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: rows, reconciliation: recon, notice: notice)
    }

    private static func fmt(_ cents: Int64) -> String {
        let v = Decimal(cents) / 100
        return NSDecimalNumber(decimal: v).stringValue
    }

    // MARK: - ABC

    private static func parseABC(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank,
                                 mailID: String, msgKey: String, subject: String, received: Date?,
                                 refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        let headerText = st.prefix(20).joined(separator: " ")
        let headerTail = cache.group(headerText, #"尾号\s*(\d{4})"#) ?? ""
        let sections: Set<String> = ["还款", "消费", "退货", "其他", "分期", "费用"]
        let detailStart = st.firstIndex(of: "交易明细") ?? 0
        var curSec = ""
        var rows: [BillParsedRow] = []
        var ordinals: [String: Int] = [:]
        var secByRowID: [String: String] = [:]
        var k = detailStart
        let amtPattern = #"^-?\d+(?:\.\d+)?/[A-Za-z]{3}$"#
        while k < st.count {
            let t = st[k].trimmingCharacters(in: .whitespaces)
            if t == "●", k + 1 < st.count, sections.contains(st[k + 1].trimmingCharacters(in: .whitespaces)) {
                curSec = st[k + 1].trimmingCharacters(in: .whitespaces)
                k += 2
                continue
            }
            if cache.matches(t, #"^2\d(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])$"#) {
                var pairIdx: Int?
                var j = k + 2
                while j + 1 < min(st.count, k + 10) {
                    if cache.matches(st[j], amtPattern), cache.matches(st[j + 1], amtPattern) {
                        pairIdx = j
                        break
                    }
                    j += 1
                }
                if let pi = pairIdx, let d1 = BillDates.fullDate(t, cache: cache), let d2 = BillDates.fullDate(st[k + 1], cache: cache),
                   let settleCents = BillMoneyParse.cents(st[pi + 1]) {
                    let middle = Array(st[(k + 2)..<pi])
                    let tail = middle.first(where: { isFourDigits($0, cache: cache) }) ?? headerTail
                    let desc = middle.filter { !isFourDigits($0, cache: cache) }.joined(separator: " ")
                    let signed = -settleCents
                    let code = BillMoneyParse.currencyCode(st[pi + 1])
                    let (cur, supported) = BillMoneyParse.spendCurrency(code)
                    let kind: BillTxnKind = {
                        switch curSec {
                        case "还款": return nonPurchaseCommon(desc) ?? .repayment
                        case "退货": return .refund
                        case "分期": return containsAny(desc, refundWords) ? .refund : .installment
                        case "费用": return .fee
                        case "其他":
                            return nonPurchaseCommon(desc) ?? (signed < 0 ? .refund : .other)
                        default:
                            if let np = nonPurchaseCommon(desc, includeInstallment: false) { return np }
                            if desc.contains("跨行商户分期") || desc.contains("消费分期") { return .installment }
                            if signed < 0 { return .refund }
                            return .purchase
                        }
                    }()
                    let (ch, conf, bankApp) = kind == .purchase ? channelFor(desc, kind: kind) : (.unknown, .low, false)
                    let orig = st[pi]
                    let row = makeRow(bank: bank, tail: tail, trans: d1, post: d2, desc: desc, kind: kind,
                                      channel: kind == .purchase ? ch : .unknown, conf: kind == .purchase ? conf : .low,
                                      scene: sceneFor(bank: bank, desc: desc), currency: cur, supportedCurrency: supported,
                                      settleCode: code, signed: signed, origText: orig, bankAppHint: bankApp, ordinal: &ordinals)
                    rows.append(row)
                    secByRowID[row.id] = curSec
                    k = pi + 2
                    continue
                }
            }
            k += 1
        }
        // Reconciliation: per currency sum of positive signed (debits) == New Charge; self-verify bank formula
        var currencyBlocks: [(String, [Int64])] = []
        for (idx, token) in st.enumerated() {
            if cache.matches(token, #"^(人民币|美元|港币)\([A-Z]{3}\)$"#), let codeR = cache.group(token, #"\(([A-Z]{3})\)"#) {
                var nums: [Int64] = []
                var j = idx + 1
                while j < st.count, nums.count < 7 {
                    if let v = BillMoneyParse.cents(st[j]) { nums.append(v); j += 1 } else { break }
                }
                if nums.count == 7 { currencyBlocks.append((codeR, nums)) }
            }
        }
        var recon = BillReconciliation(state: .unverified, detail: "未找到汇总公式锚点")
        if !currencyBlocks.isEmpty {
            var mismatches: [String] = []
            var selfValid = true
            var checkedCount = 0
            for (cur, nums) in currencyBlocks {
                let nb = nums[0], nd = nums[1], pb = nums[2], pd = nums[3], nc = nums[4], pay = nums[5], adj = nums[6]
                if abs((nb - nd) - (pb - pd + nc - pay - adj)) > 2 { selfValid = false; continue }
                checkedCount += 1
                let debitSum = rows.filter { $0.settleCurrencyCode == cur && $0.signedAmountCents > 0 }.reduce(0) { $0 + $1.signedAmountCents }
                if abs(debitSum - nc) > 2 {
                    mismatches.append("\(cur) 差 ¥\(fmt(debitSum - nc))")
                }
            }
            if selfValid && !currencyBlocks.isEmpty && checkedCount > 0 {
                if mismatches.isEmpty {
                    recon = BillReconciliation(state: .balanced, detail: "对账一致：支出扣款合计与账单 New Charge 全部相符")
                } else {
                    recon = BillReconciliation(state: .mismatch, detail: "对账差异：" + mismatches.joined(separator: "、"))
                }
            }
        }
        let tailSet = Array(Set(rows.map(\.cardLast4).filter { !$0.isEmpty })).sorted()
        let id = statementKey(bank, tailKey: headerTail.isEmpty ? tailSet.joined(separator: ",") : headerTail,
                              cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: rows, reconciliation: recon, notice: nil)
    }

    // MARK: - CMB

    private static func findSixYuanWindow(_ st: [String], cache: BillRegexCache) -> (endIndex: Int, values: [Int64])? {
        var runs: [[Int]] = []
        var cur: [Int] = []
        for (k, token) in st.enumerated() {
            if token.hasPrefix("¥") { cur.append(k) }
            else {
                if cur.count >= 6 { runs.append(cur) }
                cur = []
            }
        }
        if cur.count >= 6 { runs.append(cur) }
        for run in runs {
            guard run.count >= 6 else { continue }
            for s in stride(from: run.count - 6, through: 0, by: -1) {
                let idxs = Array(run[s..<(s + 6)])
                guard let last = idxs.last, let first = idxs.first, last - first == 5 else { continue }
                var vals: [Int64] = []
                var ok = true
                for j in idxs {
                    guard let v = BillMoneyParse.cents(st[j]) else { ok = false; break }
                    vals.append(v)
                }
                guard ok else { continue }
                let nb = vals[0], pb = vals[1], pp = vals[2], nc = vals[3], adj = vals[4], itr = vals[5]
                if abs(pb) + abs(nc) + abs(nb) == 0 { continue }
                if abs(nb - (pb - pp + nc - adj + itr)) <= 1 {
                    return (last + 1, vals)
                }
            }
        }
        return nil
    }

    private static func parseCMB(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank,
                                 mailID: String, msgKey: String, subject: String, received: Date?,
                                 refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        let sections: Set<String> = ["还款", "分期", "退款", "消费", "取现", "其他", "费用", "利息"]
        let win = findSixYuanWindow(st, cache: cache)
        let s0 = win?.endIndex ?? 0
        var end0 = st.count
        for k in s0..<st.count {
            if st[k].hasPrefix("★") || st[k].contains("上述交易摘要") {
                end0 = k
                break
            }
        }
        var sec = ""
        var rows: [BillParsedRow] = []
        var ordinals: [String: Int] = [:]
        var posChargeSum: Int64 = 0
        var k = s0
        while k < end0 {
            let t = st[k].trimmingCharacters(in: .whitespaces)
            if sections.contains(t) { sec = t; k += 1; continue }
            if t.hasPrefix("¥"), k + 1 < end0, k >= 1, isFourDigits(st[k + 1], cache: cache), let amtCents = BillMoneyParse.cents(t) {
                let desc = st[k - 1]
                let prev1 = k >= 2 ? st[k - 2] : ""
                let prev2 = k >= 3 ? st[k - 3] : ""
                let mdPrev1 = BillDates.monthDay(prev1, cache: cache)
                let mdPrev2 = BillDates.monthDay(prev2, cache: cache)
                let isMDDesc = BillDates.monthDay(desc, cache: cache) != nil
                if !isMDDesc, mdPrev1 != nil || mdPrev2 != nil {
                    let ref = refDate.end ?? refDate.ref
                    var trans: Date?
                    var post: Date?
                    if let m1 = mdPrev1, let m2 = mdPrev2 {
                        trans = BillDates.resolveMonthDay(m2, near: ref)
                        post = BillDates.resolveMonthDay(m1, near: ref)
                    } else if let m1 = mdPrev1 {
                        trans = BillDates.resolveMonthDay(m1, near: ref)
                    }
                    if let transDate = trans {
                        let tail = st[k + 1]
                        let kind: BillTxnKind = {
                            switch sec {
                            case "还款": return containsAny(desc, ["回馈", "返现", "红包"]) ? .cashback : .repayment
                            case "退款": return .refund
                            case "取现": return .transfer
                            case "费用", "利息": return .fee
                            case "分期":
                                if desc.contains("利息") { return .fee }
                                if containsAny(desc, refundWords) || amtCents < 0 { return .refund }
                                return .installment
                            default:
                                if let np = nonPurchaseCommon(desc, includeInstallment: false) { return np }
                                if desc.contains("预借") || desc.contains("取现") { return .transfer }
                                if amtCents < 0 { return .refund }
                                if desc.contains("利息") { return .fee }
                                return .purchase
                            }
                        }()
                        let orig = k + 2 < st.count ? st[k + 2] : ""
                        let country = k + 3 < st.count && cache.matches(st[k + 3], #"^[A-Z]{2}$"#) ? st[k + 3] : ""
                        let origText = country.isEmpty ? orig : "\(orig) \(country)"
                        let (ch, conf, bankApp) = kind == .purchase ? channelFor(desc, kind: kind) : (.unknown, .low, false)
                        let row = makeRow(bank: bank, tail: tail, trans: transDate, post: post, desc: desc, kind: kind,
                                          channel: kind == .purchase ? ch : .unknown, conf: kind == .purchase ? conf : .low,
                                          scene: sceneFor(bank: bank, desc: desc), currency: .cny, supportedCurrency: true,
                                          settleCode: "CNY", signed: amtCents, origText: origText, bankAppHint: bankApp, ordinal: &ordinals)
                        rows.append(row)
                        if amtCents > 0, ["分期", "消费", "取现", "其他"].contains(sec), !desc.contains("利息") {
                            posChargeSum += amtCents
                        }
                        k += 2
                        continue
                    }
                }
            }
            k += 1
        }
        var recon = BillReconciliation(state: .unverified, detail: "未找到汇总公式锚点")
        if let w = win {
            let nc = w.values[3]
            if abs(posChargeSum - nc) <= 2 {
                recon = BillReconciliation(state: .balanced, detail: "对账一致：本期账单金额 ¥\(fmt(nc)) 与正项明细合计相符")
            } else {
                recon = BillReconciliation(state: .mismatch, detail: "对账差额 ¥\(fmt(posChargeSum - nc))（正项合计 ¥\(fmt(posChargeSum)) / 账单 New Charges ¥\(fmt(nc))）")
            }
        }
        let id = statementKey(bank, tailKey: "all", cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: rows, reconciliation: recon, notice: nil)
    }

    // MARK: - CGB

    private static func parseCGB(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank,
                                 mailID: String, msgKey: String, subject: String, received: Date?,
                                 refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        // Formula per (tail, currencyName)
        var formulaCons: [String: Int64] = [:]
        if let hk = st.indices.first(where: { idx in (st[idx] == "卡号 末四位" || st[idx] == "卡号末四位") && idx + 2 < st.count && st[idx + 1].contains("入账") }) {
            var i = hk + 2
            while i < min(st.count, hk + 30) {
                if isFourDigits(st[i], cache: cache), ["人民币", "美元", "港币"].contains(st[i + 1]), st[i + 3] == "=" || st[i + 3] == "＝" {
                    break
                }
                i += 1
            }
            while i + 14 < st.count, isFourDigits(st[i], cache: cache), ["人民币", "美元", "港币"].contains(st[i + 1]),
                  st[i + 3] == "=" || st[i + 3] == "＝" {
                let offsets = [2, 4, 6, 8, 10, 12, 14]
                let vals = offsets.compactMap { BillMoneyParse.cents(st[i + $0]) }
                guard vals.count == 7 else { break }
                let curBal = vals[0], prevBal = vals[1], pay = vals[2], cons = vals[3], adj = vals[4], ci = vals[5], cashI = vals[6]
                if abs((prevBal - pay + cons - adj + ci + cashI) - curBal) <= 2 {
                    formulaCons["\(st[i])|\(st[i + 1])"] = cons
                }
                i += 15
            }
        }

        let datePat = #"^20\d\d/\d{2}/\d{2}$"#
        var curTail = ""
        var rows: [BillParsedRow] = []
        var ordinals: [String: Int] = [:]
        var k = 0
        while k < st.count {
            let t = st[k]
            if let m = cache.firstMatch(t, #"^卡号[：:]\s*\d{4}\*+(\d{4})$"#), let r = Range(m.range(at: 1), in: t) {
                curTail = String(t[r])
                k += 1
                continue
            }
            if !curTail.isEmpty, cache.matches(t, datePat), k + 6 < st.count, cache.matches(st[k + 1], datePat),
               st[k + 2].hasPrefix("("), let tag = cache.group(st[k + 2], #"^\(([^)]+)\)"#),
               let signed = BillMoneyParse.cents(st[k + 3]), let d1 = BillDates.fullDate(t, cache: cache),
               let d2 = BillDates.fullDate(st[k + 1], cache: cache) {
                let curName = st[k + 4]
                let code = BillMoneyParse.currencyCode(curName)
                let (cur, supported) = BillMoneyParse.spendCurrency(code.isEmpty ? curName : code)
                let kind: BillTxnKind = {
                    switch tag {
                    case "消费": return signed < 0 ? .refund : .purchase
                    case "退款", "退货": return .refund
                    case "还款": return .repayment
                    case "赠送": return .cashback
                    case "分期": return .installment
                    case "转账": return .transfer
                    default: return nonPurchaseCommon(st[k + 2]) ?? (signed < 0 ? .refund : .other)
                    }
                }()
                let desc = st[k + 2]
                let (ch, conf, bankApp) = kind == .purchase ? channelFor(desc, kind: kind) : (.unknown, .low, false)
                rows.append(makeRow(bank: bank, tail: curTail, trans: d1, post: d2, desc: desc, kind: kind,
                                    channel: kind == .purchase ? ch : .unknown, conf: kind == .purchase ? conf : .low,
                                    scene: sceneFor(bank: bank, desc: desc), currency: cur, supportedCurrency: supported,
                                    settleCode: curName, signed: signed, origText: st[k + 5], bankAppHint: bankApp, ordinal: &ordinals))
                k += 7
                continue
            }
            k += 1
        }

        var recon = BillReconciliation(state: .unverified, detail: "未找到按卡汇总公式")
        if !formulaCons.isEmpty {
            var bad: [String] = []
            var checked = 0
            for (key, cons) in formulaCons.sorted(by: { $0.key < $1.key }) where key.hasSuffix("|人民币") {
                let tail = String(key.prefix(4))
                checked += 1
                let sum = rows.filter { $0.cardLast4 == tail && $0.settleCurrencyCode == "人民币" && $0.signedAmountCents > 0 && ["purchase", "installment", "transfer"].contains($0.kind.rawValue) && (key == "\(tail)|人民币") }
                    .reduce(0) { $0 + $1.signedAmountCents }
                // Official "本期消费金额" = (消费) + (分期) + (转账) positive rows; match by original tags rather than kind labels
                let byTags = rows.filter { r in
                    guard r.cardLast4 == tail, r.settleCurrencyCode == "人民币", r.signedAmountCents > 0 else { return false }
                    return r.kind == .purchase || r.kind == .installment || (r.kind == .transfer && r.rawDescription.contains("(转账)"))
                }.reduce(0) { $0 + $1.signedAmountCents }
                _ = sum
                if abs(byTags - cons) > 2 {
                    bad.append("尾号 \(tail) 差 ¥\(fmt(byTags - cons))")
                }
            }
            if checked > 0 && bad.isEmpty {
                recon = BillReconciliation(state: .balanced, detail: "对账一致：各卡本期消费金额与账单公式全部相符")
            } else if checked > 0 {
                recon = BillReconciliation(state: .mismatch, detail: "对账差异：" + bad.joined(separator: "、"))
            }
        }
        let tails = Array(Set(rows.map(\.cardLast4).filter { !$0.isEmpty })).sorted()
        let id = statementKey(bank, tailKey: tails.joined(separator: ","), cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: rows, reconciliation: recon, notice: nil)
    }

    // MARK: - ICBC

    private static func parseICBC(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank, mimeHasPDF: Bool,
                                  mailID: String, msgKey: String, subject: String, received: Date?,
                                  refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        var rows: [BillParsedRow] = []
        var ordinals: [String: Int] = [:]
        for tb in doc.tables {
            for r in tb where r.count >= 7 {
                guard isFourDigits(r[0], cache: cache), let d1 = BillDates.fullDate(r[1], cache: cache),
                      let d2 = BillDates.fullDate(r[2], cache: cache) else { continue }
                let ttype = r[3]
                let desc = r[4]
                let settleTok = r[6]
                let code = BillMoneyParse.currencyCode(settleTok)
                let (cur, supported) = BillMoneyParse.spendCurrency(code)
                let isOut = settleTok.contains("(支出)")
                let isIn = settleTok.contains("(存入)")
                guard isOut || isIn, let absAmt = BillMoneyParse.cents(settleTok) else { continue }
                let signed = isOut ? abs(absAmt) : -abs(absAmt)
                let kind: BillTxnKind = {
                    switch ttype {
                    case "退款", "退货": return .refund
                    case "转账", "网转": return .transfer
                    case "银联入账": return .repayment
                    case "消费", "跨行消费": return signed < 0 ? .refund : .purchase
                    default:
                        if ttype.contains("分期") { return .installment }
                        if ttype.contains("年费") || ttype.contains("利息") || ttype.contains("费用") || ttype.contains("减免") { return .fee }
                        if let np = nonPurchaseCommon(desc) { return np }
                        return signed < 0 ? .other : .purchase
                    }
                }()
                let fullDesc = "\(ttype) \(desc)"
                let (ch, conf, bankApp) = kind == .purchase ? channelFor(desc, kind: kind) : (.unknown, .low, false)
                rows.append(makeRow(bank: bank, tail: r[0], trans: d1, post: d2, desc: desc, kind: kind,
                                    channel: kind == .purchase ? ch : .unknown, conf: kind == .purchase ? conf : .low,
                                    scene: sceneFor(bank: bank, desc: fullDesc), currency: cur, supportedCurrency: supported,
                                    settleCode: code, signed: signed, origText: r[5], bankAppHint: bankApp, ordinal: &ordinals))
            }
        }
        var recon = BillReconciliation(state: .unverified, detail: "未找到交易汇总锚点")
        if let h = st.firstIndex(where: { $0.replacingOccurrences(of: " ", with: "") == "---人民币(本位币)---" || $0 == "---人民币(本位币)---" }) {
            var vals: [Int64] = []
            for j in (h + 1)..<min(st.count, h + 60) where st[j] == "合计" {
                vals = []
                for k in (j + 1)..<min(st.count, j + 12) {
                    if let v = BillMoneyParse.cents(st[k]), st[k].contains("RMB") || st[k].contains("CNY") {
                        vals.append(v)
                        if vals.count == 4 { break }
                    }
                }
                break
            }
            if vals.count == 4 {
                let inc = vals[1], spd = vals[2]
                let posSum = rows.filter { $0.settleCurrencyCode == "RMB" || $0.settleCurrencyCode == "CNY" }.filter { $0.signedAmountCents > 0 }.reduce(0) { $0 + $1.signedAmountCents }
                let negSum = rows.filter { $0.settleCurrencyCode == "RMB" || $0.settleCurrencyCode == "CNY" }.filter { $0.signedAmountCents < 0 }.reduce(0) { $0 - $1.signedAmountCents }
                if abs(posSum - spd) <= 2 && abs(negSum - inc) <= 2 {
                    recon = BillReconciliation(state: .balanced, detail: "对账一致：支出 ¥\(fmt(posSum))、收入 ¥\(fmt(negSum)) 均与交易汇总相符")
                } else {
                    recon = BillReconciliation(state: .mismatch, detail: "对账差异：支出差 ¥\(fmt(posSum - spd))、收入差 ¥\(fmt(negSum - inc))")
                }
            }
        }
        let tails = Array(Set(rows.map(\.cardLast4))).sorted()
        let notice: String? = rows.isEmpty ? (mimeHasPDF ? "本期为 PDF 附件补发账单，暂不支持自动导入 PDF" : "未解析到逐笔明细行") : nil
        if rows.isEmpty {
            recon = BillReconciliation(state: .noDetail, detail: mimeHasPDF ? "PDF 附件账单暂不支持自动解析，已跳过" : "邮件内无内嵌逐笔明细，已跳过")
        }
        let id = statementKey(bank, tailKey: tails.joined(separator: ","), cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: rows, reconciliation: recon, notice: notice)
    }

    // MARK: - CCB

    private static func parseCCB(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank,
                                 mailID: String, msgKey: String, subject: String, received: Date?,
                                 refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        var rows: [BillParsedRow] = []
        var ordinals: [String: Int] = [:]
        for tb in doc.tables {
            for r in tb where r.count >= 8 {
                guard let d1 = BillDates.fullDate(r[0], cache: cache), let d2 = BillDates.fullDate(r[1], cache: cache),
                      isFourDigits(r[2], cache: cache) else { continue }
                let desc = r[3]
                let curCode = BillMoneyParse.currencyCode(r[6].isEmpty ? r[4] : r[6])
                let (cur, supported) = BillMoneyParse.spendCurrency(curCode)
                guard let signed = BillMoneyParse.cents(r[7].isEmpty ? r[5] : r[7]) else { continue }
                let kind = nonPurchaseCommon(desc) ?? (signed < 0 ? .refund : .purchase)
                let (ch, conf, bankApp) = kind == .purchase ? channelFor(desc, kind: kind) : (.unknown, .low, false)
                rows.append(makeRow(bank: bank, tail: r[2], trans: d1, post: d2, desc: desc, kind: kind,
                                    channel: kind == .purchase ? ch : .unknown, conf: kind == .purchase ? conf : .low,
                                    scene: sceneFor(bank: bank, desc: desc), currency: cur, supportedCurrency: supported,
                                    settleCode: curCode, signed: signed, origText: "\(r[4]) \(r[5])", bankAppHint: bankApp, ordinal: &ordinals))
            }
        }
        var recon = BillReconciliation(state: .unverified, detail: "未找到账务汇总锚点")
        if let idx = st.prefix(60).firstIndex(where: { $0.contains("消费/取现") }) {
            if let rIdx = ((idx + 1)..<min(st.count, idx + 25)).first(where: { st[$0].contains("人民币") }) {
                var vals: [Int64] = []
                for j in (rIdx + 1)..<min(st.count, rIdx + 20) {
                    if let v = BillMoneyParse.cents(st[j]) {
                        vals.append(v)
                        if vals.count == 4 { break }
                    }
                }
                if vals.count == 4 {
                    let prev = vals[0], newSpend = vals[1], payCredit = vals[2], newBal = vals[3]
                    if abs((prev + newSpend - payCredit) - newBal) <= 2 {
                        let posSum = rows.filter { $0.settleCurrencyCode == "CNY" && $0.signedAmountCents > 0 }.reduce(0) { $0 + $1.signedAmountCents }
                        let negSum = rows.filter { $0.settleCurrencyCode == "CNY" && $0.signedAmountCents < 0 }.reduce(0) { $0 - $1.signedAmountCents }
                        if abs(posSum - newSpend) <= 2 && abs(negSum - payCredit) <= 2 {
                            recon = BillReconciliation(state: .balanced, detail: "对账一致：正项 ¥\(fmt(posSum))、负项 ¥\(fmt(negSum)) 均与账单汇总相符")
                        } else {
                            recon = BillReconciliation(state: .mismatch, detail: "对账差异：正项差 ¥\(fmt(posSum - newSpend))、负项差 ¥\(fmt(negSum - payCredit))")
                        }
                    }
                }
            }
        }
        let tails = Array(Set(rows.map(\.cardLast4))).sorted()
        let id = statementKey(bank, tailKey: "all", cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
        _ = tails
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: rows, reconciliation: recon, notice: nil)
    }

    // MARK: - Ping An

    private static func parsePAB(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank,
                                 mailID: String, msgKey: String, subject: String, received: Date?,
                                 refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        guard let s0 = st.firstIndex(where: { $0.contains("人民币账户交易明细") }) else {
            let id = statementKey(bank, tailKey: "all", cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
            return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                                 cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                                 cycleStart: refDate.start, cycleEnd: refDate.end, rows: [],
                                 reconciliation: BillReconciliation(state: .noDetail, detail: "本期邮件未内嵌逐笔明细（仅提供「查看交易明细」链接），已跳过"),
                                 notice: "该期平安邮件没有内嵌逐笔明细，需到口袋银行 App 核对")
        }
        var end0 = st.count
        for k in (s0 + 1)..<st.count where st[k].contains("消费者权益保护") || st[k].contains("美元账户交易明细") {
            end0 = k
            break
        }
        var curTail = ""
        var rows: [BillParsedRow] = []
        var ordinals: [String: Int] = [:]
        var k = s0
        while k < end0 {
            let t = st[k]
            if t.contains("卡"), let m = cache.firstMatch(t, #"（(\d{4})）"#), let r = Range(m.range(at: 1), in: t) {
                curTail = String(t[r])
                k += 1
                continue
            }
            if BillDates.fullDate(t, cache: cache) != nil, k + 3 < end0, BillDates.fullDate(st[k + 1], cache: cache) != nil,
               st[k + 3].hasPrefix("¥"), let signed = BillMoneyParse.cents(st[k + 3]),
               let d1 = BillDates.fullDate(t, cache: cache), let d2 = BillDates.fullDate(st[k + 1], cache: cache) {
                let desc = st[k + 2]
                let kind = nonPurchaseCommon(desc) ?? (signed < 0 ? .refund : .purchase)
                let (ch, conf, bankApp) = kind == .purchase ? channelFor(desc, kind: kind) : (.unknown, .low, false)
                rows.append(makeRow(bank: bank, tail: curTail, trans: d1, post: d2, desc: desc, kind: kind,
                                    channel: kind == .purchase ? ch : .unknown, conf: kind == .purchase ? conf : .low,
                                    scene: sceneFor(bank: bank, desc: desc), currency: .cny, supportedCurrency: true,
                                    settleCode: "CNY", signed: signed, origText: st[k + 3], bankAppHint: bankApp, ordinal: &ordinals))
                k += 4
                continue
            }
            k += 1
        }
        var recon = BillReconciliation(state: .unverified, detail: "未找到汇总公式锚点")
        if let w = findSixYuanWindow(st, cache: cache) {
            let nb = w.values[0], preS = w.values[1]
            let net = rows.reduce(0) { $0 + $1.signedAmountCents }
            if abs(net - (nb - preS)) <= 2 {
                recon = BillReconciliation(state: .balanced, detail: "对账一致：\(rows.count) 行明细净额 ¥\(fmt(net)) 与账户变动一致")
            } else {
                recon = BillReconciliation(state: .mismatch, detail: "对账差额 ¥\(fmt(net - (nb - preS)))（明细净额 ¥\(fmt(net)) / 账单变动 ¥\(fmt(nb - preS))）")
            }
        }
        let tails = Array(Set(rows.map(\.cardLast4).filter { !$0.isEmpty })).sorted()
        let id = statementKey(bank, tailKey: tails.joined(separator: ","), cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: rows, reconciliation: recon,
                             notice: curTail.isEmpty ? "部分交易未能识别所属卡段，请手动选择卡" : nil)
    }

    // MARK: - CITIC summary only

    private static func parseCITIC(doc: BillHTMLTables, st: [String], cache: BillRegexCache, bank: BillBank,
                                   mailID: String, msgKey: String, subject: String, received: Date?,
                                   refDate: (ref: Date, start: Date?, end: Date?, text: String)) -> BillStatement {
        var summaries: [BillCiticRow] = []
        for k in st.indices where st[k].contains("*") && cache.matches(st[k], #"^\d{4}-[0-9*]{4}-[0-9*]{4}-[0-9*]{3,4}$"#) {
            var nums: [Int64] = []
            var code = "CNY"
            var j = k + 1
            while j < min(st.count, k + 14), nums.count < 5 {
                if st[j].contains("*") || st[j] == "前往手机银行官网" { break }
                if code == "CNY", cache.matches(st[j], #"^[A-Z]{3}$"#) { code = st[j]; j += 1; continue }
                if let v = BillMoneyParse.cents(st[j]), st[j].range(of: #"^\s*-?[\d,]+\.\d{2}\s*$"#, options: .regularExpression) != nil {
                    nums.append(v)
                }
                j += 1
            }
            if nums.count == 5 {
                summaries.append(BillCiticRow(maskedCard: st[k], currencyCode: code, previousCents: nums[0],
                                              paymentsCents: nums[1], newChargeCents: nums[2], balanceCents: nums[3], minPaymentCents: nums[4]))
            }
        }
        var totalDue: Int64?
        var minDue: Int64?
        let amountCellPat = #"^\s*(?:CNY|RMB|HKD|USD)?\s*-?\d[\d,]*\.\d{2}\s*$"#
        for (k, t) in st.prefix(60).enumerated() {
            if t == "本期应还款总额", totalDue == nil {
                for j in (k + 1)..<min(st.count, k + 6) {
                    if st[j] == "本期最低还款额" { break }
                    if cache.matches(st[j], amountCellPat), let v = BillMoneyParse.cents(st[j]) { totalDue = v; break }
                }
            }
            if t == "本期最低还款额", minDue == nil {
                for j in (k + 1)..<min(st.count, k + 6) {
                    if cache.matches(st[j], amountCellPat), let v = BillMoneyParse.cents(st[j]) { minDue = v; break }
                }
            }
        }
        let allFormulaOK = !summaries.isEmpty && summaries.allSatisfy(\.formulaValid)
        let cnyBalances = summaries.filter { $0.currencyCode == "CNY" }.map(\.balanceCents).reduce(0, +)
        let totalOK = totalDue.map { $0 == cnyBalances } ?? true
        let recon = BillReconciliation(state: (allFormulaOK && totalOK) ? .balanced : .unverified,
                                       detail: allFormulaOK && totalOK ? "按卡汇总公式自校验一致（仅作毛新增对账参考）" : "汇总公式部分未对齐，请手动核对")
        let id = statementKey(bank, tailKey: "citic", cycleStart: refDate.start, cycleEnd: refDate.end, ref: refDate.ref)
        return makeStatement(id: id, msgKey: msgKey, mailID: mailID, bank: bank, subject: subject, received: received,
                             cycleText: refDate.text, dueText: dueText(st, cache: cache, plain: doc.plainText, ref: refDate.ref),
                             cycleStart: refDate.start, cycleEnd: refDate.end, rows: [], citicRows: summaries,
                             totalDue: totalDue, minDue: minDue, reconciliation: recon,
                             notice: "中信邮件不含逐笔明细：以下仅为各卡毛新增与应还汇总（含分期/费用，未扣退货），免年费笔数请到动卡空间核对。")
    }
}
