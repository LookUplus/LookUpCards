import Carbon
import CryptoKit
import Foundation

struct BenefitNoteLink: Codable, Equatable {
    let noteID: String
    let revision: String
    let lastText: String
}

struct BenefitNote {
    let id: UUID
    let marker: String
    let body: String
    let revision: String

    init?(_ benefit: Benefit) {
        let details = benefit.details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !details.isEmpty else { return nil }
        id = benefit.source?.linkedBenefitID ?? benefit.id
        marker = "LookUp Cards 匹配码 LUC-\(id.uuidString.lowercased())"
        let components = details.components(separatedBy: .newlines)
        let paragraphs = components.map { line -> String in
            let text = SpendShareReport.escape(line)
            if let url = URL(string: line), ["https", "http"].contains(url.scheme ?? ""), url.host != nil {
                return "<div><a href=\"\(text)\">\(text)</a></div>"
            }
            return "<div>\(text.isEmpty ? "<br>" : text)</div>"
        }.joined()
        let sources = (benefit.renewal?.sources ?? []).filter {
            ["https", "http"].contains($0.scheme ?? "") && $0.host != nil && !details.contains($0.absoluteString)
        }
        let links = sources.map { url in
            let address = SpendShareReport.escape(url.absoluteString)
            return "<div><a href=\"\(address)\">\(address)</a></div>"
        }.joined()
        body = "<h1>\(SpendShareReport.escape(benefit.title))</h1>\(paragraphs)\(links)<div><br></div><div>\(marker)</div>"
        revision = SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    enum Result {
        case created(BenefitNoteLink), updated(BenefitNoteLink), current(BenefitNoteLink), missing

        var link: BenefitNoteLink? {
            switch self {
            case .created(let link), .updated(let link), .current(let link): link
            case .missing: nil
            }
        }

        var label: String {
            switch self {
            case .created: "已写入「银行」备忘录"
            case .updated: "已更新原来的「银行」备忘录"
            case .current: "「银行」备忘录已是最新"
            case .missing: "「银行」文件夹里找不到原备忘录"
            }
        }
    }

    @MainActor
    func sync(previous: BenefitNoteLink?, allowCreation: Bool) throws -> Result {
        guard let script = NSAppleScript(source: Self.source) else { throw Problem.script }
        let args = NSAppleEventDescriptor.list()
        let strings = [marker, previous?.noteID ?? "", body, previous?.lastText ?? ""]
        for (offset, string) in strings.enumerated() {
            args.insert(NSAppleEventDescriptor(string: string), at: offset + 1)
        }
        args.insert(NSAppleEventDescriptor(boolean: allowCreation), at: 5)
        args.insert(NSAppleEventDescriptor(boolean: previous?.revision != revision), at: 6)
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "syncnote"), forKeyword: AEKeyword(keyASSubroutineName))
        event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
        var info: NSDictionary?
        let response = script.executeAppleEvent(event, error: &info)
        if let info {
            let code = info[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 { throw Problem.permission }
            if (-2720 ... -2710).contains(code), let message = info[NSAppleScript.errorMessage] as? String {
                throw Problem.message(message)
            }
            throw Problem.script
        }
        guard let operation = response.atIndex(1)?.stringValue else { throw Problem.script }
        if operation == "missing" { return .missing }
        guard let noteID = response.atIndex(2)?.stringValue, let lastText = response.atIndex(3)?.stringValue,
              !noteID.isEmpty, lastText.components(separatedBy: .newlines).last(where: { !$0.isEmpty }) == marker
        else { throw Problem.readback }
        let link = BenefitNoteLink(noteID: noteID, revision: revision, lastText: lastText)
        switch operation {
        case "created": return .created(link)
        case "updated": return .updated(link)
        case "current":
            // Keep the prior baseline if someone has edited the note since the last export.
            return .current(previous.map { BenefitNoteLink(noteID: noteID, revision: revision, lastText: $0.lastText) } ?? link)
        default: throw Problem.script
        }
    }

    private enum Problem: LocalizedError {
        case permission, script, readback, message(String)

        var errorDescription: String? {
            switch self {
            case .permission: "请在「系统设置 → 隐私与安全性 → 自动化」中允许 LookUp Cards 使用备忘录。"
            case .script: "暂时无法写入备忘录。请打开苹果备忘录后重试。"
            case .readback: "备忘录已接收请求，暂时读不到匹配码。可以再次点击核对。"
            case .message(let text): text
            }
        }
    }

    private static let source = #"""
    on hasfooter(textValue, markerText)
        set textLines to paragraphs of textValue
        repeat with i from (count of textLines) to 1 by -1
            set lastLine to item i of textLines
            if lastLine is not "" then return lastLine is markerText
        end repeat
        return false
    end hasfooter

    on syncnote(markerText, previousID, pageHTML, previousText, allowCreation, hasChanged)
        tell application id "com.apple.Notes"
            set matchesFound to every folder whose name is "银行"
            if (count of matchesFound) is 0 then error "备忘录中找不到「银行」文件夹。" number -2710
            if (count of matchesFound) is not 1 then error "备忘录中有多个同名的「银行」文件夹。请把目标文件夹命名为唯一的「银行」。" number -2711
            set bankFolder to item 1 of matchesFound
            if shared of bankFolder then error "「银行」是共享文件夹，请先选用个人的「银行」文件夹。" number -2712

            set currentNote to missing value
            if previousID is not "" then
                set matchingIDs to every note of bankFolder whose id is previousID
                if (count of matchingIDs) is 1 then
                    set currentNote to item 1 of matchingIDs
                    if password protected of currentNote then error "原备忘录已加锁，请先解锁。" number -2713
                    if not my hasfooter(plaintext of currentNote, markerText) then error "原备忘录文末的匹配码已改动。恢复匹配码后可继续同步。" number -2714
                end if
            end if
            if currentNote is missing value then
                repeat with aNote in (notes of bankFolder)
                    if not (password protected of aNote) then
                        if my hasfooter(plaintext of aNote, markerText) then
                            if currentNote is not missing value then error "有多条备忘录使用相同的匹配码。请在备忘录中核对。" number -2715
                            set currentNote to contents of aNote
                        end if
                    end if
                end repeat
            end if

            if currentNote is missing value then
                if not allowCreation then return {"missing"}
                set currentNote to make new note at bankFolder with properties {body:pageHTML}
                set operationName to "created"
            else if not hasChanged then
                set operationName to "current"
            else
                if shared of currentNote then error "原备忘录已共享，请先核对其共享状态。" number -2716
                if (count of attachments of currentNote) is greater than 0 then error "原备忘录含有附件，请先核对内容再更新。" number -2717
                if previousText is not "" and (plaintext of currentNote) is not previousText then error "原备忘录有手动编辑。请保留你的修改并在备忘录中核对这次更新。" number -2718
                set body of currentNote to pageHTML
                set operationName to "updated"
            end if
            return {operationName, id of currentNote, plaintext of currentNote}
        end tell
    end syncnote
    """#
}
