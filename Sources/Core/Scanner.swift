// Scanner.swift — 讀取電腦裡正在跑的程序、整理成「卡片」，以及「停止」一個程序。
//
// 白話說明：
//   - 掃描：請系統工具 `ps`（列出所有程序）和 `lsof`（列出誰在等人連線、程序在哪個資料夾）回報，
//     再用 Rules.swift 的規則挑出 AI 工具和開發程式，整理成 WatchedItem（畫面上的一張卡片）。
//   - 誰啟動的：沿著 `ps` 讀到的「父程序」一層一層往上，整理成簡短名稱（不含路徑和參數），只放在記憶體裡。
//   - 忙碌／閒置：比較「兩次掃描之間」這個程序多用了多少 CPU 時間，所以第一次掃描只能顯示「觀察中」。
//   - 停止：先重新掃描一次，確認「這個編號的程序現在還是剛剛那個指令」，才送出停止訊號；
//     而且只會停止「掃描得到的卡片」，系統程序和沒被列出的程序一律不會動。
//     會連它底下的子程序一起停（先停子程序，最後才停它自己）。
//   - 全程只在本機讀資料：不連網、不把任何資料寫到磁碟。
//
// 注意：ProcessWatcher 不是執行緒安全的，只能在同一條序列佇列（或同一個執行緒）上呼叫。

import Foundation

// MARK: - 呼叫系統工具

enum Shell {
    /// 執行一個系統工具並回傳它印出的文字；找不到、執行失敗或逾時就回傳空字串。
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 8) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ""
        }
        // 逾時就強制結束，避免整個程式卡住
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    static let psPath = "/bin/ps"

    static let lsofPath: String = {
        for path in ["/usr/sbin/lsof", "/usr/bin/lsof"] where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/sbin/lsof"
    }()

    /// 所有程序（pid → 資訊）。
    static func listProcesses() -> [Int32: ProcInfo] {
        let output = run(psPath, ["-axww", "-o", "pid=,ppid=,tty=,etime=,time=,command="])
        var result: [Int32: ProcInfo] = [:]
        for line in output.split(separator: "\n") {
            if let info = Rules.parsePSLine(String(line)) {
                result[info.pid] = info
            }
        }
        return result
    }

    /// 所有正在等人連線的 TCP port（pid → port 清單）。
    static func listeningPorts() -> [Int32: [PortInfo]] {
        let output = run(lsofPath, ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"], timeout: 10)
        return Rules.parseListening(output)
    }

    /// 某個程序目前所在的資料夾；讀不到就回傳空字串。
    static func workingFolder(of pid: Int32) -> String {
        let output = run(lsofPath, ["-a", "-p", String(pid), "-d", "cwd", "-Fn"], timeout: 5)
        for line in output.split(separator: "\n") where line.hasPrefix("n") {
            return String(line.dropFirst())
        }
        return ""
    }
}

// MARK: - 程序之間的親子關係

enum ProcessTree {
    /// 某個程序底下所有的子程序（含孫子…），不含它自己。
    static func descendants(of root: Int32, in procs: [Int32: ProcInfo]) -> [Int32] {
        var children: [Int32: [Int32]] = [:]
        for p in procs.values {
            children[p.ppid, default: []].append(p.pid)
        }
        var result: [Int32] = []
        var stack: [Int32] = children[root] ?? []
        var seen: Set<Int32> = [root]
        while let next = stack.popLast() {
            if seen.contains(next) { continue }
            seen.insert(next)
            result.append(next)
            stack.append(contentsOf: children[next] ?? [])
        }
        return result
    }

    /// 某個程序往上所有的長輩（父母、祖父母…）。
    static func ancestors(of pid: Int32, in procs: [Int32: ProcInfo]) -> [Int32] {
        var result: [Int32] = []
        var current = procs[pid]?.ppid ?? 0
        var guardCount = 0
        while current > 1 && guardCount < 200 {
            result.append(current)
            current = procs[current]?.ppid ?? 0
            guardCount += 1
        }
        return result
    }
}

// MARK: - 停止的結果

enum StopOutcome: Equatable {
    /// 已停止；childCount＝一併結束的子程序數量
    case stopped(title: String, childCount: Int)
    /// 這個程序已經不存在，或指令已經變了（編號被別的程序重用）
    case notFound
    /// 送出停止訊號後，程序還在（可能正在收尾，也可能不理會）
    case stillRunning
    /// 系統不允許（例如別的使用者的程序）
    case noPermission
    /// 要停的範圍包含 Term Procscope 自己（或啟動它的終端機），為了安全不執行
    case refusedSelf
}

// MARK: - 掃描與停止

final class ProcessWatcher {
    private var previousCPU: [Int32: (cpu: Double, at: Date)] = [:]
    private var folderCache: [Int32: String] = [:]
    private let selfPID: Int32 = getpid()

    init() {}

