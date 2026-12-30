import Carbon
import Foundation

enum BillMailError: LocalizedError, Sendable {
    case permissionDenied
    case mailNotAvailable
    case folderNotFound(String)
    case timeout
    case scriptFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "尚未允许 LookUp Cards 控制「邮件」App。请在系统设置 → 隐私与安全性 → 自动化中允许后重试（首次读取系统会弹授权框，请点「允许」）。"
        case .mailNotAvailable:
            "暂时无法连接「邮件」App。请打开邮件 App 并确认邮箱账号已登录后再试。"
        case .folderNotFound(let folder):
            "邮件 App 里找不到名为「\(folder)」的文件夹。请确认文件夹名称（区分大小写），或把账单邮件放进该文件夹。"
        case .timeout:
            "读取邮件超时：邮件 App 可能正在从服务器下载邮件正文。请稍候或先在邮件 App 里点开几封账单邮件，再重新读取。"
        case .scriptFailed:
            "从邮件 App 读取账单时遇到系统脚本错误，请重试。"
        }
    }
}

enum BillMailReader {
    struct ListResult: Sendable {
        let totalInFolder: Int
        let matchingFolders: Int
        let items: [BillMailItem]
    }

    @MainActor
    static func list(folderName: String) throws -> ListResult {
        let clean = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw BillMailError.folderNotFound(folderName) }
        let strings = try runStrings(op: "list", folderName: clean, idCsv: "")
        guard strings.count >= 2, let total = Int(strings[1]) else {
            return ListResult(totalInFolder: 0, matchingFolders: 0, items: [])
        }
        let folderCount = Int(strings[0]) ?? 0
        var items: [BillMailItem] = []
        items.reserveCapacity(total)
        var i = 2
        while i + 3 < strings.count {
            let id = strings[i]
            if !id.isEmpty {
                items.append(BillMailItem(id: id, sender: strings[i + 1], subject: strings[i + 2], dateText: strings[i + 3]))
            }
            i += 4
        }
        return ListResult(totalInFolder: total, matchingFolders: folderCount, items: items)
    }

    @MainActor
    static func read(ids: [String], folderName: String) throws -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        let cleanIDs = ids.filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) && $0.count <= 12 }
        guard !cleanIDs.isEmpty else { return [:] }
        let folder = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let csv = cleanIDs.joined(separator: ",")
        let strings = try runStrings(op: "read", folderName: folder, idCsv: csv)
        var map: [String: String] = [:]
        var i = 0
        while i + 1 < strings.count {
            if !strings[i].isEmpty { map[strings[i]] = strings[i + 1] }
            i += 2
        }
        return map
    }

    private static func runStrings(op: String, folderName: String, idCsv: String) throws -> [String] {
        guard let script = NSAppleScript(source: appleScriptSource) else { throw BillMailError.scriptFailed }
        let args = NSAppleEventDescriptor.list()
        for (i, value) in [op, folderName, idCsv].enumerated() {
            args.insert(NSAppleEventDescriptor(string: value), at: i + 1)
        }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "callbill"), forKeyword: AEKeyword(keyASSubroutineName))
        event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
        var info: NSDictionary?
        let response = script.executeAppleEvent(event, error: &info)
        if let info {
            let code = info[NSAppleScript.errorNumber] as? Int ?? 0
            switch code {
            case -1743: throw BillMailError.permissionDenied
            case -1712: throw BillMailError.timeout
            case -2811: throw BillMailError.folderNotFound(folderName)
            case -600: throw BillMailError.mailNotAvailable
            default: throw BillMailError.scriptFailed
            }
        }

        var strings: [String] = []
        let count = response.numberOfItems
        if count > 0 {
            strings.reserveCapacity(count)
            for i in 1...count {
                strings.append(response.atIndex(i)?.stringValue ?? "")
            }
        }
        return strings
    }

    private static let appleScriptSource = #"""
    on cleanText(v)
        if v is missing value then return ""
        return v as text
    end cleanText

    on pad2(n)
        set s to n as text
        if length of s is 1 then return "0" & s
        return s
    end pad2

    on matchingBoxes(folderName)
        tell application id "com.apple.Mail"
            if not running then
                launch
                delay 1.5
            end if
            set boxList to {}
            repeat with acc in (accounts)
                set accBoxes to (mailboxes of acc whose name is folderName)
                repeat with b in accBoxes
                    set end of boxList to contents of b
                end repeat
            end repeat
            return boxList
        end tell
    end matchingBoxes

    on callbill(op, folderName, idCsv)
        if op is "list" then return my listbills(folderName)
        if op is "read" then return my readbills(folderName, idCsv)
        return {}
    end callbill

    on listbills(folderName)
        with timeout of 90 seconds
            set boxList to my matchingBoxes(folderName)
            tell application id "com.apple.Mail"
                set boxCount to count of boxList
                if boxCount is 0 then error "mailbox not found" number -2811
                set totalCount to 0
                repeat with bi from 1 to boxCount
                    set totalCount to totalCount + (count of messages of item bi of boxList)
                end repeat
                set out to {(boxCount as text), (totalCount as text)}
                repeat with bi from 1 to boxCount
                    set mb to item bi of boxList
                    set msgList to messages of mb
                    set n to count of msgList
                    if n > 0 then
                        set ids to id of every message of mb
                        set sjs to subject of every message of mb
                        set sdrs to sender of every message of mb
                        set dts to date received of every message of mb
                        repeat with i from 1 to n
                            set d to item i of dts
                            set ds to (year of d as text) & "-" & my pad2(month of d as integer) & "-" & my pad2(day of d) & " " & my pad2(hours of d) & ":" & my pad2(minutes of d)
                            set end of out to ((item i of ids) as text)
                            set end of out to my cleanText(item i of sdrs)
                            set end of out to my cleanText(item i of sjs)
                            set end of out to ds
                        end repeat
                    end if
                end repeat
                return out
            end tell
        end timeout
    end listbills

    on readbills(folderName, idCsv)
        set AppleScript's text item delimiters to ","
        set parts to text items of idCsv
        set AppleScript's text item delimiters to ""
        with timeout of 90 seconds
            set boxList to my matchingBoxes(folderName)
            tell application id "com.apple.Mail"
                if (count of boxList) is 0 then error "mailbox not found" number -2811
                set mb to item 1 of boxList
                set out to {}
                repeat with p in parts
                    set pText to p as text
                    if pText is not "" then
                        set mid to pText as integer
                        set found to (every message of mb whose id is mid)
                        if (count of found) > 0 then
                            set m to item 1 of found
                            set src to my cleanText(source of m)
                            set end of out to pText
                            set end of out to src
                        end if
                    end if
                end repeat
                return out
            end tell
        end timeout
    end readbills
    """#
}
