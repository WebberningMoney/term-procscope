// Rules.swift — Term Procscope 的「辨識規則」：判斷一個程序是不是 AI 工具／開發工具、有哪些風險。
//
// 白話說明：
//   - 這裡只處理「文字」：拿到一行程序的指令（例如 "python3 -m http.server 9000"），
//     回答「它是哪一種工具？」「有沒有需要注意的地方？」。完全不讀取電腦、不連網，所以可以單獨測試
//     （命令列版的 `term-procscope --rules-test` 會用假的指令範例檢查這些規則）。
//   - 真正去讀電腦裡有哪些程序、停止程序，在 Scanner.swift。
//   - 規則不夠用（漏抓或誤抓）時，只要改這個檔案：AI 工具加在 aiRules，要忽略的加在 ignoreByName，
//     權限警示加在 riskFlags，卡片上的白話說明加在 aboutRules。改完請在 CLI/main.swift 的 runRulesTest() 補一個範例。
//   - 「白話說明」（about）和「誰啟動的」（lineage）也在這裡：前者是內建的一句話，用「可能」的語氣，
//     只看指令文字猜；後者把程序一代一代的名字整理成「ChatGPT.app → codex → server.mjs」，只留簡短名稱（不含路徑和參數）。
//
// 設計原則：寧可漏列，也不要誤列系統程式；而且「停止」只會作用在這裡辨識得出來的程序。

import Foundation

// MARK: - 資料型別

/// 工具的大類：AI 工具，或一般開發用程式（開發伺服器、腳本）。
enum ToolKind: String {
    case ai
    case dev
}

/// 忙碌或閒置。要比較兩次掃描之間用掉的 CPU 時間才知道，所以第一次掃描時是「還在觀察」。
enum ActivityState: String {
    case unknown
    case busy
    case idle
}

/// 從 `ps` 讀到的一個程序。
struct ProcInfo {
    let pid: Int32
    let ppid: Int32
    let tty: String
    let elapsedSeconds: Int
    let cpuSeconds: Double
    let command: String
}

/// 一個正在等人連線的 port，以及它是不是對區網開放（同一個 Wi-Fi 的其他裝置也連得到）。
struct PortInfo: Equatable {
    let port: Int
    let exposed: Bool
}

/// 辨識結果：哪一種工具。
struct Classification {
    let kind: ToolKind
    let name: String
    let icon: String
}

/// 畫面上的一張卡片（一個 AI 工具或開發程式）。
struct WatchedItem: Identifiable, Equatable {
    var id: Int32 { return pid }
    let pid: Int32
    /// 用來確認「現在這個 pid 還是剛剛那個程序」：編號 + 指令。pid 被別的程序重用時，簽名就會不同，不會誤停。
    let signature: String
    let kind: ToolKind
    let toolName: String
    let title: String
    let icon: String
    let isHelper: Bool
    let state: ActivityState
    /// 0＝低風險（綠）、1＝要留意（黃）、2＝需要注意（紅）
    let level: Int
    let notes: [String]
    let whereText: String
    let folder: String
    let runningSeconds: Int
    let runningText: String
    let ports: [PortInfo]
    let childCount: Int
    let command: String
    /// 一句白話說明（內建規則猜的，用「可能」的語氣）；沒有合適的說明就是空字串
    let about: String
    /// 誰啟動的：由最上層到這個程序，每一層只留簡短名稱（不含路徑和參數）
    let lineage: [String]
}

// MARK: - 小工具：用文字規則比對

func makeRegex(_ pattern: String) -> NSRegularExpression {
    // 規則都是寫死在程式裡的；寫錯會在自我測試（--rules-test）立刻發現，所以這裡直接 try!。
    return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
}

