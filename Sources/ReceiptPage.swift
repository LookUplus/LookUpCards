import Foundation

struct ReceiptPage {
    let root: String
    let cards: [Card]

    private var noCards: String {
        "<p class=notice data-tone=attention>请先在 Mac 的「我的卡片」中添加一张信用卡，再刷新本页。</p>"
    }

    func form(action: String, id: UUID, receipt: PaymentReceipt?, values: [String: String] = [:],
              issue: String? = nil, similar: SpendEntry? = nil) -> String {
        guard !cards.isEmpty else { return noCards }
        let selectedCard = receipt?.cardID(in: cards)
        let amount = values["amount"] ?? receipt?.amount.map(Self.amountText) ?? ""
        let order = values["order"] ?? receipt?.orderAmount.map(Self.amountText) ?? ""
        let card = values["card"] ?? selectedCard?.uuidString ?? ""
        let channel = values["channel"] ?? receipt?.channel.rawValue ?? SpendChannel.unknown.rawValue
        let currency = values["currency"] ?? receipt?.currency.rawValue ?? "cny"
        let suggestedDate = receipt == nil ? Date.now : receipt?.date
        let date = values["date"] ?? suggestedDate.map(PaymentReceipt.dateValue) ?? ""
        let merchant = values["merchant"] ?? receipt?.merchant ?? ""
        let recipient = values["recipient"] ?? ""
        let scene = values["scene"] ?? SpendScene.ordinary.rawValue
        let cardList = [option("", "选择信用卡", card)] + cards.map { record in
            let tail = record.lastFour.isEmpty ? "" : " · \(record.lastFour)"
            let title = "\(record.displayBank) \(record.name)\(tail)"
            return option(record.id.uuidString, title, card)
        }
        let channelList = SpendChannel.allCases.map { option($0.rawValue, $0.rawValue, channel) }
        let currencyList = SpendCurrency.allCases.map { option($0.rawValue, $0.label, currency) }
        let sceneList = SpendScene.allCases.map { option($0.rawValue, $0.rawValue, scene) }
        let feedback: String
        if let issue {
            feedback = "<p class=notice data-tone=attention>\(escape(issue))</p>"
        } else if let receipt {
            let missing = [amount.isEmpty ? "金额" : nil, card.isEmpty ? "信用卡" : nil,
                           channel == SpendChannel.unknown.rawValue ? "支付渠道" : nil,
                           date.isEmpty ? "支付日期" : nil].compactMap { $0 }
            if !receipt.confirmed {
                feedback = "<p class=notice data-tone=attention>请核对这笔交易的付款状态后再保存。</p>"
            } else if !missing.isEmpty {
                feedback = "<p class=notice data-tone=attention>请补填\(missing.joined(separator: "、"))。</p>"
            } else {
                feedback = "<p class=notice>已识别实付金额、卡片和支付渠道。核对后即可保存。</p>"
            }
        } else {
            feedback = ""
        }
        let comparison = similar.map { entry in
            """
            <div class=notice data-tone=attention role=status>
            <strong>可能是同一笔消费</strong><br>\(transactionDescription(entry, includeAmount: true))
            </div>
            """
        } ?? ""
        let confirmation = similar.map {
            "<label class=counts><input type=checkbox name=distinct value=\($0.id.uuidString)>这是另一笔消费</label>"
        } ?? ""
        return """
        \(feedback)
        \(comparison)
        <form method=post action="\(escape(action))">
        <input type=hidden name=id value=\(id.uuidString)>
        <label class=amount>实付金额
        <span class=amountRow><input placeholder="0.00" inputmode=decimal name=amount value="\(escape(amount))" required maxlength=20 autocomplete=off>
        <select name=currency aria-label="币种">\(currencyList.joined())</select></span></label>
        <div class=grid>
        <label class=wide>信用卡<select name=card required>\(cardList.joined())</select></label>
        <label>支付渠道<select name=channel>\(channelList.joined())</select></label>
        <label>支付日期<input name=date type=date value="\(escape(date))" min="\(PaymentReceipt.dateValue(SpendMonth.entryDates.lowerBound))" max="\(PaymentReceipt.dateValue(SpendMonth.entryDates.upperBound))" required></label>
        </div>
        <label>收款对象<input name=recipient value="\(escape(recipient))" placeholder="姓名或自定义标记（可选）" maxlength=100 autocomplete=off></label>
        <details\(!order.isEmpty || !merchant.isEmpty || scene != SpendScene.ordinary.rawValue ? " open" : "")>
        <summary>商户备注、券前金额和场景</summary>
        <div class=grid>
        <label>商户备注<input name=merchant value="\(escape(merchant))" maxlength=100 autocomplete=off></label>
        <label>券前金额<input name=order value="\(escape(order))" inputmode=decimal maxlength=20 autocomplete=off></label>
        <label class=wide>消费场景<select name=scene>\(sceneList.joined())</select></label>
        </div></details>
        <label class=counts><input type=checkbox name=counts value=yes \(values.isEmpty || values["counts"] == "yes" ? "checked" : "")> 计入权益进度</label>
        \(confirmation)
        <button class=primary type=submit>保存消费</button>
        </form>
        """
    }

