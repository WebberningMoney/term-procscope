# Term Procscope 是怎麼組成的

> 給想看懂、修改程式，或想藉這個專案學 Swift／macOS 的人。一般使用者請看 [README](../README.md)。
> 下面的圖用 [Mermaid](https://mermaid.js.org/) 寫成，GitHub 會直接顯示成圖；改程式時直接改文字即可。

## 目錄

1. [一張圖看懂](#1-一張圖看懂)
2. [用到哪些技術](#2-用到哪些技術)
3. [程式模組與關係](#3-程式模組與關係)
4. [一次掃描的完整經過（時序圖）](#4-一次掃描的完整經過時序圖)
5. [辨識規則怎麼判斷](#5-辨識規則怎麼判斷)
6. [風險顏色怎麼算](#6-風險顏色怎麼算)
7. [「停止」的安全流程](#7-停止的安全流程)
8. [誰在哪條工作線上跑（並行模型）](#8-誰在哪條工作線上跑並行模型)
9. [安裝與建置流程](#9-安裝與建置流程)
10. [檔案一覽](#10-檔案一覽)
11. [設計決定](#11-設計決定)
12. [想學程式：建議的閱讀順序](#12-想學程式建議的閱讀順序)
13. [還需要更多實機驗證的事](#13-還需要更多實機驗證的事)

---

## 1. 一張圖看懂

```mermaid
flowchart LR
    U(["使用者<br/>瞄選單列圖示／點開看卡片／按停止"]) --> APP["選單列 App<br/>App.swift"]
    U2(["進階使用者<br/>終端機"]) --> CLI["命令列版<br/>CLI/main.swift"]
    APP --> SC
    CLI --> SC
    subgraph SC["ProcessWatcher（Scanner.swift）"]
        direction LR
        PS["ps<br/>所有程序"] --> CL["Rules.classify<br/>是 AI／開發工具嗎？"]
        LS["lsof<br/>port、資料夾"] --> CARD
        CL --> CARD["WatchedItem<br/>一張卡片"]
        CARD --> ST["stop<br/>重新確認 → 送訊號"]
    end
    SYS[("macOS 的程序<br/>（只讀；停止時才送訊號）")] --> PS
    SYS --> LS
    ST -- "SIGTERM／SIGKILL" --> SYS
```

全部用 macOS 內建的指令和框架，**沒有任何第三方套件，也不連網，不把任何東西寫到磁碟**。

---

## 2. 用到哪些技術

| 用途 | 技術 |
|---|---|
| 選單列圖示與彈出清單 | SwiftUI `MenuBarExtra`（`.window` 樣式，macOS 13 以上） |
| 畫面狀態 | `ObservableObject`＋`@Published`＋`@StateObject`（不用 `@State`、`@Observable` 等需要 Xcode 外掛的巨集） |
| 讀所有程序 | `/bin/ps -axww -o pid=,ppid=,tty=,etime=,time=,command=` |
| 讀 port 和資料夾 | `lsof -nP -iTCP -sTCP:LISTEN -Fpn`、`lsof -a -p <pid> -d cwd -Fn` |
| 辨識規則 | `NSRegularExpression`（不分大小寫） |
| 停止程序 | `kill(2)`：先 `SIGTERM`、必要時 `SIGKILL` |
| 背景掃描 | `DispatchQueue`（一條序列佇列）＋ `Timer` |
| 不在 Dock 顯示 | Info.plist 的 `LSUIElement = true` |
| 編譯 | 命令列開發者工具的 `swiftc`，不需要完整 Xcode；`codesign --sign -`（本機簽章） |

---

## 3. 程式模組與關係

```mermaid
flowchart TB
    subgraph Core["Sources/Core（兩邊共用）"]
        R["Rules.swift<br/>辨識規則、風險旗標、文字解析<br/>（只處理文字，不碰電腦）"]
        S["Scanner.swift<br/>Shell（呼叫 ps／lsof）<br/>ProcessTree（親子關係）<br/>ProcessWatcher（掃描、停止）"]
        S --> R
    end
    A["App/App.swift<br/>TermProcscopeApp、WatchStore<br/>PanelView、CardView"] --> S
    A --> R
    C["CLI/main.swift<br/>--scan／--stop／--debug／--rules-test"] --> S
    C --> R
    T["scripts/selftest.sh"] --> C
    T -. "檢查" .-> APPB[("build/TermProcscope.app")]
```

分三塊的原因：**辨識規則只處理文字**，所以可以不開任何程序就用假指令測試（`--rules-test`）；
掃描與停止碰電腦，放在 Scanner；畫面只負責顯示和按鈕，不做任何判斷。

主要型別：

| 型別 | 在哪 | 做什麼 |
|---|---|---|
| `Rules` | Rules.swift | `classify`（是哪種工具）、`assess`（指令裡的風險旗標）、`about`（一句白話說明）、`friendlyName`／`lineage`（誰啟動的）、`parsePSLine`／`parseListening`（讀系統指令的輸出） |
| `ProcInfo` | Rules.swift | 從 `ps` 讀到的一個程序 |
| `WatchedItem` | Rules.swift | 畫面上的一張卡片（含 `signature`，停止時用來確認「還是同一個」；`about` 是白話說明、`lineage` 是誰啟動的） |
| `Shell` | Scanner.swift | 呼叫 `ps`／`lsof`，有逾時保護 |
| `ProcessTree` | Scanner.swift | 找子孫、找祖先 |
| `ProcessWatcher` | Scanner.swift | `scan()` 產生卡片、`stop()` 停止 |
| `WatchStore` | App.swift | 畫面用的狀態（卡片、確認中的是哪一張、展開了哪些細節），每 4 秒重新掃描 |

---

## 4. 一次掃描的完整經過（時序圖）

```mermaid
sequenceDiagram
    autonumber
    participant T as Timer（每 4 秒）
    participant W as WatchStore（主執行緒）
    participant Q as 掃描佇列（背景）
    participant P as ProcessWatcher
    participant OS as ps／lsof
    T->>W: refresh()
    W->>W: 上一次還沒掃完？是就跳過
    W->>Q: async
    Q->>P: scan()
    P->>OS: ps -axww …（所有程序）
    P->>OS: lsof -iTCP -sTCP:LISTEN（所有 port）
    P->>P: Rules.classify 每個程序
    P->>P: 去掉「父程序是同一種工具」的子程序
    P->>OS: lsof -d cwd（新出現的卡片才問資料夾）
    P->>P: 算 port、風險、忙碌／閒置
    P-->>Q: [WatchedItem]
    Q-->>W: 回到主執行緒更新畫面
    W->>W: 清掉已消失卡片的確認框和展開狀態
```

「忙碌／閒置」是比較**兩次掃描之間**這個程序多用了多少 CPU 時間：每秒超過 0.05 秒算忙碌。
所以第一次掃描只能顯示「觀察中」。

---

## 5. 辨識規則怎麼判斷

```mermaid
flowchart TD
    A["一個程序的完整指令"] --> B{"符合「一律忽略」？<br/>HiPKI、Claude 桌面 App、Siri…<br/>或在 /System、/usr/libexec 底下"}
    B -- "是" --> X["不列出"]
    B -- "否" --> C{"路徑在 .app/Contents/MacOS 之類<br/>（桌面 App）？"}
    C -- "否" --> D{"符合 AI 工具規則？<br/>Claude Code、Codex、Gemini CLI、<br/>Aider、Cursor Agent、MCP 伺服器"}
    C -- "是" --> E
    D -- "是" --> AI["列出：AI 工具"]
    D -- "否" --> E{"第一個字是 node／python／ruby／<br/>php／deno／bun／java／go<br/>而且指令像腳本或開發伺服器？"}
    E -- "是" --> DEV["列出：開發用程式"]
    E -- "否" --> X
```

規則都在 `Rules.swift`：`ignoreByName`、`ignoreSystemPath`、`desktopAppPath`、`aiRules`、`runtimeToken`、`devHint`。
**原則是寧可漏列，也不要誤列**：誤列系統程式，可能讓人誤按「停止」。

最上層才有卡片：如果一個程序的**父程序是同一種工具**（而且自己不是背景輔助程序），它只算父程序的子程序，不另外列一張。
背景輔助程序（`daemon`、`--bg-pty-host`、`--bg-spare`）會另外歸在「背景輔助程序」區。

### 白話說明（`about`）與誰啟動的（`lineage`）

兩個都是為了讓人「看得懂這張卡片是什麼」，而且**都不增加讀取範圍**：

- **`about`**：`Rules.about(command, toolName:)` 先依序比對 `aboutRules`（具體的，例如 `http.server`、ChatGPT App 裡的 `server.mjs`），都沒有符合才用 `aboutByTool`（依工具名稱的一般說明）。
  只看指令文字猜，所以文字用「可能」或描述一般用途；沒有合適說明就是空字串，畫面不顯示。
- **`lineage`**：`Scanner` 用 `ProcessTree.ancestors` 沿著 `ps` 已經讀到的父程序往上找，再由 `Rules.friendlyName` 把每一層整理成簡短名稱：
  `.app` 裡的程式顯示成 `X.app`（巢狀的寫成 `Y.app（在 X.app 裡）`，在 App 裡跑的腳本用腳本名稱），其他用 `shortName`。
  只留名稱、不含路徑和參數（參數裡可能有使用者名稱）；超過 5 層只留最近的，前面加「…」。

```mermaid
flowchart LR
    PS["ps 讀到的程序清單"] --> ANC["往上找父程序<br/>ProcessTree.ancestors"]
    ANC --> FN["每一層取簡短名稱<br/>Rules.friendlyName"]
    FN --> LIN["誰啟動的<br/>ChatGPT.app → CodexCLI.app → server.mjs"]
    CMD["這個程序的指令文字"] --> AB["Rules.about<br/>aboutRules → aboutByTool"]
    AB --> TXT["ℹ️ 一句白話說明（或空白）"]
```

---

## 6. 風險顏色怎麼算

```mermaid
flowchart LR
    A["指令旗標<br/>computer-use／自動模式／--yolo…"] --> L
    B["連接埠對區網開放<br/>（不是 127.0.0.1 或 ::1）"] --> L
    C["AI 工具連續跑超過 1 天<br/>（背景輔助除外）"] --> L
    D["--allowed-tools"] --> L
    L["取最嚴重的一個"] --> G["🟢 0 沒有特別風險"]
    L --> Y["🟡 1 要留意"]
    L --> R["🔴 2 需要注意"]
```

| 條件 | 等級 |
|---|---|
| 指令有 `computer-use`、自動執行旗標（`--permission-mode auto`、`--full-auto`、`--yolo`…）、port 對區網開放 | 紅（2） |
| 指令有 `--allowed-tools`、AI 工具連續跑超過 1 天 | 黃（1） |
| 以上都沒有 | 綠（0） |

每個旗標都有對應的白話警示，寫在 `Rules.riskFlags`。顏色只是「提醒你看一眼」，不是安全評分。

---

## 7. 「停止」的安全流程

```mermaid
sequenceDiagram
    autonumber
    actor U as 使用者
    participant V as 卡片畫面
    participant W as WatchStore
    participant P as ProcessWatcher
    participant OS as macOS
    U->>V: 按「停止」
    V->>U: 確定要停止嗎？會連帶結束 N 個子程序
    U->>V: 確定停止
    V->>W: stop(item, force: false)
    W->>P: stop(pid, signature, force)
    P->>P: 重新 scan()：還在清單裡、而且「編號＋指令」沒變？
    alt 不在清單或指令變了
        P-->>W: notFound（拒絕）
    else 要停的範圍包含 Term Procscope 自己或祖先
        P-->>W: refusedSelf（拒絕）
    else
        P->>OS: 先對子孫送 SIGTERM，最後才對它自己送
        P->>P: 最多等 2 秒看有沒有結束
        alt 結束了
            P-->>W: stopped
        else 還在
            P-->>W: stillRunning
            W->>V: 問「要強制結束嗎？」
            U->>V: 強制結束
            V->>W: stop(item, force: true)
            W->>P: （同上流程，改送 SIGKILL）
        end
    end
```

安全規則（`CLAUDE.md` 第 4 節也有）：只能停止清單上的程序；停止前用「編號＋指令」再確認一次，避免編號被別的程序重用而誤殺；
先溫和、再由使用者決定要不要強制；先停子程序、最後才停自己；絕不停止包含 Term Procscope 自己或啟動它的終端機的範圍。

---

## 8. 誰在哪條工作線上跑（並行模型）

```mermaid
flowchart LR
    M["主執行緒<br/>畫面、WatchStore 的 @Published"] -- "async（掃描／停止）" --> Q["序列佇列<br/>io.github.webberningmoney.termprocscope.scan<br/>ProcessWatcher 只在這條線上被呼叫"]
    Q -- "DispatchQueue.main.async<br/>（結果）" --> M
    Q --> SH["Process（ps／lsof）<br/>逾時 8～10 秒就強制結束"]
```

`ProcessWatcher` 內有「上一次的 CPU 時間」「資料夾快取」這些可變的資料，**不是執行緒安全的**，
所以掃描和停止都送進同一條序列佇列，一次只做一件事。

---

## 9. 安裝與建置流程

```mermaid
flowchart TD
    A["雙擊 安裝.command"] --> B{"macOS ≥ 14？"}
    B -- "否" --> X1["說明原因並停止"]
    B -- "是" --> C["scripts/build.sh"]
    C --> C1{"有 Swift 編譯器？"}
    C1 -- "否" --> X2["跳出「命令列開發者工具」安裝視窗<br/>裝好後再雙擊一次"]
    C1 -- "是" --> C2["swiftc 編譯命令列版<br/>build/term-procscope"]
    C2 --> C3["swiftc 編譯選單列版<br/>（在系統暫存資料夾組裝）"]
    C3 --> C4["iconutil 產生圖示<br/>清掉擴充屬性、codesign 本機簽章<br/>再搬回 build/TermProcscope.app"]
    C4 --> D["scripts/selftest.sh<br/>1. 辨識規則測試<br/>2. 假的 Claude／網頁伺服器／sleep 的偵測<br/>3. 停止（含子程序、頑固程序）<br/>4. App 外殼檢查"]
    D --> D1{"全部通過？"}
    D1 -- "否" --> X3["不安裝，<br/>保留 build/install_log.txt"]
    D1 -- "是" --> E["複製到「應用程式」並打開"]
```

---

## 10. 檔案一覽

| 檔案 | 做什麼 |
|---|---|
| `Sources/Core/Rules.swift` | 辨識規則、風險旗標、文字解析（`ps`／`lsof` 輸出、時間、時長） |
| `Sources/Core/Scanner.swift` | 呼叫系統指令、整理卡片、停止程序 |
| `Sources/App/App.swift` | 選單列 App：`WatchStore`、清單、卡片 |
| `Sources/CLI/main.swift` | 命令列版；`--rules-test` 的測試範例都在這裡 |
| `Resources/Info.plist` | App 資料；`LSUIElement`＝只在選單列顯示 |
| `scripts/build.sh` | 編譯、組成 App、簽章 |
| `scripts/selftest.sh` | 自我測試（會開假的程序） |
| `scripts/git-hooks/` | 作者／簽章／文件同步檢查 |
| `scripts/docs/make_icon.py`、`make_mockups.py` | 產生 App 圖示、README 示意圖 |
| `安裝.command`、`解除安裝.command` | 給一般使用者雙擊 |

---

## 11. 設計決定

- **為什麼不是活動監視器那種表格？** 目標讀者是「想知道 AI 工具在做什麼、要不要擔心」的人，不是要找哪個程序吃掉記憶體的人。
  所以只顯示 AI 與開發工具，用白話卡片、用顏色提醒，細節收進「技術細節」。
- **為什麼用 `ps`／`lsof`，而不是直接呼叫系統函式庫？** 輸出是純文字，可以用假資料寫測試；`ps`／`lsof` 在 macOS 上就有，不需要額外權限設定。
  代價是每次掃描要開兩個小程序（`lsof` 比較慢），所以資料夾只對新出現的卡片查一次並快取。
- **為什麼辨識規則是文字比對？** 簡單、可預期、容易測試和擴充。代價是新工具或改名會漏掉；`--debug` 就是用來快速補規則的。
- **為什麼 `stop()` 要重新掃描、比對「編號＋指令」？** 使用者看到卡片到按下按鈕之間，程序可能已經結束，編號被別的程序重用。不確認就送訊號，可能誤殺。
- **為什麼停止要先子後父？** 先停父程序，子程序會變成孤兒繼續跑；先停子程序再停父程序，才收得乾淨。
- **為什麼白話說明用內建規則，而不是去讀程式的設定檔？** 例如 ChatGPT App 的外掛資料夾裡有說明檔，讀了會更準，但那會讓 App 從「只看程序清單」變成「會翻你家目錄裡的檔案」，
  隱私承諾（只讀 `ps`／`lsof`）就要改，風險也變大。所以只看指令文字、用「可能」的語氣，寧可說得少，也不要說得太肯定。
- **為什麼「誰啟動的」只留簡短名稱？** 完整指令可能含使用者名稱、專案名稱；簡短名稱已經足夠回答「它是被誰帶起來的」，而且不會因為截圖分享而洩漏資料。
- **為什麼忙碌／閒置要比兩次？** `ps` 的 CPU 時間是從啟動累積到現在的總數，單看一次分不出「現在」在不在忙。
- **為什麼不存任何設定？** 沒有需要記住的東西，也就不會有隱私問題；展開狀態放在記憶體，關掉就沒了。
- **為什麼選單列圖示不用顏色？** macOS 選單列的圖示會被系統統一成單色（跟著淺色／深色模式），所以用「形狀」（空心／實心／三角形）和數字表達狀況。

---

## 12. 想學程式：建議的閱讀順序

1. `Sources/Core/Rules.swift`：先看開頭的白話說明和 `classify`，這是整個專案的核心，而且只處理文字，最好讀。
2. `Sources/CLI/main.swift` 的 `runRulesTest()`：看測試範例，就知道每條規則想抓什麼、不想抓什麼。
3. `Sources/Core/Scanner.swift`：`Shell.run` → `ProcessWatcher.scan()` → `stop()`。
4. `Sources/App/App.swift`：`WatchStore`（狀態）→ `PanelView` → `CardView`。
5. `scripts/selftest.sh`：看自我測試怎麼用「假的」程序驗證偵測和停止。

---

## 13. 還需要更多實機驗證的事

雲端沙盒是 Linux，沒有 Swift 編譯器，所以這個專案只能在 Mac 上驗證。

**已在一台 Apple silicon 的 Mac（macOS 27）上確認的事**

- 能用 `xcrun swiftc` 編譯（命令列版與選單列版）。
- 自我測試（`scripts/selftest.sh`）全部通過：辨識規則、偵測（假的 Claude、網頁伺服器、普通 sleep）、停止（含連帶停止子程序、頑固程序要強制）、App 外殼檢查。
  這同時間接驗證了：macOS 版 `ps`／`lsof` 的輸出格式能被程式讀懂，以及內建 bash、BSD 工具在安裝腳本裡能運作。
- 擁有者用眼睛確認：選單列圖示出現、點開後的清單、一張紅色風險卡片（對區網開放）、「停止」的確認流程。
- 擁有者用眼睛確認：停掉其中一張卡片後，剩下的卡片大小正常、面板高度會縮回來；自我測試結束後不會再留下假的網頁伺服器卡片。
- 擁有者用眼睛確認：卡片上的 ℹ️ 白話說明與技術細節裡的「誰啟動的」，在 `http.server`（由 Terminal 啟動）和 ChatGPT 桌面 App 內建的 `server.mjs` 兩種卡片上都正常。

**還沒驗證的事**

- 卡片很多（超過 3 張）時，捲動區域的高度是否合適。
- 每 4 秒掃描一次對電量和 CPU 的實際影響（沒有量過，所以文件不寫「很省」）。
- 真實的 AI 工具（Claude Code、Codex 等）的指令列寫法：自我測試只用了「假的」程序，新版或不同安裝方式可能漏列。
- Intel 的 Mac，以及 macOS 14～26。
- 點開面板時，系統紀錄裡有一則關於畫面排版的警告（`layoutSubtreeIfNeeded`）。畫面看起來正常，但還沒查清楚它會不會在別的版本造成問題。

要幫忙驗證：在 Mac 上雙擊 `安裝.command`，把 `build/install_log.txt` 回報到 Issues（貼之前請先檢查有沒有不想公開的資料）。
