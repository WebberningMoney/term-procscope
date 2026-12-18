# 給 AI 助理（Claude 等）的協作守則

> 這份檔案是寫給「幫忙改這個專案的 AI 助理」看的。每次開始工作前請先讀完並照做。
> 一般使用者不需要看這份，請看 [README](README.md)。

## 1. 開始工作前：先設定 git

在這個專案資料夾執行：

```bash
git config core.hooksPath scripts/git-hooks      # 啟用專案內建的自動檢查
git config commit.gpgsign false                  # 不要自動簽章
git config user.name  "$(git log -1 --format=%an origin/main)"   # 作者＝專案擁有者（Webber Huang）
git config user.email "$(git log -1 --format=%ae origin/main)"
git config termprocscope.owneremail "$(git log -1 --format=%ae origin/main)"
git config core.quotepath false                  # 讓中文檔名正常顯示
```

為什麼：

- **作者必須是專案擁有者**，AI 助理只放在 commit 訊息最後的 `Co-Authored-By:`。
  雲端沙盒的預設 git 身分是 Claude，在擁有者的其他專案曾讓一整串 commit 的作者都變成 Claude，事後得改寫歷史。
- **不要簽章**。沙盒會用它自己的金鑰簽 commit，那把金鑰沒有登記在擁有者的 GitHub 帳號，GitHub 會標成 **Unverified**。
- `scripts/git-hooks/` 的檢查會在 commit 和 push 前擋下上面兩種情況；推送後請再用
  `gh api repos/WebberningMoney/term-procscope/commits --jq '.[0] | .author.login, .commit.verification.reason'` 確認（應為擁有者、`unsigned`）。
- 需要改寫歷史或強制推送時，**一定要先問擁有者**。
- 第一次 commit 時專案還沒有 `origin/main` 可以讀：請改成從擁有者的其他專案（例如 `frame-booster`）最新 commit 的作者資訊取得，
  不要把 email 直接寫進專案檔案。

## 2. 每次改了程式或畫面：一定要重新檢查文件與註解

**每一次**變更程式碼或畫面，都要 review 並更新相關說明。請照這個順序做：

1. **程式註解**：改到的檔案，開頭那段白話說明還正確嗎？改到的函式，註解有沒有過時？
2. **畫面文字**：新增的按鈕有沒有用 `.help(...)` 加上滑鼠停留說明？提示文字是不是白話？
3. **README.md**：每天怎麼用、顏色與警示怎麼判斷、看得到與看不到什麼、名詞小辭典、效果與限制、隱私、常見問題、檔案列表。
   - 畫面有變時，示意圖也要更新：改 `scripts/docs/make_mockups.py` 後重新產生 `docs/images/`。
     **README 一律用示意圖**：真的截圖會露出擁有者電腦裡正在跑的專案名稱、資料夾與指令，不要拿擁有者傳來的截圖放進 README。
     只有擁有者明確提供「用假資料拍的截圖」並同意放上去時，才換成真的截圖（同檔名），並拿掉 README 裡「示意圖」的說明。
4. **docs/ARCHITECTURE.md**：Mermaid 架構圖／流程圖、辨識規則怎麼判斷、用到哪些技術、檔案一覽、設計決定。
   改完圖請確認 GitHub 上能正常顯示（語法錯誤時 GitHub 會顯示錯誤訊息）。
5. **CHANGELOG.md**：在 `[Unreleased]` 記下這次改了什麼（用使用者看得懂的話）。
6. **測試**：在 Mac 上執行 `bash scripts/build.sh && bash scripts/selftest.sh`（安裝時也會自動跑）。
   新增或修改辨識規則（`Sources/Core/Rules.swift`）時，請在 `Sources/CLI/main.swift` 的 `runRulesTest()` 補一個範例。

commit 時如果改了程式卻沒有動到任何文件，`pre-commit` 會擋下來。

## 3. 寫作風格

- 所有文件、註解、畫面文字都用**繁體中文**，而且要**最白話**：讓沒有程式背景的人也能輕鬆看懂。
- 專業名詞第一次出現要解釋，或改用白話說法（例：port →「連接埠（程式用來等別人連線的號碼）」、子程序 →「它啟動的其他小程式」）。
- 判斷與建議一律寫成「可能」「可以試試」，不要把推測寫成定論。
  **沒有在真的 Mac 上量過的數字（耗電、速度、辨識正確率）不要寫成事實。**
