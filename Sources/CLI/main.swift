// main.swift — Term Procscope 的命令列版（term-procscope）。
//
// 白話說明：
//   一般使用者用選單列的 App 就好，這個命令列版主要給「自我測試」和除錯用，也可以直接在終端機看結果。
//
//   term-procscope --scan                 列出現在偵測到的 AI／開發工具（一個工具一行，欄位用 Tab 隔開）
//   term-procscope --stop <PID> [--force] 停止其中一個（只能停止 --scan 列得出來的；加 --force 是強制結束）
//   term-procscope --debug                診斷：讀到幾個程序、哪些「名字像開發工具、卻沒有被列出」
//   term-procscope --rules-test           用假的指令範例檢查辨識規則，全部正確才結束代碼 0（安裝時會自動執行）
//
// 結束代碼：0＝成功；1＝測試沒通過；2＝找不到那個程序；3＝停止沒成功。

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

// MARK: - 輸出格式

func line(for item: WatchedItem) -> String {
    var portTexts: [String] = []
    for p in item.ports {
        portTexts.append("\(p.port)(\(p.exposed ? "lan" : "local"))")
    }
    let fields: [String] = [
        "pid=\(item.pid)",
        "kind=\(item.kind.rawValue)",
        "name=\(item.toolName)",
        "title=\(item.title)",
        "level=\(item.level)",
        "state=\(item.state.rawValue)",
        "helper=\(item.isHelper ? 1 : 0)",
        "where=\(item.whereText)",
        "folder=\(item.folder)",
        "running=\(item.runningText)",
        "ports=\(portTexts.joined(separator: ","))",
        "children=\(item.childCount)",
        "notes=\(item.notes.joined(separator: " | "))",
        "about=\(item.about)",
        "lineage=\(item.lineage.joined(separator: " > "))",
    ]
    return fields.joined(separator: "\t")
}

/// 掃兩次（中間隔一下），第二次才看得出忙碌或閒置。
func scanTwice(_ watcher: ProcessWatcher) -> [WatchedItem] {
    _ = watcher.scan()
    Thread.sleep(forTimeInterval: 1.2)
    return watcher.scan()
}

// MARK: - 規則測試

var passed = 0
var failed = 0

func check(_ ok: Bool, _ label: String) {
    if ok {
        passed += 1
        print("✔ \(label)")
    } else {
        failed += 1
        print("❌ \(label)")
    }
}