    func duplicate(_ entry: SpendEntry) -> ReceiptResponse {
        page("这笔消费已记过", body: """
        <section>
        <h2 class=saved-amount>\(SpendMoney.label(entry.amount, entry.currency))</h2>
        <p>\(transactionDescription(entry))</p>
        <a class=primary href=\(escape(root))>返回手机记账</a>
        </section>
        """)
    }

    func transactionDescription(_ entry: SpendEntry, includeAmount: Bool = false) -> String {
        let card = cards.first { $0.id == entry.cardID }
        let label = card.map { "\($0.displayBank) \($0.name)" }
            ?? BankBrand.displayName(for: entry.bankHint ?? "")
        let amount = includeAmount ? SpendMoney.label(entry.amount, entry.currency) : ""
        let date = entry.hasExactDate ? PaymentReceipt.dateValue(entry.date) : SpendMonth(entry.date).label
        let recipient = entry.recipient ?? ""
        let parts = [date, amount, label, entry.channel.rawValue, recipient, entry.memo == recipient ? "" : entry.memo]
        return escape(parts.filter { !$0.isEmpty }.joined(separator: " · "))
    }

    func home() -> ReceiptResponse {
        guard !cards.isEmpty else {
            return page("手机记账", body: "<section>\(noCards)<a class=back href=\(escape(root))>刷新页面</a></section>")
        }
        let body = """
        <section class=upload data-target="\(escape(root))/image">
        <h2>付款截图</h2>
        <p id=paste-help>拷贝付款截图后，长按下方区域并选「粘贴」。</p>
        <div id=paste-area class=paste-area contenteditable=true role=textbox aria-label="粘贴付款截图"
             aria-describedby=paste-help inputmode=none spellcheck=false autocapitalize=off></div>
        <label class="secondary photo-picker">从相册选择
        <input type=file accept="image/png,image/jpeg,image/heic,image/heif" id=screenshot aria-label="从相册选择付款截图"></label>
        <p id=upload-status class=notice role=status aria-live=polite></p>
        </section>
        <details class="panel manual"><summary>手动记一笔</summary>
        \(form(action: root + "/manual", id: UUID(), receipt: nil))
        </details>
        """
        return page("手机记账", body: body, script: true)
    }