- 畫面要簡單乾淨：細節收進「技術細節」或 README。**這個 App 的賣點就是比「活動監視器」更簡單易懂**，
  不要往「一長串表格、CPU／記憶體曲線」的方向加功能。

## 4. 工作方式

- 需求有疑問時，**先跟擁有者釐清再動手寫程式**。
- 這個專案只能在 Mac（macOS 14 以上）上編譯和執行：選單列（SwiftUI／AppKit）和系統工具都是 macOS 內建的，
  雲端沙盒（Linux）**沒辦法編譯 App，也沒辦法測試 `ps`／`lsof` 在 macOS 上的輸出**。修改後要誠實說明「哪些已在 Mac 上驗證、哪些還沒有」，
  並請擁有者雙擊 `安裝.command`（會自動編譯＋自我測試），或讀取 `build/install_log.txt` 確認結果。
- 擁有者的 Mac **只有「命令列開發者工具」，沒有完整 Xcode**：不要用需要 Xcode 外掛的 Swift 巨集
  （SwiftUI 的 `@State`、`@Observable`、`@Bindable`、`#Preview` 等）。狀態請用 `ObservableObject`＋`@Published`＋`@StateObject`。
  （擁有者的 frame-booster 0.1 版第一次實機編譯就是因為 `@State` 失敗。）
- 因為沙盒不能編譯，改 Swift 時要自己多檢查一次：**新加的函式有沒有放在對的型別（class／struct）裡**、呼叫的地方能不能找得到。
- **程式分三塊，不要混在一起**：`Sources/Core/Rules.swift`（只處理文字的辨識規則，不碰電腦）、
  `Sources/Core/Scanner.swift`（讀程序、停止程序）、`Sources/App/App.swift`（畫面）；`Sources/CLI/main.swift` 是命令列版和規則測試。
- **「停止」的安全規則（最重要，不要放寬）**：
  1. 只能停止「掃描得到、而且被辨識成 AI／開發工具」的程序，其他一律拒絕；
  2. 停止前要重新掃描，確認「編號＋指令」和使用者看到的一樣（避免編號被別的程序重用而誤殺）；
  3. 先用溫和的 SIGTERM，沒有結束才由使用者決定要不要強制（SIGKILL）；
  4. 先停子程序、最後才停它自己；
  5. 要停的範圍包含 Term Procscope 自己或啟動它的終端機時，拒絕執行；
  6. 畫面上一定要有「確定要停止嗎？」的確認，並告訴使用者會連帶結束幾個子程序。
- **辨識規則寧可漏列、不要誤列**：系統程式（`/System`、`/usr/libexec`…）、常駐的憑證元件、Claude 桌面 App 自己都要忽略。
  新增規則前先想：這會不會把使用者的系統程式列出來、讓人誤按「停止」？
- **卡片的「白話說明」（`aboutRules`／`aboutByTool`）只看指令文字猜**：用「可能」的語氣，不確定就寧可不寫；
  **不要為了寫得更準去讀程式的設定檔或內容**（那會讓 App 從「只看程序清單」變成「翻使用者的檔案」，隱私承諾要改，先問擁有者）。
  「誰啟動的」只留簡短名稱，不含路徑和參數。
- **擁有者電腦上的真實資料不要寫進專案、GitHub、commit 訊息或任何紀錄**：
  包含實際跑著的專案名稱、資料夾路徑、指令、程序編號、`--debug` 輸出。測試與文件的範例一律用假的
  （`/Users/tester/…`、`yourname`、`my-app`）。擁有者貼來的診斷輸出只用來調整規則，規則和測試範例都要改寫成假的。
- **不在電腦裡存任何東西**：不寫設定檔、不寫紀錄、不記錄指令內容；展開／收起這類畫面狀態只放在記憶體。
- 這個工具**完全不連網**，也不開任何對外的連線。若要新增（例如查更新），先問擁有者，並寫進 README 的「隱私」一節。
- 不可復原的動作（例如解除安裝、停止程序）在 App 和腳本裡都要有確認步驟。