extension String {
    /// 這行文字裡有沒有符合規則的部分（不分大小寫）。
    func matches(_ rx: NSRegularExpression) -> Bool {
        let ns = NSString(string: self)
        return rx.firstMatch(in: self, options: [], range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// 取出規則裡第一個括號抓到的文字；沒有符合就回傳 nil。
    func firstCapture(_ rx: NSRegularExpression) -> String? {
        let ns = NSString(string: self)
        guard let m = rx.firstMatch(in: self, options: [], range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        let r = m.range(at: 1)
        if r.location == NSNotFound { return nil }
        return ns.substring(with: r)
    }
}

// MARK: - 辨識規則

enum Rules {

    /// AI 工具的辨識規則：名稱、圖示、符合哪些指令。先符合的先用。
    struct AIRule {
        let name: String
        let icon: String
        let pattern: NSRegularExpression
    }

    /// 權限／風險旗標：指令裡出現哪些字，就顯示哪句白話警示。severity：2＝紅、1＝黃。
    struct RiskFlag {
        let pattern: NSRegularExpression
        let text: String
        let severity: Int
    }

    /// 白話說明規則：指令符合 pattern 時，卡片上顯示 text。先符合的先用，所以具體的放前面。
    struct AboutRule {
        let pattern: NSRegularExpression
        let text: String
    }

    /// 一律不列出：常駐的系統元件、憑證元件，以及 Claude 桌面 App 自己。
    static let ignoreByName = makeRegex(
        #"hipki|claude\.app/contents/(macos|frameworks|helpers)|claude helper|siri|windowserver|spotlight"#)

    /// 系統路徑開頭的程序也不列出。
    static let ignoreSystemPath = makeRegex(#"^/(system|usr/libexec|library/apple)/"#)

    /// 桌面 App（.app 裡的程式）不算「終端機裡的 AI 工具」，AI 規則會跳過它們。
    static let desktopAppPath = makeRegex(#"\.app/contents/(macos|frameworks|helpers)/"#)

    static let aiRules: [AIRule] = [
        AIRule(name: "Claude Code", icon: "🤖",
               pattern: makeRegex(#"claude-code|/claude(\.exe)?(\s|$)|^claude(\s|$)|\bclaude bg-pty-host"#)),
        AIRule(name: "Codex", icon: "🤖",
               pattern: makeRegex(#"@openai/codex|/codex(\s|$)|^codex(\s|$)"#)),
        AIRule(name: "Gemini CLI", icon: "🤖",
               pattern: makeRegex(#"@google/gemini-cli|/gemini(\s|$)|^gemini(\s|$)"#)),
        AIRule(name: "Aider", icon: "🤖",
               pattern: makeRegex(#"/aider(\s|$)|^aider(\s|$)"#)),
        AIRule(name: "Cursor Agent", icon: "🤖",
               pattern: makeRegex(#"cursor-agent"#)),
        AIRule(name: "MCP 伺服器", icon: "🔌",
               pattern: makeRegex(#"\bmcp[-_ ]server|modelcontextprotocol|server-(filesystem|memory|github)"#)),
    ]

    /// 第一個字是不是常見的開發執行環境（node、python…）。
    static let runtimeToken = makeRegex(#"(^|/)(node|python[\d.]*|ruby|php|deno|bun|java|go)$"#)

    /// 指令裡有沒有「在跑一個腳本或開發伺服器」的線索。
    static let devHint = makeRegex(
        #"\.(js|mjs|cjs|ts|py|rb|php)\b|vite|webpack|next\s+(dev|start)|npm\s+run|http\.server|uvicorn|flask|gunicorn|jupyter|nodemon|live-server|streamlit"#)

    /// 背景輔助程序（不是使用者直接操作的主程式）。
    static let helperPattern = makeRegex(#"\bdaemon\b|--bg-pty-host|--bg-spare"#)

    static let riskFlags: [RiskFlag] = [
        RiskFlag(pattern: makeRegex(#"computer-use"#),
                 text: "可操作你的電腦畫面（截圖、點擊、打字）", severity: 2),
        RiskFlag(pattern: makeRegex(
                    #"--permission-mode[ =](auto|bypasspermissions|acceptedits)|--dangerously-skip-permissions|--dangerously-bypass-approvals-and-sandbox|--full-auto|--yolo"#),
                 text: "自動執行模式：做事前不會逐一問你", severity: 2),
        RiskFlag(pattern: makeRegex(#"--allowed-tools"#),
                 text: "已預先允許一批工具直接使用", severity: 1),
    ]

    static let exposedPortText = "對區網開放：同一個 Wi-Fi 的其他裝置也連得到"

    /// 卡片上的白話說明（具體的放前面）。這些是「看指令文字猜的」，所以都用「可能」或描述一般用途，不保證它此刻在做什麼。
    static let aboutRules: [AboutRule] = [
        AboutRule(pattern: makeRegex(#"chatgpt\.app/.*server\.mjs"#),
                  text: "可能是 ChatGPT 桌面 App 內建的輔助程式（Codex 的工具伺服器）；平常閒置，等 App 呼叫它。"),
        AboutRule(pattern: makeRegex(#"http\.server"#),
                  text: "Python 內建的簡易網頁伺服器，常用來臨時分享資料夾；連得到它的人都看得到那個資料夾的內容。"),
        AboutRule(pattern: makeRegex(#"vite|webpack|next\s+(dev|start)|nodemon|live-server"#),
                  text: "網頁開發用的伺服器，寫網頁時用來即時預覽；通常只在開發時需要。"),
        AboutRule(pattern: makeRegex(#"uvicorn|flask|gunicorn|streamlit"#),
                  text: "用 Python 寫的網站或應用程式的伺服器。"),
        AboutRule(pattern: makeRegex(#"jupyter"#),
                  text: "Jupyter 筆記本：在網頁上寫和執行 Python 程式的工具。"),
    ]

    /// 沒有符合上面具體規則時，依工具名稱給一句一般說明。
    static let aboutByTool: [String: String] = [
        "Claude Code": "Anthropic 的命令列 AI 助理，可以在你指定的資料夾裡讀寫檔案、執行指令（要看它的權限設定）。",
        "Codex": "OpenAI 的命令列 AI 助理，可以在你指定的資料夾裡讀寫檔案、執行指令（要看它的權限設定）。",
        "Gemini CLI": "Google 的命令列 AI 助理，可以在你指定的資料夾裡讀寫檔案、執行指令（要看它的權限設定）。",
        "Aider": "在終端機裡和 AI 一起修改程式碼的工具。",
        "Cursor Agent": "Cursor 的命令列 AI 助理。",
        "MCP 伺服器": "給 AI 工具接外部功能（檔案、資料庫、網頁…）的小程式。",
    ]

    // MARK: 判斷

    /// 判斷一行指令是哪一種工具；不是 AI 工具也不是開發程式（或該忽略的）就回傳 nil。
    static func classify(_ command: String) -> Classification? {
        if command.matches(ignoreByName) || command.matches(ignoreSystemPath) { return nil }
        if !command.matches(desktopAppPath) {
            for rule in aiRules where command.matches(rule.pattern) {
                return Classification(kind: .ai, name: rule.name, icon: rule.icon)
            }
        }
        if firstToken(command).matches(runtimeToken) && command.matches(devHint) {
            return Classification(kind: .dev, name: "開發用程式", icon: "🖥️")
        }
        return nil
    }

    static func isHelper(_ command: String) -> Bool {
        return command.matches(helperPattern)
    }

    /// 只看指令本身（不看 port、執行多久）能判斷出的風險：回傳（等級，白話警示）。
    static func assess(_ command: String) -> (level: Int, notes: [String]) {
        var level = 0
        var notes: [String] = []
        for flag in riskFlags where command.matches(flag.pattern) {
            notes.append(flag.text)
            level = max(level, flag.severity)
        }
        return (level, notes)
    }

    /// 指令的第一個字（通常是程式的路徑）。
    static func firstToken(_ command: String) -> String {
        if let space = command.firstIndex(of: " ") {
            return String(command[command.startIndex..<space])
        }
        return command
    }

    private static let scriptNameRule = makeRegex(#"([\w.\-]+\.(?:js|mjs|cjs|ts|py|rb|php))\b"#)
    private static let toolNameRule = makeRegex(
        #"(vite|webpack|next\s+\w+|npm\s+run\s+[\w:\-]+|http\.server|uvicorn|flask|jupyter|nodemon)"#)

    /// 開發程式在卡片上的標題：優先用腳本檔名（例如 server.js），其次是工具名稱。
    static func shortName(_ command: String) -> String {
        if let name = command.firstCapture(scriptNameRule) { return name }
        if let name = command.firstCapture(toolNameRule) { return name }
        let first = firstToken(command)
        if let slash = first.lastIndex(of: "/") {
            return String(first[first.index(after: slash)...])
        }
        return first
    }

    // MARK: 白話說明與「誰啟動的」

    /// 這個程序的白話說明；沒有合適的說明就回傳空字串。
    static func about(_ command: String, toolName: String) -> String {
        for rule in aboutRules where command.matches(rule.pattern) {
            return rule.text
        }
        return aboutByTool[toolName] ?? ""
    }

    /// 最外層的 .app 名稱（例如 /Applications/ChatGPT.app/Contents/… → ChatGPT）。
    private static let outerAppRule = makeRegex(#"^/(?:[^/]+/)*?([^/]+)\.app/Contents/"#)
    /// 指令裡出現的每一個 .app 名稱（巢狀的 App 會出現好幾個）。
    private static let anyAppRule = makeRegex(#"([^/]+)\.app/Contents/"#)

    /// 一個程序的簡短名稱，用在「誰啟動的」：只留名稱，不含路徑和參數。
    /// 例：ChatGPT.app、CodexCLI.app（在 ChatGPT.app 裡）、server.mjs（在 ChatGPT.app 裡）、zsh、login。
    static func friendlyName(_ command: String) -> String {
        if let outer = command.firstCapture(outerAppRule) {
            let inner = lastCapture(command, anyAppRule) ?? outer
            if inner != outer {
                return "\(inner).app（在 \(outer).app 裡）"
            }
            // 同一個 App 裡跑的 node／python 腳本：用腳本名稱比較有意義
            if firstToken(command).matches(runtimeToken), let script = command.firstCapture(scriptNameRule) {
                return "\(script)（在 \(outer).app 裡）"
            }
            return "\(outer).app"
        }
        var name = shortName(command)
        if name.hasPrefix("-") { name = String(name.dropFirst()) }   // 登入用的 shell 會寫成 -zsh
        return name
    }

    /// 「誰啟動誰」：由最上層到這個程序。ancestorCommands 由近到遠（先父程序、再祖父…）；
    /// 太長時只留最近的 limit 層，最前面加「…」。最後一個是這個程序自己（用卡片的標題）。
    static func lineage(ancestorCommands: [String], ownName: String, limit: Int = 5) -> [String] {
        var names: [String] = []
        for command in ancestorCommands.prefix(limit) {
            names.append(friendlyName(command))
        }
        names.reverse()
        if ancestorCommands.count > limit { names.insert("…", at: 0) }
        names.append(ownName)
        return names
    }

    private static func lastCapture(_ text: String, _ rx: NSRegularExpression) -> String? {
        let ns = NSString(string: text)
        let all = rx.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard let m = all.last, m.numberOfRanges > 1 else { return nil }
        let r = m.range(at: 1)
        if r.location == NSNotFound { return nil }
        return ns.substring(with: r)
    }

    // MARK: 文字格式

    /// 「4 天 13 小時」這種白話的時間長度。
    static func durationText(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 { return "\(seconds / 60) 分鐘" }
        if seconds < 86400 { return "\(seconds / 3600) 小時 \((seconds % 3600) / 60) 分" }
        return "\(seconds / 86400) 天 \((seconds % 86400) / 3600) 小時"
    }

    /// 讀 `ps` 的時間欄位：`[天-]時:分:秒`、`分:秒`、`分:秒.小數`，統一換成秒。
    static func parseClock(_ text: String) -> Double {
        var days = 0.0
        var rest = text
        if let dash = text.firstIndex(of: "-") {
            days = Double(text[text.startIndex..<dash]) ?? 0
            rest = String(text[text.index(after: dash)...])
        }
        let parts = rest.split(separator: ":").map { Double($0) ?? 0 }
        var hours = 0.0
        var minutes = 0.0
        var secs = 0.0
        if parts.count >= 3 {
            hours = parts[parts.count - 3]
        }
        if parts.count >= 2 {
            minutes = parts[parts.count - 2]
        }
        if parts.count >= 1 {
            secs = parts[parts.count - 1]
        }
        return days * 86400 + hours * 3600 + minutes * 60 + secs
    }

    /// 解析 `ps -axww -o pid=,ppid=,tty=,etime=,time=,command=` 的一行。
    static func parsePSLine(_ line: String) -> ProcInfo? {
        var fields: [String] = []
        var idx = line.startIndex
        // 前 5 個欄位用空白隔開，剩下整段都是指令（指令裡可以有空白）。
        while fields.count < 5 {
            while idx < line.endIndex && line[idx] == " " { idx = line.index(after: idx) }
            if idx >= line.endIndex { return nil }
            var end = idx
            while end < line.endIndex && line[end] != " " { end = line.index(after: end) }
            fields.append(String(line[idx..<end]))
            idx = end
        }
        while idx < line.endIndex && line[idx] == " " { idx = line.index(after: idx) }
        let command = String(line[idx...])
        guard !command.isEmpty, let pid = Int32(fields[0]), let ppid = Int32(fields[1]) else { return nil }
        return ProcInfo(pid: pid, ppid: ppid, tty: fields[2],
                        elapsedSeconds: Int(parseClock(fields[3])),
                        cpuSeconds: parseClock(fields[4]),
                        command: command)
    }

    /// 解析 `lsof -nP -iTCP -sTCP:LISTEN -Fpn` 的輸出：每個程序（pid）在等人連線的 port。
    static func parseListening(_ output: String) -> [Int32: [PortInfo]] {
        var result: [Int32: [PortInfo]] = [:]
        var currentPID: Int32? = nil
        for line in output.split(separator: "\n") {
            if line.hasPrefix("p") {
                currentPID = Int32(line.dropFirst())
            } else if line.hasPrefix("n"), let pid = currentPID {
                let address = String(line.dropFirst())
                guard let colon = address.lastIndex(of: ":") else { continue }
                let host = String(address[address.startIndex..<colon])
                guard let port = Int(address[address.index(after: colon)...]) else { continue }
                let localOnly = (host == "127.0.0.1" || host == "[::1]" || host == "localhost")
                let info = PortInfo(port: port, exposed: !localOnly)
                var list = result[pid] ?? []
                if !list.contains(info) { list.append(info) }
                result[pid] = list
            }
        }
        var sorted: [Int32: [PortInfo]] = [:]
        for (pid, list) in result {
            sorted[pid] = list.sorted(by: { $0.port < $1.port })
        }
        return sorted
    }
}