func runRulesTest() -> Int32 {
    // 範例都是假的路徑和使用者名稱（專案裡不放任何真實電腦上的資料）
    let classifyCases: [(String, String?)] = [
        ("/Users/tester/.nvm/versions/node/v22.0.0/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe --session-id 1234 --permission-mode auto", "Claude Code"),
        ("claude --resume", "Claude Code"),
        ("/Users/tester/.local/bin/claude", "Claude Code"),
        ("/Applications/Claude.app/Contents/MacOS/Claude", nil),
        ("/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper --type=utility", nil),
        ("/Applications/Gemini.app/Contents/MacOS/Gemini", nil),
        ("/opt/homebrew/bin/codex --full-auto", "Codex"),
        ("/opt/homebrew/bin/gemini --yolo", "Gemini CLI"),
        ("aider --model example", "Aider"),
        ("node /Users/tester/project/server.js 8900", "開發用程式"),
        ("node /Users/tester/project/node_modules/.bin/vite", "開發用程式"),
        ("python3 -m http.server 9000", "開發用程式"),
        ("/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node ./server.mjs --interaction-client-id local-chatgpt:00000000-0000-0000-0000-000000000000", "開發用程式"),
        ("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex -c example=1", nil),
        ("/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python -m http.server 9000", "開發用程式"),
        ("./node ./hipkiLocalServer.js", nil),
        ("/usr/libexec/containermanagerd --runmode=agent", nil),
        ("/System/Library/PrivateFrameworks/SiriSuggestionsSupport.framework/Versions/A/XPCServices/SiriSuggestionsBookkeepingService.xpc/Contents/MacOS/SiriSuggestionsBookkeepingService", nil),
        ("/bin/zsh -l", nil),
        ("sleep 100", nil),
        ("/usr/bin/ssh example.com", nil),
    ]
    print("── 辨識規則：哪些算 AI／開發工具 ──")
    for (command, expected) in classifyCases {
        let got = Rules.classify(command)?.name
        let short = String(command.prefix(70))
        check(got == expected, "\(short) → \(expected ?? "（不列出）")（實際：\(got ?? "不列出")）")
    }

    print("")
    print("── 背景輔助程序 ──")
    check(Rules.isHelper("/x/claude.exe daemon run --origin transient"), "daemon 算背景輔助")
    check(Rules.isHelper("/x/claude.exe --bg-pty-host /tmp/a.sock 126 66 -- /x/claude.exe"), "--bg-pty-host 算背景輔助")
    check(!Rules.isHelper("/x/claude.exe --session-id 1234"), "一般工作階段不是背景輔助")

    print("")
    print("── 權限與風險 ──")
    let full = Rules.assess("claude --allowed-tools mcp__computer-use__screenshot --permission-mode auto")
    check(full.level == 2 && full.notes.count == 3, "computer-use + 自動模式 + 預先允許工具 → 紅色、3 句警示（實際：\(full.level)、\(full.notes.count) 句）")
    check(Rules.assess("claude --allowed-tools Read").level == 1, "只有預先允許工具 → 黃色")
    check(Rules.assess("claude").level == 0, "沒有特別旗標 → 綠色")
    check(Rules.assess("codex --full-auto").level == 2, "--full-auto → 紅色")
    check(Rules.assess("gemini --yolo").level == 2, "--yolo → 紅色")

    print("")
    print("── 讀取 ps／lsof 的文字 ──")
    check(Rules.parseClock("04-12:57:43") == 392263, "時間 04-12:57:43 → 392263 秒")
    check(Rules.parseClock("0:01.50") == 1.5, "時間 0:01.50 → 1.5 秒")
    check(Rules.parseClock("12:34") == 754, "時間 12:34 → 754 秒")
    check(Rules.durationText(45) == "45 秒", "45 秒 → 45 秒")
    check(Rules.durationText(90) == "1 分鐘", "90 秒 → 1 分鐘")
    check(Rules.durationText(11100) == "3 小時 5 分", "11100 秒 → 3 小時 5 分")
    check(Rules.durationText(392400) == "4 天 13 小時", "392400 秒 → 4 天 13 小時")
    if let p = Rules.parsePSLine("4321 1234 ttys003 04-12:57:43   1:02.33 /x/claude.exe --a  b") {
        check(p.pid == 4321 && p.ppid == 1234 && p.tty == "ttys003", "ps 一行：編號、父編號、終端機")
        check(p.elapsedSeconds == 392263 && abs(p.cpuSeconds - 62.33) < 0.001, "ps 一行：執行時間、CPU 時間")
        check(p.command == "/x/claude.exe --a  b", "ps 一行：指令（保留原本的空白）")
    } else {
        check(false, "ps 一行：解析失敗")
    }
    check(Rules.parsePSLine("  12 1 ?? 00:05 0:00.01 /bin/sleep 10")?.tty == "??", "ps 一行：前面有空白、沒有終端機（??）")
    check(Rules.parsePSLine("abc") == nil, "ps 一行：格式不對時回傳 nil")
    let ports = Rules.parseListening("p100\nn*:8900\nn127.0.0.1:9000\np200\nn[::1]:5000\n")
    check(ports[100] == [PortInfo(port: 8900, exposed: true), PortInfo(port: 9000, exposed: false)],
          "lsof：* 是對區網開放、127.0.0.1 只有本機")
    check(ports[200] == [PortInfo(port: 5000, exposed: false)], "lsof：[::1] 只有本機")
    check(Rules.shortName("node /Users/tester/p/server.js 8900") == "server.js", "標題：腳本檔名")
    check(Rules.shortName("python3 -m http.server 9000") == "http.server", "標題：http.server")

    print("")
    print("── 白話說明 ──")
    check(Rules.about("python3 -m http.server 9000", toolName: "開發用程式").contains("簡易網頁伺服器"), "說明：http.server 是簡易網頁伺服器")
    check(Rules.about("/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node ./server.mjs --interaction-client-id local-chatgpt:0", toolName: "開發用程式").hasPrefix("可能是 ChatGPT"),
          "說明：ChatGPT App 裡的 server.mjs（用「可能」的語氣）")
    check(Rules.about("claude --resume", toolName: "Claude Code").contains("AI 助理"), "說明：Claude Code 有一般說明")
    check(Rules.about("node /Users/tester/project/server.js 8900", toolName: "開發用程式").isEmpty, "說明：一般的開發腳本沒有合適說明就留空")

    print("")
    print("── 誰啟動的 ──")
    check(Rules.friendlyName("/Applications/ChatGPT.app/Contents/MacOS/ChatGPT") == "ChatGPT.app", "名稱：App 本身")
    check(Rules.friendlyName("/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex -c example=1") == "CodexCLI.app（在 ChatGPT.app 裡）",
          "名稱：App 裡面的 App")
    check(Rules.friendlyName("/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node ./server.mjs --id 1") == "server.mjs（在 ChatGPT.app 裡）",
          "名稱：App 裡跑的腳本用腳本名稱")
    check(Rules.friendlyName("/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal") == "Terminal.app", "名稱：Terminal.app")
    check(Rules.friendlyName("-zsh") == "zsh", "名稱：登入用的 -zsh 去掉前面的減號")
    check(Rules.friendlyName("login -pf tester") == "login", "名稱：只留程式名稱，不含參數（參數裡可能有使用者名稱）")
    check(Rules.friendlyName("python3 -m http.server 9000") == "http.server", "名稱：http.server")
    let chain = Rules.lineage(ancestorCommands: ["-zsh", "login -pf tester", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"],
                              ownName: "http.server")
    check(chain == ["Terminal.app", "login", "zsh", "http.server"], "誰啟動的：由最上層排到自己（實際：\(chain)）")
    let longChain = Rules.lineage(ancestorCommands: ["a", "b", "c", "d", "e", "f", "g"], ownName: "me")
    check(longChain.count == 7 && longChain.first == "…" && longChain.last == "me", "誰啟動的：太長時只留最近 5 層，前面加「…」（實際：\(longChain)）")

    print("")
    if failed == 0 {
        print("✅ 辨識規則測試全部通過（\(passed) 項）")
        return 0
    }
    print("❌ 辨識規則測試有 \(failed) 項沒通過（通過 \(passed) 項）")
    return 1
}

// MARK: - 指令

let args = Array(CommandLine.arguments.dropFirst())

func printHelp() {
    print("""
    Term Procscope（命令列版）
      term-procscope --scan                 列出現在偵測到的 AI／開發工具
      term-procscope --stop <PID> [--force] 停止其中一個（只能停止 --scan 列得出來的）
      term-procscope --debug                診斷：看有讀到多少程序、哪些像開發工具卻沒被列出
      term-procscope --rules-test           檢查辨識規則（用假的指令範例）
    """)
}

if args.isEmpty || args.contains("--help") || args.contains("-h") {
    printHelp()
    exit(0)
}

if args.contains("--rules-test") {
    exit(runRulesTest())
}

if args.contains("--scan") {
    let items = scanTwice(ProcessWatcher())
    print("# 偵測到 \(items.count) 個")
    for item in items {
        print(line(for: item))
    }
    exit(0)
}

if let index = args.firstIndex(of: "--stop") {
    guard index + 1 < args.count, let pid = Int32(args[index + 1]) else {
        print("用法：term-procscope --stop <PID> [--force]")
        exit(1)
    }
    let force = args.contains("--force")
    let watcher = ProcessWatcher()
    guard let item = watcher.scan().first(where: { $0.pid == pid }) else {
        print("not-found：\(pid) 不在偵測清單裡（只能停止 --scan 列得出來的程序）")
        exit(2)
    }
    switch watcher.stop(pid: pid, signature: item.signature, force: force) {
    case .stopped(let title, let childCount):
        print("stopped：已停止 \(title)（含 \(childCount) 個子程序）")
        exit(0)
    case .notFound:
        print("not-found：這個程序已經不存在或已變更")
        exit(2)
    case .stillRunning:
        print("still-running：送出停止訊號了，但它還沒結束（可以加 --force 強制結束）")
        exit(3)
    case .noPermission:
        print("no-permission：沒有權限結束它")
        exit(3)
    case .refusedSelf:
        print("refused-self：要停的範圍包含 Term Procscope 自己或啟動它的終端機，為了安全不執行")
        exit(3)
    }
}

if args.contains("--debug") {
    let procs = Shell.listProcesses()
    print("讀到 \(procs.count) 個程序（如果是 0，代表 ps 沒有正常執行）")
    let items = ProcessWatcher().scan()
    print("偵測到的 AI／開發工具：\(items.count) 個")
    print("")
    print("下面這些『名字像開發工具、但沒有被列出』（可以貼給開發者，用來補規則）：")
    let looksLikeDev = makeRegex(#"claude|codex|gemini|cursor|aider|mcp|node|python|npm|vite|ruby|bun|deno|java"#)
    var shown = 0
    for p in procs.values.sorted(by: { $0.pid < $1.pid }) {
        if p.command.matches(looksLikeDev) && Rules.classify(p.command) == nil {
            shown += 1
            print("  \(p.pid)  \(String(p.command.prefix(160)))")
        }
    }
    if shown == 0 { print("  （沒有）") }
    exit(0)
}

printHelp()
exit(1)
