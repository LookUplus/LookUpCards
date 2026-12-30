import Foundation

enum BillImportRegression {
    static func gb18030Encoding() -> String.Encoding {
        let cf = CFStringConvertIANACharSetNameToEncoding("GB18030" as CFString)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    static func eml(sender: String, subject: String, bodyHTML: String, transfer: String = "8bit", extraParts: Bool = false, forceBase64: Bool = false) -> Data {
        let htmlData = Data(bodyHTML.utf8)
        var headers = "From: Test Bill <\(sender)>\r\nTo: user@example.invalid\r\nSubject: \(subject)\r\nDate: Sun, 27 Dec 2026 12:00:00 +0800\r\nMessage-ID: <test-\(UUID().uuidString)@example.invalid>\r\nMIME-Version: 1.0\r\n"
        if extraParts {
            let boundary = "BOUNDARYTEST123"
            headers += "Content-Type: multipart/mixed; boundary=\"\(boundary)\"\r\n\r\n"
            let b64 = htmlData.base64EncodedString()
            var chunk = ""
            for i in stride(from: 0, to: b64.count, by: 76) {
                let s = b64.index(b64.startIndex, offsetBy: i)
                let e = b64.index(s, offsetBy: min(76, b64.count - i))
                chunk += b64[s..<e] + "\r\n"
            }
            let pdfB64 = Data("%PDF-1.4 synthetic".utf8).base64EncodedString()
            let mime = "--\(boundary)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(chunk)--\(boundary)\r\nContent-Type: application/pdf; name=\"bill.pdf\"\r\nContent-Disposition: attachment; filename=\"bill.pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\n\(pdfB64)\r\n--\(boundary)--\r\n"
            return Data((headers + mime).utf8)
        }
        if forceBase64 || transfer.lowercased().contains("base64") {
            headers += "Content-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" + htmlData.base64EncodedString() + "\r\n"
            return Data(headers.utf8)
        }
        headers += "Content-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: \(transfer)\r\n\r\n"
        return Data(headers.utf8) + htmlData
    }

    static func rowCells(_ cells: [String]) -> String {
        "<tr>" + cells.map { "<td>\($0)</td>" }.joined() + "</tr>"
    }

    static func buildCIBHTML(amount1: String = "300.50", nb: String = "497.27") -> String {
        "<html><body><table><tr><td>账单日 Statement Date</td><td>2026年12月27日</td></tr>" +
        "<tr><td>到期还款日 Payment Due Date</td><td>2027年01月16日</td></tr>" +
        "<tr><td>本期应缴余额:</td><td>\(nb) 元</td><td>New Balance</td></tr>" +
        "<tr><td>上期账单余额 Previous Balance</td><td>177.27</td></tr></table>" +
        "<table><tr><td>**** 主卡交易(卡号末四位 1234) ****</td></tr></table>" +
        "<table><tr><td>交易日期 Trans Date</td><td>记账日期 Post Date</td><td>交易摘要 Trans Description</td><td>交易地金额 Trans Amount</td><td>人民币金额 Amount(RMB)</td></tr>" +
        rowCells(["2026-12-05", "2026-12-05", "支付宝快捷--示例商户甲", "", amount1]) +
        rowCells(["2026-12-06", "2026-12-06", "月刷月有礼", "", "-0.50"]) +
        rowCells(["2026-12-07", "2026-12-07", "财付通快捷--示例茶店", "", "20.00"]) +
        "</table></body></html>"
    }

    static func buildABCHTML() -> String {
        "<table><tr><td>卡号 Card No</td><td>625998尾号5678</td></tr><tr><td>账单周期 Statement Cycle</td><td>2026/11/29-2026/12/28</td></tr></table>" +
        "<table><tr><td>账务说明</td><td>币种 Curr</td><td>本期应还金额 New Balance</td><td>本期账单金额 New Charge</td></tr>" +
        rowCells(["人民币(CNY)", "20.00", "0.00", "10.00", "0.00", "80.00", "70.00", "0.00"]) + "</table>" +
        "<table><tr><td>交易明细</td><td>交易日期 T Date</td><td>入账日期 P Date</td></tr>" +
        rowCells(["●", "还款"]) +
        rowCells(["261129", "261129", "5678", "转入 示例人", "100.00/CNY", "100.00/CNY"]) +
        rowCells(["●", "消费"]) +
        rowCells(["261201", "261201", "5678", "网上消费 财付通，示例超市", "50.00/CNY", "-50.00/CNY"]) +
        rowCells(["261202", "261202", "5678", "网上消费 多多支付，示例拼单", "30.00/CNY", "-30.00/CNY"]) +
        rowCells(["●", "退货"]) +
        rowCells(["261203", "261203", "5678", "网上消费退货 财付通退款", "10.00/CNY", "10.00/CNY"]) +
        "</table>"
    }

    static func buildCMBHTML() -> String {
        "<table><tr><td>2025/12/26-2026/01/25</td></tr>" +
        rowCells(["¥ 170.00", "¥ 10.00", "¥ 170.00", "¥ 500.00", "¥ 410.00", "¥ 80.00", "¥ 0.00", "¥ 0.00"]) + "</table>" +
        "<table>" + rowCells(["交易日", "记账日", "交易摘要", "人民币金额", "卡号末四位"]) +
        rowCells(["消费"]) +
        rowCells(["1230", "1231", "支付宝-示例商户", "¥ 50.00", "1234", "50.00", "CN"]) +
        rowCells(["0103", "0104", "财付通-示例餐饮", "¥ 30.00", "1234", "30.00", "CN"]) +
        rowCells(["退款"]) +
        rowCells(["0105", "0106", "支付宝-示例退款", "¥ -10.00", "1234", "-10.00", "CN"]) +
        "</table><table><tr><td>★</td><td>上述交易摘要中的商户名称仅供您参考</td></tr></table>"
    }

    static func buildCGBHTML() -> String {
        "<table>" + rowCells(["卡号 末四位", "入账 货币", "本期 账单金额", "=", "上期 账单金额", "-", "上期 还款金额", "+", "本期 消费金额", "-", "本期 调整金额", "+", "消费 利息", "+", "现金 利息"]) +
        rowCells(["4321", "人民币", "120.00", "=", "50.00", "-", "50.00", "+", "120.00", "-", "0.00", "+", "0.00", "+", "0.00"]) + "</table>" +
        "<table><tr><td>卡号：6258********4321</td><td>交易日期</td><td>入账日期</td><td>交易摘要</td></tr>" +
        rowCells(["2026/12/20", "2026/12/21", "(消费)霸王茶姬示例", "20.00", "人民币", "20.00", "人民币"]) +
        rowCells(["2026/12/22", "2026/12/22", "(消费)支付宝-示例超市", "100.00", "人民币", "100.00", "人民币"]) +
        rowCells(["2026/12/23", "2026/12/23", "(还款)示例还款", "-50.00", "人民币", "-50.00", "人民币"]) +
        "</table>"
    }

    static func buildPABHTML() -> String {
        "<table><tr><td>本期账务说明 Transaction Summary</td><td>本期应还金额 New Balance</td><td>上期账单金额 Pre Statement</td><td>循环利息 Cycle Interest</td></tr>" +
        rowCells(["¥ 200.00", "¥ 500.00", "¥ 600.00", "¥ 300.00", "¥ 0.00", "¥ 0.00"]) + "</table>" +
        "<table><tr><td>人民币账户交易明细 RMB Account Transaction Detail</td></tr>" +
        rowCells(["平安银行示例卡（4321）"]) + rowCells(["主卡 Main Card"]) +
        rowCells(["2026-12-10", "2026-12-10", "智能还款", "¥ -600.00"]) +
        rowCells(["2026-12-11", "2026-12-11", "支付宝-示例商店", "¥ 100.00"]) +
        rowCells(["2026-12-12", "2026-12-12", "财付通-示例餐饮", "¥ 200.00"]) +
        "<tr><td>平安银行信用卡中心消费者权益保护提醒您</td></tr></table>"
    }

    static func buildCCBHTML() -> String {
        "<table><tr><td>消费/取现/其它费用 New Spending/Cash advance/Charges</td><td>还款/退货/费用返还 Payment/Credit</td></tr>" +
        rowCells(["人民币 （CNY）", "100.00", "320.00", "140.00", "280.00"]) + "</table>" +
        "<table><tr><td>【交易明细】</td></tr>" + rowCells(["交易日", "银行记账日", "卡号后四位", "交易描述", "交易币/金额", "结算币/金额"]) +
        rowCells(["2026-12-10", "2026-12-10", "1111", "支付宝-示例甲", "CNY", "200.00", "CNY", "200.00"]) +
        rowCells(["2026-12-11", "2026-12-11", "1111", "抖音支付-示例乙", "CNY", "100.00", "CNY", "100.00"]) +
        rowCells(["2026-12-11", "2026-12-11", "1111", "抖音支付-示例丙", "CNY", "20.00", "CNY", "20.00"]) +
        rowCells(["2026-12-12", "2026-12-12", "1111", "抖音支付-示例丙", "CNY", "-20.00", "CNY", "-20.00"]) +
        rowCells(["2026-12-13", "2026-12-13", "1111", "手机银行 按卡转账还款 示例人", "CNY", "-120.00", "CNY", "-120.00"]) +
        "</table>"
    }

    static func buildICBCHTML() -> String {
        "<table><tr><td>本 期 交 易 汇 总</td></tr><tr><td>---人民币(本位币)---</td></tr>" +
        rowCells(["1111", "10.00/RMB", "50.00/RMB", "60.00/RMB", "0.00/RMB"]) +
        rowCells(["合计", "10.00/RMB", "50.00/RMB", "60.00/RMB", "0.00/RMB"]) + "</table>" +
        "<table>" + rowCells(["卡号后四位", "交易日", "记账日", "交易类型", "商户名称/城市", "交易金额/币种", "记账金额/币种"]) +
        rowCells(["1111", "2026-12-05", "2026-12-05", "消费", "拼多多支付-示例商户", "40.00/RMB", "40.00/RMB(支出)"]) +
        rowCells(["1111", "2026-12-06", "2026-12-06", "分期付款到期扣收", "5/24 支付宝-示例分期", "20.00/RMB", "20.00/RMB(支出)"]) +
        rowCells(["1111", "2026-12-07", "2026-12-07", "银联入账", "手机银行", "50.00/RMB", "50.00/RMB(存入)"]) +
        "</table>"
    }

    static func buildCITICHTML() -> String {
        "<table><tr><td>本期应还款总额</td><td>CNY 200.00</td><td>Total Payment</td><td>本期最低还款额</td><td>CNY 10.00</td><td>Min. Payment</td></tr></table>" +
        "<table><tr><td>【卡片账单金额明细】</td><td>卡号</td><td>上期应还款额</td></tr>" +
        rowCells(["6226-89**-****-1234", "CNY", "100.00", "200.00", "300.00", "200.00", "10.00"]) +
        rowCells(["3780-12**-****-456", "CNY", "0.00", "100.00", "100.00", "0.00", "0.00"]) +
        "<tr><td>前往手机银行官网</td></tr></table>"
    }

    static func parseHTMLFixture(_ html: String, sender: String, subject: String) -> BillStatement {
        let data = eml(sender: sender, subject: subject, bodyHTML: html)
        guard let s = BillStatementParser.parse(data: data, mailID: "m1") else {
            preconditionFailure("Expected statement parsed for \(sender)")
        }
        return s
    }

    @MainActor
    static func run(in scratch: URL) async throws {
        try checkMIMEAndHTML()
        checkMonthRangeHelpers()
        let lib = checkBankFixtures()
        try await checkPlannerCommitUndo(library: lib, in: scratch)
    }

    static func checkMonthRangeHelpers() {
        let july = SpendMonth(year: 2026, month: 7)
        precondition(SpendMonth.fromID("2026.07") == july)
        precondition(july.nextMonth.id == "2026.08")
        precondition(SpendMonth.fromID("bad") == nil)
        precondition(!SpendMonth.supported.contains(july))

        let entry = SpendEntry(cardID: nil, amount: 1000, currency: .cny, date: july.date(day: 15), channel: .alipay)
        let ledger = SpendLedger(entries: [entry])
        let months = ledger.monthsForLedger(including: july).map(\.id)
        let julIndex = months.firstIndex(of: "2026.07")
        precondition(julIndex != nil)
        let slice = Array(months[julIndex!..<min(months.count, julIndex! + 5)])
        precondition(slice == ["2026.07", "2026.08", "2026.09", "2026.10", "2026.11"], "Consecutive history months not filled: \(slice)")

        let cib = parseHTMLFixture(buildCIBHTML(), sender: "creditcard@message.cib.com.cn", subject: "兴业银行信用卡2026年12月电子账单")
        let filtered = cib.filteringRows { $0.amountCents > 20_000 }
        precondition(filtered.rows.count == 1 && filtered.id == cib.id && filtered.messageKey == cib.messageKey)
        precondition(cib.rows.count == 3)
    }

    static func checkMIMEAndHTML() throws {
        let boundary = "MIMETEST"
        let inner = "--\(boundary)\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n纯文本摘要\r\n--\(boundary)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n"
        let qpHTML = "<table><tr><td>信用卡&nbsp;账单</td><td>脚本测试</td></tr></table>"
        var qpBytes = [UInt8]()
        for b in Array(qpHTML.utf8) {
            if b == 0x3D { qpBytes += [0x3D, 0x33, 0x44] }
            else if b >= 0x20 && b < 0x7F { qpBytes.append(b) }
            else { qpBytes.append(0x3D); let hex = String(b, radix: 16, uppercase: true); if hex.count == 1 { qpBytes.append(0x30) }; qpBytes += Array(hex.utf8) }
        }
        let qpString = String(bytes: qpBytes, encoding: .ascii)!
        let body = inner + qpString + "\r\n--\(boundary)--\r\n"
        let headers = "From: test@example.invalid\r\nSubject: =?UTF-8?B?\(Data("电子账单".utf8).base64EncodedString())?=\r\nContent-Type: multipart/alternative; boundary=\"\(boundary)\"\r\n\r\n"
        let parsed = BillMIME.parse(emlData: Data((headers + body).utf8))
        precondition(parsed.subject == "电子账单", "RFC2047 subject failed: \(parsed.subject)")
        precondition(parsed.html.contains("信用卡"), "QP html failed")
        precondition(parsed.plain.contains("纯文本摘要"))

        // Script injection and nested table isolation
        let html = "<table><tr><td>外层<script>var x='</td><td>坏值</td>';</script>单元&nbsp;格<table><tr><td>内层</td></tr></table></td></tr></table>"
        let tables = BillHTMLTables(html: html)
        precondition(tables.stream.first(where: { $0.contains("单元") })?.replacingOccurrences(of: " ", with: "") == "外层单元格", "stream got \(tables.stream)")
        precondition(!tables.stream.contains { $0.contains("坏值") })
        precondition(!tables.stream.contains { $0.contains("内层") && $0.count > 4 })

        // Double-encoded GBK (GBK bytes -> Latin-1 chars -> UTF-8 bytes) with declared GBK
        let cibHTML = buildCIBHTML()
        guard let gbData = cibHTML.data(using: gb18030Encoding()) else { preconditionFailure("GB encode") }
        let latinStr = String(gbData.map { Character(Unicode.Scalar($0)) })
        let doubleBytes = Data(latinStr.utf8)
        let head = "From: creditcard@message.cib.com.cn\r\nSubject: 兴业银行信用卡2026年12月电子账单\r\nContent-Type: text/html; charset=\"GBK\"\r\nContent-Transfer-Encoding: binary\r\n\r\n"
        let emlBytes = Data(head.utf8) + doubleBytes
        guard let s = BillStatementParser.parse(data: emlBytes, mailID: "dbl") else { preconditionFailure("Double-encoded CIB failed") }
        precondition(s.reconciliation.balanced && s.rows.count == 3, "Double-encoded CIB rows=\(s.rows.count) recon=\(s.reconciliation)")
        precondition(s.rows.contains { $0.memo.contains("示例商户甲") })
    }

    static func checkBankFixtures() -> Library {
        // CIB balanced + mismatch detection
        let cib = parseHTMLFixture(buildCIBHTML(), sender: "creditcard@message.cib.com.cn", subject: "兴业银行信用卡2026年12月电子账单")
        precondition(cib.reconciliation.balanced && cib.rows.count == 3)
        let cibBad = parseHTMLFixture(buildCIBHTML(amount1: "301.50"), sender: "creditcard@message.cib.com.cn", subject: "兴业银行信用卡2026年12月电子账单")
        precondition(cibBad.reconciliation.state == .mismatch, "CIB mismatch not caught")
        precondition(cib.rows.first { $0.kind == .cashback } != nil)

        // ABC
        let abc = parseHTMLFixture(buildABCHTML(), sender: "ebill@creditcard.abchina.com.cn", subject: "中国农业银行金穗信用卡电子对账单")
        precondition(abc.reconciliation.balanced, "ABC recon \(abc.reconciliation.detail)")
        precondition(abc.rows.filter { $0.kind == .purchase }.count == 2)
        precondition(abc.rows.contains { $0.channel == .pinduoduo && $0.kind == .purchase })
        precondition(abc.rows.contains { $0.kind == .repayment })
        precondition(abc.rows.contains { $0.kind == .refund })

        // CMB cross-year MMDD
        let cmb = parseHTMLFixture(buildCMBHTML(), sender: "ccsvc@message.cmbchina.com", subject: "招商银行信用卡电子账单")
        precondition(cmb.reconciliation.balanced, "CMB recon \(cmb.reconciliation.detail)")
        let cmbPurchases = cmb.rows.filter { $0.kind == .purchase }
        precondition(cmbPurchases.count == 2)
        let years = Set(cmbPurchases.map { BillDates.calendar.component(.year, from: $0.transDate) })
        precondition(years.contains(2025) && years.contains(2026), "CMB cross-year resolution failed: \(years)")

        // CGB tea scene & channels
        let cgb = parseHTMLFixture(buildCGBHTML(), sender: "card@cgbchina.com.cn", subject: "广发信用卡 2026年12月电子账单")
        precondition(cgb.reconciliation.balanced, "CGB recon \(cgb.reconciliation.detail)")
        let teaRow = cgb.rows.first { $0.kind == .purchase && $0.scene == .gfCafe }
        precondition(teaRow != nil && teaRow?.channel == .unknown)

        // PAB segment tail
        let pab = parseHTMLFixture(buildPABHTML(), sender: "creditcard@service.pingan.com", subject: "平安信用卡电子账单")
        precondition(pab.reconciliation.balanced, "PAB recon \(pab.reconciliation.detail)")
        precondition(pab.rows.filter { $0.kind == .purchase }.allSatisfy { $0.cardLast4 == "4321" })

        // CCB refund pairing
        let ccb = parseHTMLFixture(buildCCBHTML(), sender: "creditcard@vip.ccb.com", subject: "中国建设银行信用卡电子账单")
        precondition(ccb.reconciliation.balanced, "CCB recon \(ccb.reconciliation.detail)")

        // ICBC types and pinduoduo alias
        let icbc = parseHTMLFixture(buildICBCHTML(), sender: "ebank@icbc.com.cn", subject: "中国工商银行客户对账单")
        precondition(icbc.reconciliation.balanced, "ICBC recon \(icbc.reconciliation.detail)")
        precondition(icbc.rows.contains { $0.channel == .pinduoduo && $0.kind == .purchase })
        precondition(icbc.rows.contains { $0.kind == .installment })

        // CITIC summary + AMEX wildcard tail matching
        let citic = parseHTMLFixture(buildCITICHTML(), sender: "creditcard@bill.citiccard.com", subject: "中信银行信用卡电子账单")
        precondition(citic.reconciliation.balanced && citic.citicRows.count == 2)
        precondition(citic.citicTotalDueCents == 20_000 && citic.citicMinDueCents == 1_000, "CITIC totals: \(String(describing: citic.citicTotalDueCents)) / \(String(describing: citic.citicMinDueCents))")
        let citicCard1 = Card(name: "测试卡甲", bank: "中信银行", lastFour: "1234")
        let citicCardAMEX = Card(name: "测试AMEX", bank: "中信银行", lastFour: "7456")
        var lib = Library(cards: [citicCard1, citicCardAMEX])
        precondition(BillImportPlanner.citicSummaryCard(masked: citic.citicRows[1].maskedCard, code: "CNY", library: lib)?.id == citicCardAMEX.id)
        precondition(BillImportPlanner.buildCandidates(statements: [citic], library: lib).isEmpty)

        // Ignored banks must not be detected
        precondition(BillBank.detect(sender: "card@bocomcc.com", subject: "交通银行个人信用卡2026年12月电子账单") == nil)
        precondition(BillBank.detect(sender: "ebill@eb.spdb.com.cn", subject: "浦发银行-信用卡电子账单") == nil)
        precondition(BillBank.detect(sender: "hsbc@notification.hsbc.com.hk", subject: "月结单") == nil)
        precondition(BillBank.detect(sender: "ccsvc@message.cmbchina.com", subject: "每日信用管家") == nil)

        // Planner matching, duplicate protections, refund pairing & channel override learning
        let ccbCard1 = Card(name: "建行卡一", bank: "建设银行", lastFour: "1111")
        let debitSameTail = Card(name: "同名尾号储蓄卡", bank: "建设银行", lastFour: "1111")
        var cards = lib.cards + [ccbCard1]
        var debit = debitSameTail
        debit.type = .debit
        cards.append(debit)
        lib.cards = cards

        let candidates = BillImportPlanner.buildCandidates(statements: [ccb], library: lib)
        precondition(candidates.allSatisfy { $0.cardID == ccbCard1.id })
        let paired = candidates.filter { $0.pairedRefundText != nil }
        precondition(paired.count == 1 && paired.allSatisfy { !$0.selected })
        let normalPicks = candidates.filter { $0.row.kind == .purchase && $0.pairedRefundText == nil }
        precondition(normalPicks.allSatisfy { $0.selected })

        // Add pre-existing manual entry on same day/amount/channel -> similarExisting default unselect
        var libWithExisting = lib
        let dupDate = SpendMonth.calendar.startOfDay(for: candidates.first(where: { $0.pairedRefundText == nil })!.row.transDate)
        libWithExisting.spending = SpendLedger(entries: [SpendEntry(cardID: ccbCard1.id, amount: 20000, currency: .cny, date: dupDate, channel: .alipay)])
        let c2 = BillImportPlanner.buildCandidates(statements: [ccb], library: libWithExisting)
        precondition(c2.contains { $0.similarExistingText != nil && !$0.selected })
        return lib
    }

    @MainActor
    static func checkPlannerCommitUndo(library: Library, in scratch: URL) async throws {
        let suite = "test.billimport.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("UserDefaults suite") }
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        var lib = library
        let cibCard = Card(name: "测试兴业卡", bank: "兴业银行", network: "银联", lastFour: "1234")
        lib.cards.append(cibCard)
        let month = SpendMonth(year: 2026, month: 12)
        var rule = BenefitSpendingRule(period: .monthly, starts: month.interval.start, ends: month.interval.start, channels: [.alipay],
                                       amount: 100_000, points: 500, reward: "测试奖励", progressKey: "test-bill-goal")
        rule.minimumPurchase = nil
        let benefit = Benefit(cardID: cibCard.id, title: "测试月度支付宝目标", spendingRule: rule)
        lib.benefits.append(benefit)

        let key = "test-bill-goal/\(month.id)"
        let originalCP = SpendCheckpoint(through: month.date(day: 5), values: ["amount": 99_999, "points": 77])
        var initialLedger = SpendLedger()
        initialLedger.setCheckpoint(originalCP, for: key)
        lib.spending = initialLedger

        let cibStatement = parseHTMLFixture(buildCIBHTML(), sender: "creditcard@message.cib.com.cn", subject: "兴业银行信用卡2026年12月电子账单")
        let candidates = BillImportPlanner.buildCandidates(statements: [cibStatement], library: lib)
        let planOn = BillImportPlanner.makePlan(library: lib, candidates: candidates, statements: [cibStatement],
                                                resetMonthlyManual: true, resetCrossPeriodManual: false)
        precondition(planOn.touchedCheckpointKeys.contains(key), "Expected monthly checkpoint touched")
        precondition(planOn.afterCheckpoints[key]?.values == ["points": 77], "Manual points field not preserved: \(String(describing: planOn.afterCheckpoints[key]))")
        precondition(planOn.goalDeltas.contains { $0.title.contains("测试月度支付宝目标") && $0.clearedManual })

        let planOff = BillImportPlanner.makePlan(library: lib, candidates: candidates, statements: [cibStatement],
                                                 resetMonthlyManual: false, resetCrossPeriodManual: false)
        precondition(planOff.touchedCheckpointKeys.isEmpty && planOff.afterCheckpoints.isEmpty)

        // Commit to isolated temp library file
        let file = scratch.appendingPathComponent("bill-import-\(UUID().uuidString).json")
        let store = CardLibrary(file: file)
        try store.commit(lib)
        let originalEntriesCount = store.data.spending?.entries.count ?? 0

        let r1 = try BillImportPlanner.commit(library: store, candidates: candidates, statements: [cibStatement],
                                              resetMonthlyManual: true, resetCrossPeriodManual: false, defaults: defaults)
        precondition(r1.added == 2, "Expected 2 default purchase rows, got \(r1.added)")
        precondition(store.data.spending?.entries.count == originalEntriesCount + r1.added)
        precondition(store.data.spending?.manualProgress?[key]?.values == ["points": 77])
        let diskReload = CardLibrary(file: file).data
        precondition(diskReload.spending?.entries.count == store.data.spending?.entries.count)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        precondition((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // SyncDocument strips receiptFingerprint on wire and restores locally
        let syncDoc = try SyncDocument(library: store.data)
        try syncDoc.validate()
        let wire = String(data: try JSONEncoder().encode(syncDoc), encoding: .utf8) ?? ""
        precondition(!wire.contains("\"receiptFingerprint\""), "receiptFingerprint leaked to NAS wire")
        let round = try syncDoc.applying(to: store.data)
        precondition(round.spending?.entries == store.data.spending?.entries, "Fingerprint not restored on merge")

        // Idempotency: committing the same selection twice does not duplicate rows (alreadyImported blocks selection on rebuilt candidates)
        let rebuiltAfter = BillImportPlanner.buildCandidates(statements: [cibStatement], library: store.data, defaults: defaults)
        precondition(rebuiltAfter.filter { $0.selected }.isEmpty, "Already imported rows should not default-select again")

        // Optimistic undo protection: modify checkpoint after import, undo must preserve user's new edit
        try store.updateSpending { ledger in
            ledger.setCheckpoint(SpendCheckpoint(through: month.date(day: 8), values: ["amount": 1_234_00, "points": 88]), for: key)
        }
        let u1 = try BillImportPlanner.undo(library: store, defaults: defaults)
        precondition(u1.removed == r1.added, "Undo did not remove imported entries")
        precondition(u1.skippedCheckpoints == 1, "Expected skipped checkpoint due to concurrent edit, got \(u1.skippedCheckpoints)")
        precondition(store.data.spending?.manualProgress?[key]?.values["points"] == 88, "User's post-import edit was overwritten by undo!")
        precondition(BillImportPlanner.loadUndo(defaults: defaults) == nil)

        // Clean commit -> clean undo restores exact original checkpoint
        let freshCandidates = BillImportPlanner.buildCandidates(statements: [cibStatement], library: store.data, defaults: defaults)
        // Reset checkpoint to originalCP to test clean restore
        try store.updateSpending { $0.setCheckpoint(originalCP, for: key) }
        let r2 = try BillImportPlanner.commit(library: store, candidates: freshCandidates, statements: [cibStatement],
                                              resetMonthlyManual: true, resetCrossPeriodManual: false, defaults: defaults)
        precondition(r2.skippedCheckpoints == 0)
        let u2 = try BillImportPlanner.undo(library: store, defaults: defaults)
        precondition(u2.skippedCheckpoints == 0)
        precondition(store.data.spending?.manualProgress?[key] == originalCP, "Clean undo did not restore original checkpoint")
        precondition(store.data.spending?.entries.count == originalEntriesCount)
        _ = freshCandidates
    }
}