    func page(_ title: String, body: String, status: String = "200 OK", script: Bool = false) -> ReceiptResponse {
        let source = script ? "<script defer src=\(root)/upload.js></script>" : ""
        return ReceiptResponse("""
        <!doctype html><html lang=zh-Hans><head><meta charset=utf-8>
        <meta name=viewport content="width=device-width,initial-scale=1">
        <meta name=referrer content=same-origin><title>LookUp Cards · \(escape(title))</title>\(source)
        <style>
        :root {
          color-scheme: light dark;
          --page:#f5f2f6; --panel:#fff; --field:#f8f6fa; --ink:#242639; --muted:#5e5e73;
          --border:#ded9e6; --accent:#a13e21; --action:#ffb893; --soft:#fff0e8;
          --header:#282b40; --header-text:#faf7ff; --warning:#90341d;
        }
        @media(prefers-color-scheme:dark) {
          :root {
            --page:#1c1f2c; --panel:#272b3d; --field:#222638; --ink:#f7f4fb; --muted:#c5bfd2;
            --border:#44485e; --accent:#ffbf9f; --action:#ffb893; --soft:#41323c;
            --header:#30344a; --header-text:#faf7ff; --warning:#ffc2a7;
          }
        }
        * { box-sizing:border-box }
        body {
          background:var(--page); color:var(--ink); margin:0;
          padding:max(20px,env(safe-area-inset-top)) 16px max(35px,env(safe-area-inset-bottom));
          font:16px/1.5 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;
        }
        main { max-width:510px; margin:auto }
        header {
          background:linear-gradient(135deg,var(--header),#393954); color:var(--header-text);
          border-radius:22px; padding:21px 20px; margin-bottom:13px;
        }
        .brand { color:#ffc2a8; font-size:.85rem; font-weight:650 }
        h1 { font-size:1.8rem; line-height:1.2; margin:6px 0 0 }
        h2 { font-size:1.09rem; margin:0 0 6px }
        p { color:var(--muted); margin:4px 0 13px }
        a { color:var(--accent) }
        section,.panel {
          padding:17px; margin-bottom:12px; background:var(--panel);
          border:1px solid var(--border); border-radius:17px;
        }
        form { display:grid; gap:14px; margin-top:12px }
        .grid { display:grid; grid-template-columns:minmax(0,1fr) minmax(0,1fr); gap:10px }
        .wide { grid-column:1/-1 }
        label { display:grid; gap:5px; font-size:.87rem; font-weight:580; color:var(--muted) }
        input,select {
          font:inherit; font-size:16px; border:1px solid var(--border); background:var(--field); color:var(--ink);
          border-radius:10px; padding:8px 10px; width:100%; min-width:0; min-height:43px;
        }
        input[type=date] { appearance:none }
        .amountRow { display:grid; grid-template-columns:minmax(0,1fr) 98px; gap:8px }
        .amount input { font-size:1.65rem; font-variant-numeric:tabular-nums; font-weight:650 }
        .primary,.secondary {
          display:block; width:100%; cursor:pointer; text-align:center; padding:10px 12px;
          text-decoration:none; border-radius:11px; min-height:46px; font:inherit; font-weight:650;
        }
        .primary { background:var(--action); color:#2b2530; border:0 }
        .secondary { background:var(--field); color:var(--accent); border:1px solid var(--border) }
        .paste-area {
          display:flex; align-items:center; justify-content:center; min-height:76px; margin-bottom:10px;
          border:1px dashed var(--accent); border-radius:13px; background:var(--soft); color:var(--accent);
          font-weight:650; cursor:text;
        }
        .paste-area:empty::before { content:"粘贴截图"; pointer-events:none }
        .paste-area:focus-visible,.photo-picker:focus-within { outline:2px solid var(--accent); outline-offset:3px }
        .photo-picker { position:relative; overflow:hidden }
        .photo-picker input[type=file] { position:absolute; inset:0; opacity:0; cursor:pointer }
        .notice { padding:9px 11px; background:var(--field); border-radius:9px; font-size:.86rem; margin:11px 0 0 }
        .notice:empty { display:none }
        .notice[data-tone=attention] { color:var(--warning); background:var(--soft) }
        details .grid { margin-top:10px }
        summary { color:var(--accent); cursor:pointer; font-weight:600 }
        .manual summary { line-height:1.8 }
        .counts { display:flex; align-items:center; gap:8px }
        .counts input { width:18px; min-height:18px; accent-color:var(--accent) }
        .back { display:block; padding:8px 0; text-align:center }
        .saved-amount { font-size:1.8rem; font-variant-numeric:tabular-nums }
        @media(max-width:350px) {
          .grid { grid-template-columns:1fr }
          .amountRow { grid-template-columns:minmax(0,1fr) 85px }
        }
        </style></head><body><main><header><div class=brand>LookUp Cards</div><h1>\(escape(title))</h1></header>\(body)</main></body></html>
        """, status: status, html: true)
    }

