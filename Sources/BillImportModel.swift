import CryptoKit
import Foundation

enum BillBank: String, CaseIterable, Codable, Identifiable, Sendable {
    case cib, abc, cmb, cgb, icbc, ccb, pingan, citic

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .cib: "兴业"
        case .abc: "农行"
        case .cmb: "招行"
        case .cgb: "广发"
        case .icbc: "工行"
        case .ccb: "建行"
        case .pingan: "平安"
        case .citic: "中信"
        }
    }

    var brandName: String {
        switch self {
        case .cib: "兴业银行"
        case .abc: "农业银行"
        case .cmb: "招商银行"
        case .cgb: "广发银行"
        case .icbc: "工商银行"
        case .ccb: "建设银行"
        case .pingan: "平安银行"
        case .citic: "中信银行"
        }
    }

    var domains: [String] {
        switch self {
        case .cib: ["message.cib.com.cn"]
        case .abc: ["creditcard.abchina.com.cn"]
        case .cmb: ["message.cmbchina.com"]
        case .cgb: ["cgbchina.com.cn"]
        case .icbc: ["icbc.com.cn"]
        case .ccb: ["vip.ccb.com"]
        case .pingan: ["service.pingan.com"]
        case .citic: ["bill.citiccard.com"]
        }
    }

    var summaryOnly: Bool { self == .citic }

    static func detect(sender: String, subject: String) -> BillBank? {
        let lowerSender = sender.lowercased()
        guard let domainRange = lowerSender.range(of: #"@([a-z0-9.-]+)"#, options: .regularExpression) else { return nil }
        let host = String(lowerSender[domainRange].dropFirst())
        for bank in BillBank.allCases where bank.domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            if bank == .cmb && subject.contains("每日信用管家") { return nil }
            guard subject.contains("账单") else { return nil }
            return bank
        }
        return nil
    }
}

enum BillTxnKind: String, Codable, CaseIterable, Sendable {
    case purchase, refund, repayment, cashback, installment, fee, transfer, other

    var label: String {
        switch self {
        case .purchase: "消费支出"
        case .refund: "退款 / 退货"
        case .repayment: "还款"
        case .cashback: "返现 / 券抵扣"
        case .installment: "分期扣款"
        case .fee: "年费 / 利息 / 费用"
        case .transfer: "转账 / 取现"
        case .other: "其他记账项"
        }
    }
}

enum BillChannelConfidence: String, Codable, Sendable {
    case high, medium, low
}

struct BillReconciliation: Equatable, Sendable {
    enum State: String, Sendable {
        case balanced, mismatch, unverified, noDetail
    }
    let state: State
    let detail: String

    var balanced: Bool { state == .balanced }
}

struct BillParsedRow: Identifiable, Equatable, Sendable {
    let id: String
    let bank: BillBank
    let cardLast4: String
    let transDate: Date
    let postDate: Date?
    let rawDescription: String
    let kind: BillTxnKind
    let channel: SpendChannel
    let channelConfidence: BillChannelConfidence
    let scene: SpendScene
    let currency: SpendCurrency
    let supportedCurrency: Bool
    let settleCurrencyCode: String
    let amountCents: Int64
    let signedAmountCents: Int64
    let origAmountText: String
    let personalPayeeHint: Bool
    let bankAppHint: Bool
    var memo: String
}

struct BillCiticRow: Equatable, Sendable {
    let maskedCard: String
    let currencyCode: String
    let previousCents: Int64
    let paymentsCents: Int64
    let newChargeCents: Int64
    let balanceCents: Int64
    let minPaymentCents: Int64
    var formulaValid: Bool { previousCents - paymentsCents + newChargeCents == balanceCents }
}

struct BillStatement: Identifiable, Equatable, Sendable {
    let id: String
    let messageKey: String
    let mailID: String
    let bank: BillBank
    let subject: String
    let receivedDate: Date?
    let cycleText: String
    let dueText: String?
    let cycleStart: Date?
    let cycleEnd: Date?
    let rows: [BillParsedRow]
    let citicRows: [BillCiticRow]
    let citicTotalDueCents: Int64?
    let citicMinDueCents: Int64?
    let reconciliation: BillReconciliation
    let notice: String?

    var allCardTails: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tail in rows.map(\.cardLast4).filter({ !$0.isEmpty }) + citicRows.compactMap({ row in
            let digits = row.maskedCard.filter { $0.isNumber || $0 == "*" }
            return String(digits.suffix(4))
        }) where seen.insert(tail).inserted {
            result.append(tail)
        }
        return result
    }

    func filteringRows(where predicate: (BillParsedRow) -> Bool) -> BillStatement {
        BillStatement(id: id, messageKey: messageKey, mailID: mailID, bank: bank, subject: subject, receivedDate: receivedDate,
                      cycleText: cycleText, dueText: dueText, cycleStart: cycleStart, cycleEnd: cycleEnd,
                      rows: rows.filter(predicate), citicRows: citicRows, citicTotalDueCents: citicTotalDueCents,
                      citicMinDueCents: citicMinDueCents, reconciliation: reconciliation, notice: notice)
    }
}

struct BillMailItem: Equatable, Sendable, Identifiable {
    let id: String
    let sender: String
    let subject: String
    let dateText: String
    var messageKey: String {
        BillDigest.sha256("mailmeta|" + id + "|" + sender + "|" + subject + "|" + dateText)
    }
}

enum BillDigest {
    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func uuid(fromHex hex: String) -> UUID {
        let chars = Array(hex.filter { $0.isHexDigit }.lowercased())
        var bytes = [UInt8](repeating: 0, count: 16)
        var i = 0
        while i + 1 < chars.count && i / 2 < 16 {
            bytes[i / 2] = UInt8(String(chars[i...i + 1]), radix: 16) ?? 0
            i += 2
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                          bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

enum BillStoreKeys {
    static let channelRules = "billImportChannelRules.v1"
    static let importedMessages = "billImportProcessedMessages.v1"
    static let undoSnapshot = "billImportUndoSnapshot.v1"
    static let folderName = "billMailFolderName.v1"
}
