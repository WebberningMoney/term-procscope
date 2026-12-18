// App.swift — Term Procscope 的選單列程式（畫面只有「選單列上的一個小圖示」＋點開後的卡片清單）。
//
// 白話說明：
//   - 打開之後不會有視窗，也不會出現在 Dock；只在螢幕上方的選單列多一個小小的終端機圖示。
//     圖示的樣子代表狀況：空心終端機＝沒偵測到任何工具；實心終端機＝有工具在跑、沒有特別風險；
//     ⚠️ 三角形＝至少有一個需要你注意（紅色或黃色）。旁邊的數字是正在跑的工具數量。
//   - 點圖示會展開卡片清單：每個 AI 工具或開發程式一張卡片，寫著已經跑多久、在哪個資料夾、
//     是背景還是在某個 Terminal 分頁、忙碌或閒置、開了哪些 port、有哪些權限警示。
//   - 卡片右上角的「停止」：按下後會先問一次，並告訴你會連帶結束幾個子程序；
//     如果它沒有理會一般的停止請求，會再問你要不要強制結束。
//   - 卡片上有一行「ℹ️ 白話說明」（內建規則猜的，用「可能」的語氣，沒有合適說明的就不顯示）。
//   - 「技術細節」預設收起來（誰啟動的、編號與完整指令）；展開狀態記在 WatchStore 裡，所以每 4 秒自動更新時不會自己收起來。
//   - 每 4 秒自動重新掃描一次（不管有沒有點開）；也可以按「立即更新」。
//   - 實際的掃描與停止都在 Core/Scanner.swift；辨識規則在 Core/Rules.swift；這裡只負責畫面。
//
// 寫法注意：本機只有「命令列開發者工具」、沒有完整 Xcode，所以不使用需要 Xcode 外掛的 Swift 巨集
//（@State、@Observable、@Bindable、#Preview）。狀態一律放在 ObservableObject（WatchStore）裡用 @Published。

import SwiftUI
import AppKit

@main
struct TermProcscopeApp: App {
    @StateObject private var store = WatchStore()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - 資料：所有畫面用到的狀態都放在這裡

final class WatchStore: ObservableObject {
    @Published var items: [WatchedItem] = []
    /// 正在「確定要停止嗎？」的那一張卡片
    @Published var confirmingPID: Int32? = nil
    /// 一般停止沒有成功、正在問「要強制結束嗎？」的那一張卡片
    @Published var forceOfferPID: Int32? = nil
    /// 展開了「技術細節」的卡片
    @Published var expandedPIDs: Set<Int32> = []
    /// 最近一次停止的結果（顯示在清單下方）
    @Published var message: String? = nil

    private let watcher = ProcessWatcher()
    private let queue = DispatchQueue(label: "io.github.webberningmoney.termprocscope.scan")
    private var timer: Timer? = nil
    private var isScanning = false

    init() {
        refresh()
        let t = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: 給畫面用的整理結果

    var mainItems: [WatchedItem] { return items.filter { !$0.isHelper } }
    var helperItems: [WatchedItem] { return items.filter { $0.isHelper } }

    var attentionCount: Int { return items.filter { $0.level > 0 }.count }

    /// 選單列圖示：空心終端機＝沒有、實心終端機＝有、三角形＝需要注意
    var menuSymbol: String {
        if items.isEmpty { return "terminal" }
        if attentionCount > 0 { return "exclamationmark.triangle.fill" }
        return "terminal.fill"
    }

    var summaryText: String {
        if items.isEmpty { return "目前沒有偵測到 AI 或開發工具在執行。" }
        var text = "目前有 \(mainItems.count) 個 AI／開發工具在執行"
        if !helperItems.isEmpty { text += "，另有 \(helperItems.count) 個背景輔助程序" }
        if attentionCount > 0 {
            text += "，\(attentionCount) 個需要你注意。"
        } else {
            text += "，都沒有特別的風險。"
        }
        return text
    }

    // MARK: 動作

    /// 重新掃描（在背景執行，完成後回到主執行緒更新畫面）。上一次還沒掃完就不重複掃。
    func refresh() {
        if isScanning { return }
        isScanning = true
        queue.async { [weak self] in
            guard let self = self else { return }
            let result = self.watcher.scan()
            DispatchQueue.main.async {
                self.items = result
                self.isScanning = false
                // 已經消失的卡片，不要留著它的確認框、展開狀態
                let alive = Set(result.map { $0.pid })
                if let c = self.confirmingPID, !alive.contains(c) { self.confirmingPID = nil }
                if let f = self.forceOfferPID, !alive.contains(f) { self.forceOfferPID = nil }
                self.expandedPIDs = self.expandedPIDs.intersection(alive)
            }
        }
    }

    func askToStop(_ pid: Int32) {
        confirmingPID = pid
        forceOfferPID = nil
        message = nil
    }

    func cancelStop() {
        confirmingPID = nil
        forceOfferPID = nil
    }

    func toggleDetails(_ pid: Int32) {
        if expandedPIDs.contains(pid) {
            expandedPIDs.remove(pid)
        } else {
            expandedPIDs.insert(pid)
        }
    }

    /// 真的停止。force＝false 先用溫和的方式；沒有成功再問使用者要不要強制。
    func stop(_ item: WatchedItem, force: Bool) {
        let pid = item.pid
        let signature = item.signature
        queue.async { [weak self] in
            guard let self = self else { return }
            let outcome = self.watcher.stop(pid: pid, signature: signature, force: force)
            DispatchQueue.main.async {
                self.confirmingPID = nil
                self.forceOfferPID = nil
                switch outcome {
                case .stopped(let title, let childCount):
                    self.message = childCount > 0
                        ? "已停止「\(title)」（含 \(childCount) 個子程序）。"
                        : "已停止「\(title)」。"
                case .notFound:
                    self.message = "這個程序已經不存在或已變更，請看最新畫面。"
                case .stillRunning:
                    self.message = "還沒結束：它可能正在收尾，或不理會一般的停止請求。"
                    self.forceOfferPID = pid
                case .noPermission:
                    self.message = "沒有權限結束它（可能是別的使用者的程序）。"
                case .refusedSelf:
                    self.message = "為了安全，不能停止包含 Term Procscope 自己（或啟動它的終端機）的程序。"
                }
                self.refresh()
            }
        }
    }
}

// MARK: - 選單列上的小圖示

struct MenuBarLabel: View {
    @ObservedObject var store: WatchStore

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: store.menuSymbol)
            if !store.mainItems.isEmpty {
                Text("\(store.mainItems.count)")
            }
        }
    }
}