    private func option(_ value: String, _ label: String, _ selection: String) -> String {
        "<option value=\"\(escape(value))\"\(value == selection ? " selected" : "")>\(escape(label))</option>"
    }

    private func escape(_ value: String) -> String { SpendShareReport.escape(value) }

    static func amountText(_ cents: Int64) -> String {
        String(format: "%lld.%02lld", cents / 100, cents % 100)
    }

    static let uploadScript = #"""
    const input = document.querySelector("#screenshot");
    const pasteArea = document.querySelector("#paste-area");
    const status = document.querySelector("#upload-status");
    const target = input.closest("[data-target]").dataset.target;
    const maxBytes = 8 * 1024 * 1024;
    let busy = false;

    const show = (message, attention = false) => {
        status.textContent = message;
        status.dataset.tone = attention ? "attention" : "normal";
    };

    async function submitImage(image) {
        if (!image || busy) return;
        if (image.size > maxBytes) {
            input.value = "";
            show("请选用 8 MB 以内的付款截图。", true);
            return;
        }
        busy = true;
        input.disabled = true;
        pasteArea.setAttribute("aria-busy", "true");
        pasteArea.blur();
        show("正在识别付款截图…");
        try {
            const response = await fetch(target, {method: "POST", mode: "same-origin", body: image});
            const result = await response.text();
            if (!response.ok) throw new Error(result);
            const link = new URL(result, location.href);
            if (link.origin !== location.origin) throw new Error("无法打开识别结果。");
            location.assign(link.href);
        } catch (error) {
            show(error.message || "识别失败，可以手动记账。", true);
        } finally {
            input.value = "";
            input.disabled = false;
            pasteArea.removeAttribute("aria-busy");
            busy = false;
        }
    }

    function fromClipboard(clipboard) {
        if (!clipboard) return {};
        const file = Array.from(clipboard.files || []).find(isImage)
            || Array.from(clipboard.items || []).filter(item => item.kind === "file")
                .map(item => item.getAsFile()).find(isImage);
        if (file) return { file };
        // WebKit can supply an in-memory Blob URL when the source clipboard entry is rich text.
        // Parse the image source without inserting any pasted markup into the page.
        const html = clipboard.getData("text/html");
        const src = /<img\b[^>]*\ssrc\s*=\s*["']([^"']+)["']/i.exec(html)?.[1]
            || clipboard.getData("text/uri-list").split(/\r?\n/).find(line => line && !line.startsWith("#"));
        return { src };
    }

    function isImage(file) {
        return file && (file.type.startsWith("image/") || /\.(png|jpe?g|heic|heif)$/i.test(file.name));
    }

    async function imageFromSource(src) {
        if (!src) return;
        if (src.startsWith("blob:") && new URL(src).origin === location.origin) {
            const image = await (await fetch(src)).blob();
            return image.type.startsWith("image/") ? image : undefined;
        }
        const data = /^data:(image\/(?:png|jpeg|heic|heif));base64,([a-z0-9+/=]+)$/i.exec(src);
        if (data && data[2].length <= Math.ceil(maxBytes / 3) * 4) {
            return new Blob([Uint8Array.from(atob(data[2]), c => c.charCodeAt(0))], {type: data[1]});
        }
    }

    async function pasteImage(clipboard) {
        if (busy) return;
        try {
            const {file, src} = fromClipboard(clipboard);
            const image = file || await imageFromSource(src);
            if (image) await submitImage(image);
            else show("没有读到截图。请先拷贝图片，或从相册选择。", true);
        } catch {
            show("未能读取粘贴的图片，可以从相册选择同一张截图。", true);
        }
    }

    input.addEventListener("change", () => submitImage(input.files[0]));
    pasteArea.addEventListener("paste", event => {
        event.preventDefault();
        void pasteImage(event.clipboardData);
    });
    pasteArea.addEventListener("beforeinput", event => {
        event.preventDefault();
        if (event.inputType === "insertFromPaste" && event.dataTransfer) void pasteImage(event.dataTransfer);
    });
    """#
}
