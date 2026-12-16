// Rules.swift — Term Procscope 的「辨識規則」：判斷一個程序是不是 AI 工具／開發工具、有哪些風險。
//
// 白話說明：
//   - 這裡只處理「文字」：拿到一行程序的指令（例如 "python3 -m http.server 9000"），
//     回答「它是哪一種工具？」「有沒有需要注意的地方？」。完全不讀取電腦、不連網，所以可以單獨測試
//     （命令列版的 `term-procscope --rules-test` 會用假的指令範例檢查這些規則）。
//   - 真正去讀電腦裡有哪些程序、停止程序，在 Scanner.swift。
//   - 規則不夠用（漏抓或誤抓）時，只要改這個檔案：AI 工具加在 aiRules，要忽略的加在 ignoreByName，
//     權限警示加在 riskFlags。改完請在 scripts/selftest.sh 對應的測試裡補一個範例。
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
