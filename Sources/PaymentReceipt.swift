import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

struct PaymentReceipt: Sendable {
    var amount: Int64?
    var orderAmount: Int64?
    var currency = SpendCurrency.cny
    var channel = SpendChannel.unknown
    var date: Date?
    var lastFour: String?
    var merchant = ""
    var confirmed = false
    var rejected = false
    var fingerprint: String?
    private var alternateFingerprints = Set<String>()

    static let maxImageBytes = 8 * 1024 * 1024

    func matchesFingerprint(_ saved: String?) -> Bool {
        guard let saved else { return false }
        return saved == fingerprint || alternateFingerprints.contains(saved)
    }

    func cardID(in cards: [Card]) -> UUID? {
        guard let lastFour else { return nil }
        return Self.unique(cards.filter { $0.lastFour == lastFour }.map(\.id))
    }

    static func scan(_ data: Data) throws -> Self {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !data.isEmpty, data.count <= maxImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier), [.png, .jpeg, .heic, .heif].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 24_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3000
              ] as CFDictionary)
        else { throw Problem.image }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        var receipt = parse(ocrLines(request.results ?? []))
        let imageFingerprint = digest(data)
        if receipt.fingerprint == nil { receipt.fingerprint = imageFingerprint }
        else { receipt.alternateFingerprints.insert(imageFingerprint) }
        return receipt
    }

    private static func ocrLines(_ observations: [VNRecognizedTextObservation]) -> [String] {
        var rows: [[VNRecognizedTextObservation]] = []
        for observation in observations.sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
            if let anchor = rows.last?.first {
                let first = anchor.boundingBox
                let next = observation.boundingBox
                if abs(first.midY - next.midY) <= min(first.height, next.height) * 0.45 {
                    rows[rows.count - 1].append(observation)
                    continue
                }
            }
            rows.append([observation])
        }
        // Group receipt labels with their values, keeping sidebars and overlays apart.
        return rows.flatMap { fragments -> [String] in
            var lines: [String] = []
            var rightEdge: CGFloat?
            for fragment in fragments.sorted(by: { $0.boundingBox.minX < $1.boundingBox.minX }) {
                guard let text = fragment.topCandidates(1).first?.string else { continue }
                if let rightEdge, fragment.boundingBox.minX - rightEdge < 0.16 {
                    lines[lines.count - 1] += " " + text
                } else {
                    lines.append(text)
                }
                rightEdge = fragment.boundingBox.maxX
            }
            return lines
        }
    }

    static func parse(_ lines: [String]) -> Self {
        let rows = lines.map { $0.folding(options: .widthInsensitive, locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let compact = rows.map { $0.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression) }
        let text = compact.joined(separator: "\n")
        var receipt = Self()
        receipt.confirmed = matches(in: text, #"支付成功|付款成功|交易成功|支付完成|付款完成|交易完成|交易状态[：:]?成功"#).first != nil
        receipt.rejected = matches(in: text, #"支付失败|付款失败|交易失败|等待付款|等待支付|待支付|支付处理中|交易关闭|已全额退款|已退款|退款成功|还款成功|转账成功"#).first != nil
        receipt.currency = matches(in: text, #"(?i)HK\$|HKD|港元|港币|港幣"#).isEmpty ? .cny : .hkd
        receipt.channel = paymentChannel(in: compact)
        let net = labeledAmounts(in: compact, #"实际付款金额|实际支付金额|合计实付|实际付款|实际支付|实付金额|实付款|实付|扣款金额"#)
        let paid = net.isEmpty ? labeledAmounts(in: compact, #"付款金额|支付金额|交易金额"#) : net
        if !paid.isEmpty {
            receipt.amount = unique(paid)
        } else if receipt.confirmed && !receipt.rejected {
            receipt.amount = displayedAmount(in: compact, channel: receipt.channel)
        }
        if let order = unique(labeledAmounts(in: compact, #"订单金额|原订单金额|商品金额|优惠前金额|券前金额"#)),
           let amount = receipt.amount, order > amount {
            receipt.orderAmount = order
        }
        let paymentMethod = compact.enumerated().flatMap { index, row -> [String] in
            guard row.contains("尾号") || row.contains("信用卡") || row.contains("付款方式") || row.contains("支付方式") else { return [] }
            // Restrict unlabelled card digits to parentheses next to a card or payment method.
            let next = compact.indices.contains(index + 1) ? compact[index + 1] : ""
            return matches(in: row, #"尾号[：:(（*＊]*([0-9]{4})(?![0-9])"#)
                + matches(in: row + (row.hasSuffix("方式") || row.hasSuffix("方式:") ? next : ""), #"[(（*＊]([0-9]{4})[)）]?$"#)
        }
        receipt.lastFour = unique(paymentMethod)
        receipt.date = paymentDate(in: rows, confirmed: receipt.confirmed)
        let name = fieldValues(in: rows, #"收款方|商户名称|收款商户|商家名称"#).first
            ?? fieldValues(in: rows, #"商品名称|商品(?!金额)|交易说明"#).first
            ?? fieldValues(in: rows, #"商户全称"#).first
        if let name { receipt.merchant = String(name.prefix(80)) }
        if let number = transactionNumber(in: compact) {
            receipt.fingerprint = digest(Data("payment:\(number.full)".utf8))
            if number.full != number.firstLine {
                receipt.alternateFingerprints.insert(digest(Data("payment:\(number.firstLine)".utf8)))
            }
        }
        return receipt
    }

    private static func paymentChannel(in rows: [String]) -> SpendChannel {
        let channels: [(SpendChannel, String)] = [
            (.wechat, #"微信支付|微信账单|财付通|財付通|WeChatPay|Tenpay"#),
            (.alipay, #"支付宝|支付寶|Alipay"#),
            (.unionPay, #"云闪付|银联二维码"#), (.applePay, #"ApplePay"#),
            (.jd, #"京东支付"#), (.meituan, #"美团支付"#), (.douyin, #"抖音支付"#),
            (.pinduoduo, #"多多支付"#), (.cheng, #"程支付"#)
        ]
        let routing = fieldValues(in: rows, #"支付渠道|付款渠道|支付平台|付款平台|支付方式|付款方式"#)
        let acquirer = fieldValues(in: rows, #"收单机构|支付机构|收单服务商"#)
        let context = rows.filter { $0.range(of: #"^(?:商户|商品|收款方|扣款账户|交易说明)"#, options: .regularExpression) == nil }
        for group in [routing, acquirer, context] {
            let text = group.joined(separator: "\n")
            if text.contains("QQ钱包") { return .unknown }
            let detected = channels.compactMap { channel, pattern in
                matches(in: text, "(?i)" + pattern).isEmpty ? nil : channel
            }
            if !detected.isEmpty { return unique(detected) ?? .unknown }
        }
        return .unknown
    }

    private static func paymentDate(in rows: [String], confirmed: Bool) -> Date? {
        let labels = #"(?:支付|付款|交易)(?:成功|完成)?(?:时间|日期)"#
        let datePattern = #"^(20[0-9]{2}[-年/.][0-9]{1,2}[-月/.][0-9]{1,2})(?![0-9])"#
        let values = fieldValues(in: rows, labels)
        if !values.isEmpty {
            return unique(values.flatMap { matches(in: $0, datePattern) }.compactMap(parseDate))
        }
        // Some compact receipts show one standalone timestamp. A labelled order or refund
        // date on the same receipt makes that fallback ambiguous.
        guard confirmed, !rows.contains(where: {
            $0.range(of: #"时间|日期|有效期|到期|截止|退款|下单|创建|入账"#, options: .regularExpression) != nil
        }) else { return nil }
        let timestamp = datePattern + #"(?:日)?(?:[ T]+[0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?)?$"#
        return unique(rows.flatMap { matches(in: $0, timestamp) }.compactMap(parseDate))
    }

    private static func displayedAmount(in rows: [String], channel: SpendChannel) -> Int64? {
        let excluded = ["订单", "商品金额", "优惠", "券前", "立减", "返现", "余额", "手续费", "原价", "额度", "退款", "汇率"]
        let candidates = rows.enumerated().compactMap { index, row -> String? in
            if excluded.contains(where: row.contains) { return nil }
            if index > 0 && excluded.contains(where: rows[index - 1].hasSuffix) { return nil }
            return row
        }
        let debit = candidates.flatMap {
            matches(in: $0, #"^[-−–—﹣]([0-9]+(?:,[0-9]{3})*\.[0-9]{2})(?:元)?$"#)
        }.compactMap(SpendMoney.cents)
        if !debit.isEmpty { return unique(debit) }
        let monetary = candidates.flatMap {
            matches(in: $0, #"(?:[¥￥]|HK\$)([0-9]+(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)(?![0-9.,])"#)
        }.compactMap(SpendMoney.cents)
        if !monetary.isEmpty { return unique(monetary) }
        guard channel == .wechat || channel == .alipay else { return nil }
        let headline = candidates.prefix {
            $0.range(of: #"^(?:当前状态|支付状态|交易状态|支付时间|交易时间|账单详情)"#, options: .regularExpression) == nil
        }
        return unique(headline.flatMap {
            matches(in: $0, #"^([0-9]+(?:,[0-9]{3})*\.[0-9]{2})(?:元)?$"#)
        }.compactMap(SpendMoney.cents))
    }

    private static func labeledAmounts(in rows: [String], _ labels: String) -> [Int64] {
        fieldValues(in: rows, labels).flatMap {
            matches(in: $0, #"^[-−–—﹣]?(?:[¥￥]|HK\$)?([0-9]+(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)(?:元)?$"#)
        }.compactMap(SpendMoney.cents)
    }

    private static func fieldValues(in rows: [String], _ labels: String) -> [String] {
        let field = "^(?:\(labels))\\s*[:：]?\\s*(.*)$"
        return rows.enumerated().compactMap { index, row in
            guard let value = matches(in: row, field).first else { return nil }
            if !value.isEmpty { return value }
            return index + 1 < rows.count ? rows[index + 1] : nil
        }
    }

    private static func transactionNumber(in rows: [String]) -> (full: String, firstLine: String)? {
        let label = #"(?:微信支付单号|支付宝交易号|支付单号|交易单号)"#
        let numbers = rows.enumerated().compactMap { index, row -> String? in
            let inline = matches(in: row, "^\(label)[:：]?([0-9]{14,40})$").first
            if let inline { return inline }
            guard row.range(of: "^\(label)[:：]?$", options: .regularExpression) != nil,
                  index + 1 < rows.count else { return nil }
            return matches(in: rows[index + 1], #"^([0-9]{14,40})$"#).first
        }
        guard let first = unique(numbers) else { return nil }
        if let index = rows.firstIndex(where: { $0.hasSuffix(first) }), index + 1 < rows.count,
           let tail = matches(in: rows[index + 1], #"^([0-9]{1,6})$"#).first, first.count + tail.count <= 40 {
            return (first + tail, first)
        }
        return (first, first)
    }

    private static func unique<T: Hashable>(_ values: [T]) -> T? {
        let candidates = Set(values)
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func matches(in value: String, _ pattern: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { hit in
            let match = hit.range(at: hit.numberOfRanges > 1 ? 1 : 0)
            return Range(match, in: value).map { String(value[$0]) }
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func parseDate(_ text: String) -> Date? {
        let fields = text.split(whereSeparator: { "-/.年月".contains($0) })
        let parts = fields.compactMap { Int($0) }
        guard fields.count == 3, parts.count == 3, (2000...2099).contains(parts[0]),
              (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let calendar = SpendMonth.calendar
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        guard let date = calendar.date(from: components),
              calendar.component(.month, from: date) == parts[1],
              calendar.component(.day, from: date) == parts[2] else { return nil }
        return date
    }

    static func dateValue(_ date: Date) -> String {
        let parts = SpendMonth.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    enum Problem: LocalizedError {
        case image
        var errorDescription: String? { "请选择 8 MB 以内的 PNG、JPEG 或 HEIC 付款截图。" }
    }
}