// MARK: - 點開後的清單

struct PanelView: View {
    @EnvironmentObject var store: WatchStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Term Procscope")
                .font(.headline)
            Text(store.summaryText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if store.items.isEmpty {
                Text("一切安靜 ✨")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if store.items.count <= 3 {
                cardList
            } else {
                // 卡片多的時候才用捲動，避免清單太長超出螢幕
                ScrollView {
                    cardList
                }
                .frame(height: 480)
            }

            if let message = store.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            HStack {
                Button("立即更新") { store.refresh() }
                    .help("馬上重新掃描一次（平常每 4 秒會自動更新）")
                Spacer()
                Button("結束 Term Procscope") { NSApplication.shared.terminate(nil) }
                    .help("關閉 Term Procscope 自己；它偵測到的工具不會受影響")
            }
        }
        .padding(14)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)   // 面板高度＝內容高度，卡片變少時才會跟著縮回來
    }

    private var cardList: some View {
        VStack(spacing: 10) {
            ForEach(store.mainItems) { item in
                CardView(item: item)
            }
            if !store.helperItems.isEmpty {
                Text("背景輔助程序")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                ForEach(store.helperItems) { item in
                    CardView(item: item)
                }
            }
        }
    }
}

// MARK: - 一張卡片

struct CardView: View {
    @EnvironmentObject var store: WatchStore
    let item: WatchedItem

    private var levelColor: Color {
        switch item.level {
        case 2: return Color.red
        case 1: return Color.orange
        default: return Color.green
        }
    }

    private var stateText: String {
        switch item.state {
        case .busy: return "忙碌中"
        case .idle: return "閒置中"
        case .unknown: return "觀察中…"
        }
    }

    private var portText: String {
        let parts = item.ports.map { "port \($0.port)" + ($0.exposed ? "（區網可連）" : "（僅本機）") }
        return parts.joined(separator: "、")
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(levelColor)
                .frame(width: 5)
            VStack(alignment: .leading, spacing: 6) {
                header
                if !item.about.isEmpty {
                    Text("ℹ️ \(item.about)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !item.folder.isEmpty {
                    Text("📁 \(item.folder)")
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !item.ports.isEmpty {
                    Text("🌐 \(portText)")
                        .font(.callout)
                }
                if item.childCount > 0 {
                    Text("底下還有 \(item.childCount) 個子程序")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(item.notes, id: \.self) { note in
                    Text("⚠️ \(note)")
                        .font(.callout)
                        .foregroundStyle(levelColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                confirmArea
                detailsArea
            }
            .padding(10)
            Spacer(minLength: 0)
        }
        // 卡片只用「內容需要的高度」：左邊的色條是 Rectangle，不限制的話會把卡片撐到跟面板剩餘空間一樣高
        //（例如停掉其中一張卡片後，面板外框還沒縮回來，剩下的那張就會被拉得很高）
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.25), lineWidth: 1))
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("\(item.icon) \(item.title)")
                        .font(.headline)
                    Text(stateText)
                        .font(.caption)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.4), lineWidth: 1))
                        .foregroundStyle(.secondary)
                        .help("比較兩次掃描之間它有沒有在用 CPU：有＝忙碌中，幾乎沒有＝閒置中")
                }
                Text("已執行 \(item.runningText)・\(item.whereText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("停止") { store.askToStop(item.pid) }
                .help("結束這個程式，連同它底下的子程序（會先問你一次）")
        }
    }

    @ViewBuilder
    private var confirmArea: some View {
        if store.confirmingPID == item.pid {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.childCount > 0
                     ? "確定要停止「\(item.title)」嗎？會一併結束底下 \(item.childCount) 個子程序。"
                     : "確定要停止「\(item.title)」嗎？")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("確定停止") { store.stop(item, force: false) }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .help("先用溫和的方式請它結束，讓它有機會存檔收尾")
                    Button("取消") { store.cancelStop() }
                }
            }
            .padding(8)
            .background(Color.red.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        } else if store.forceOfferPID == item.pid {
            VStack(alignment: .leading, spacing: 8) {
                Text("它沒有理會一般的停止請求。要強制結束嗎？（還沒存檔的內容會遺失）")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("強制結束") { store.stop(item, force: true) }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .help("立刻結束，它沒有機會收尾")
                    Button("先不要") { store.cancelStop() }
                }
            }
            .padding(8)
            .background(Color.red.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var detailsArea: some View {
        let open = store.expandedPIDs.contains(item.pid)
        Button(action: { store.toggleDetails(item.pid) }) {
            Text(open ? "▾ 技術細節" : "▸ 技術細節")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("顯示程序編號與完整指令")
        if open {
            VStack(alignment: .leading, spacing: 2) {
                if item.lineage.count > 1 {
                    Text("誰啟動的：\(item.lineage.joined(separator: " → "))")
                }
                Text("PID \(item.pid)")
                Text(item.command)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