    /// 掃描一次，回傳要顯示的卡片（紅色在前，其次是背景輔助程序之外跑得久的）。
    func scan() -> [WatchedItem] {
        let procs = Shell.listProcesses()
        let ports = Shell.listeningPorts()
        let now = Date()

        // 1. 先替每個程序分類
        var classes: [Int32: Classification] = [:]
        for (pid, p) in procs where pid != selfPID {
            if let c = Rules.classify(p.command) {
                classes[pid] = c
            }
        }

        // 2. 只留「最上層」：父程序已經是同一種工具（而且自己不是背景輔助），就當作它的子程序，不另外列一張卡片
        var topLevel: [ProcInfo] = []
        for (pid, p) in procs {
            guard let c = classes[pid] else { continue }
            if let parentClass = classes[p.ppid], parentClass.name == c.name, !Rules.isHelper(p.command) {
                continue
            }
            topLevel.append(p)
        }
        let cardPIDs = Set(topLevel.map { $0.pid })

        // 3. 整理成卡片
        var items: [WatchedItem] = []
        for p in topLevel {
            guard let c = classes[p.pid] else { continue }
            let kids = ProcessTree.descendants(of: p.pid, in: procs)

            // 這張卡片的 port：自己和底下的子程序（子程序若已經是另一張卡片，它的 port 留給那張）
            var portList: [PortInfo] = []
            let owned = [p.pid] + kids.filter { !cardPIDs.contains($0) }
            for q in owned {
                for info in ports[q] ?? [] where !portList.contains(info) {
                    portList.append(info)
                }
            }
            portList.sort(by: { $0.port < $1.port })

            var (level, notes) = Rules.assess(p.command)
            if portList.contains(where: { $0.exposed }) {
                notes.append(Rules.exposedPortText)
                level = max(level, 2)
            }
            let helper = Rules.isHelper(p.command)
            if c.kind == .ai && p.elapsedSeconds > 86400 && !helper {
                notes.append("已連續執行 \(Rules.durationText(p.elapsedSeconds))，是不是忘了關？")
                level = max(level, 1)
            }

            var title = c.name
            if helper {
                title += "（背景輔助）"
            } else if c.kind == .dev {
                title = Rules.shortName(p.command)
            }

            let noTerminal = (p.tty == "??" || p.tty == "?" || p.tty == "-")
            let whereText = noTerminal ? "背景（沒有 Terminal 視窗）" : "Terminal 分頁 \(p.tty)"

            if folderCache[p.pid] == nil {
                folderCache[p.pid] = Shell.workingFolder(of: p.pid)
            }

            // 誰啟動的：只用已經讀到的程序清單往上找，每一層只留簡短名稱
            let ancestorCommands = ProcessTree.ancestors(of: p.pid, in: procs).compactMap { procs[$0]?.command }
            let chain = Rules.lineage(ancestorCommands: ancestorCommands, ownName: title)

            items.append(WatchedItem(
                pid: p.pid,
                signature: "\(p.pid)|\(p.command)",
                kind: c.kind,
                toolName: c.name,
                title: title,
                icon: c.icon,
                isHelper: helper,
                state: activity(of: p, at: now),
                level: level,
                notes: notes,
                whereText: whereText,
                folder: folderCache[p.pid] ?? "",
                runningSeconds: p.elapsedSeconds,
                runningText: Rules.durationText(p.elapsedSeconds),
                ports: portList,
                childCount: kids.count,
                command: String(p.command.prefix(400)),
                about: Rules.about(p.command, toolName: c.name),
                lineage: chain))
        }

        // 清掉已經不存在的程序留下的紀錄
        previousCPU = previousCPU.filter { procs[$0.key] != nil }
        folderCache = folderCache.filter { procs[$0.key] != nil }

        items.sort(by: { a, b in
            if a.level != b.level { return a.level > b.level }
            if a.isHelper != b.isHelper { return !a.isHelper }
            return a.runningSeconds > b.runningSeconds
        })
        return items
    }

    /// 比較兩次掃描之間用掉的 CPU 時間：每秒超過 0.05 秒算「忙碌」。
    private func activity(of p: ProcInfo, at now: Date) -> ActivityState {
        defer { previousCPU[p.pid] = (cpu: p.cpuSeconds, at: now) }
        guard let old = previousCPU[p.pid] else { return .unknown }
        let wall = now.timeIntervalSince(old.at)
        if wall < 0.5 { return .unknown }
        let rate = (p.cpuSeconds - old.cpu) / wall
        return rate > 0.05 ? .busy : .idle
    }

    /// 停止一張卡片代表的程序（含子程序）。force＝false 先用溫和的 SIGTERM；true 才用強制的 SIGKILL。
    func stop(pid: Int32, signature: String, force: Bool) -> StopOutcome {
        // 重新掃描：只有「現在還在清單裡，而且指令沒變」的程序才可以停
        let items = scan()
        guard let item = items.first(where: { $0.pid == pid && $0.signature == signature }) else {
            return .notFound
        }
        let procs = Shell.listProcesses()
        let kids = ProcessTree.descendants(of: pid, in: procs)
        let targets = Array(kids.reversed()) + [pid]   // 先停子程序，最後才停它自己

        // 不可以停到自己，或啟動自己的那一串（例如在它底下開的終端機）
        let untouchable = Set([selfPID] + ProcessTree.ancestors(of: selfPID, in: procs))
        if targets.contains(where: { untouchable.contains($0) }) {
            return .refusedSelf
        }

        let stopSignal = force ? SIGKILL : SIGTERM
        var denied = false
        for target in targets {
            if kill(target, stopSignal) != 0 && errno == EPERM {
                denied = true
            }
        }
        if denied { return .noPermission }

        // 最多等 2 秒，看它有沒有真的結束
        for _ in 0..<20 {
            if !isAlive(pid) {
                return .stopped(title: item.title, childCount: kids.count)
            }
            usleep(100_000)
        }
        return .stillRunning
    }

    private func isAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }
}
