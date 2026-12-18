"""make_mockups.py — 產生 README 用的「示意圖」（docs/images/*.png）。

白話說明：
  App 只能在 Mac 上執行，雲端沙盒拍不到真的截圖，所以先用網頁（HTML／CSS）畫出長得像 App 的畫面，
  再用無頭 Chrome 拍成 PNG。每張圖右上角都有橘色「示意圖」標籤。
  圖裡的資料夾名稱、指令全部是假的範例（專案裡不放任何真實電腦上的資料）。
  之後在 Mac 上拍到「用假資料」的真截圖並經擁有者同意時，才換掉 docs/images/ 裡的同名檔案。

  畫面文字改了（例如 Sources/App/App.swift 的卡片文字），請一起改這裡再重新產生。

用法（開發用，需要 Python、playwright 和 Google Chrome）：
  python3 scripts/docs/make_mockups.py docs/images
"""
import asyncio
import pathlib
import sys

from playwright.async_api import async_playwright

OUT = pathlib.Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

CSS = """
* { box-sizing: border-box; }
body { margin: 0; padding: 26px; display: inline-block; background: #cfd6e0;
       font-family: 'Noto Sans CJK TC', 'PingFang TC', -apple-system, sans-serif; -webkit-font-smoothing: antialiased; }
.stage { position: relative; }
.badge { position: absolute; right: 8px; top: 6px; background: rgba(255,149,0,.95); color: #fff; font-size: 12px;
         font-weight: 700; padding: 3px 10px; border-radius: 10px; letter-spacing: 1px; z-index: 9; }
.bar { width: 440px; height: 26px; background: rgba(245,245,247,.92); border-radius: 8px 8px 0 0; display: flex;
       align-items: center; justify-content: flex-end; gap: 14px; padding: 0 14px; font-size: 12.5px; color: #222; }
.bar .item { display: flex; gap: 3px; align-items: center; }
.bar .sel { background: rgba(0,0,0,.14); border-radius: 5px; padding: 1px 6px; }
.pop { width: 440px; background: #f6f6f8; border-radius: 0 0 14px 14px; padding: 14px; color: #1d1d1f;
       box-shadow: 0 16px 40px rgba(0,0,0,.25), 0 0 0 .5px rgba(0,0,0,.2); }
.pop h1 { font-size: 15px; margin: 0 0 3px; }
.pop .sum { font-size: 12.5px; color: #6e6e73; margin-bottom: 12px; line-height: 1.5; }
.card { display: flex; background: #fff; border: 1px solid #dcdce0; border-radius: 10px; overflow: hidden; margin-bottom: 10px; }
.card .lv { width: 5px; flex: none; }
.card .body { padding: 10px; flex: 1; min-width: 0; }
.red { background: #ff3b30; } .orange { background: #ff9500; } .green { background: #34c759; }
.top { display: flex; justify-content: space-between; align-items: flex-start; }
.title { font-size: 14.5px; font-weight: 700; display: flex; gap: 6px; align-items: center; }
.pill { font-size: 11px; font-weight: 400; color: #6e6e73; border: 1px solid #c4c4c8; border-radius: 8px; padding: 0 7px; }
.sub { font-size: 11.5px; color: #6e6e73; margin-top: 2px; }
.row { font-size: 12.5px; margin-top: 6px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.warn { font-size: 12.5px; margin-top: 6px; }
.warn.r { color: #ff3b30; } .warn.o { color: #ff9500; }
.btn { font-size: 12.5px; padding: 2px 12px; border-radius: 6px; background: #fff; border: 1px solid #c9c9cd; flex: none; }
.btn.red { background: #ff3b30; color: #fff; border-color: #ff3b30; }
.confirm { margin-top: 10px; background: rgba(255,59,48,.09); border-radius: 8px; padding: 8px; font-size: 12.5px; }
.confirm .bs { display: flex; gap: 8px; margin-top: 8px; }
.det { font-size: 11.5px; color: #6e6e73; margin-top: 8px; }
.about { font-size: 12px; color: #6e6e73; margin-top: 6px; line-height: 1.45; }
.detbox { font-size: 11.5px; color: #6e6e73; margin-top: 4px; line-height: 1.5; word-break: break-all; }
.detbox .mono { font-family: ui-monospace, Menlo, monospace; font-size: 11px; display: block; margin-top: 3px; }
.foot { display: flex; justify-content: space-between; border-top: 1px solid #dcdce0; padding-top: 10px; margin-top: 4px; }
.states { display: flex; gap: 18px; background: rgba(245,245,247,.95); padding: 16px 20px; border-radius: 12px; }
.st { width: 150px; text-align: center; font-size: 12px; color: #444; line-height: 1.5; }
.st .ic { font-size: 22px; height: 30px; }
.st .cap { background: #fff; border-radius: 6px; padding: 3px 6px; margin-bottom: 6px; display: inline-block; }
.desk { width: 760px; height: 400px; border-radius: 12px; overflow: hidden; position: relative;
        background: linear-gradient(160deg,#8fb4e8,#c9b8ea 55%,#f2c7c0); box-shadow: 0 10px 30px rgba(0,0,0,.2); }
.mbar { height: 28px; background: rgba(245,245,247,.9); display: flex; align-items: center; gap: 16px; padding: 0 14px;
        font-size: 12.5px; color: #222; }
.mbar .sp { flex: 1; }
.mbar .ours { position: relative; display: flex; align-items: center; gap: 3px; padding: 0 6px; border-radius: 6px;
              outline: 3px solid #ff3b30; outline-offset: 1px; }
.note { position: absolute; background: #fff; border-radius: 10px; padding: 8px 12px; font-size: 13px; line-height: 1.5;
        box-shadow: 0 4px 14px rgba(0,0,0,.18); color: #1d1d1f; }
.note b { color: #ff3b30; }
.arrow { position: absolute; width: 2px; background: #ff3b30; }
.dock { position: absolute; left: 50%; bottom: 14px; transform: translateX(-50%); display: flex; gap: 10px;
        background: rgba(255,255,255,.45); padding: 8px 12px; border-radius: 16px; }
.dock i { width: 44px; height: 44px; border-radius: 11px; background: rgba(60,60,67,.45); display: block; }
.dock .ghost { width: 44px; height: 44px; border-radius: 11px; border: 2px dashed #ff3b30; display: flex; align-items: center;
               justify-content: center; color: #ff3b30; font-size: 22px; font-weight: 700; background: rgba(255,255,255,.5); }
.scope { display: flex; gap: 16px; width: 760px; }
.col { flex: 1; background: #f6f6f8; border-radius: 12px; padding: 16px 18px; box-shadow: 0 6px 20px rgba(0,0,0,.15); }
.col h2 { margin: 0 0 4px; font-size: 16px; }
.col .hint { font-size: 12px; color: #6e6e73; margin-bottom: 10px; }
.col ul { list-style: none; margin: 0; padding: 0; }
.col li { font-size: 13.5px; padding: 6px 0; border-top: 1px solid #e3e3e7; line-height: 1.45; }
.col li small { display: block; color: #6e6e73; font-size: 11.5px; }
.yes h2 { color: #1f9d4a; } .no h2 { color: #8e8e93; }
"""

TERM = '<svg width="18" height="18" viewBox="0 0 24 24"><rect x="2" y="4" width="20" height="16" rx="3.5" fill="{bg}" stroke="#222" stroke-width="1.8"/><path d="M6.5 9.5l3.2 2.5-3.2 2.5" fill="none" stroke="{fg}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><path d="M12 15h5" stroke="{fg}" stroke-width="1.8" stroke-linecap="round"/></svg>'
EYE_OPEN = TERM.replace("{bg}", "none").replace("{fg}", "#222")
EYE_FILL = TERM.replace("{bg}", "#222").replace("{fg}", "#f6f6f8")
WARN = '<svg width="18" height="18" viewBox="0 0 24 24"><path d="M12 3l10 18H2z" fill="#222"/><rect x="11" y="9" width="2" height="6" fill="#f6f6f8"/><rect x="11" y="16.5" width="2" height="2" fill="#f6f6f8"/></svg>'


def card(level, icon, title, state, sub, rows, warns, extra="", about="", details=""):
    ws = "".join(f'<div class="warn {"r" if level == "red" else "o"}">⚠️ {w}</div>' for w in warns)
    rs = "".join(f'<div class="row">{r}</div>' for r in rows)
    ab = f'<div class="about">ℹ️ {about}</div>' if about else ""
    det = f'<div class="det">▾ 技術細節</div><div class="detbox">{details}</div>' if details else '<div class="det">▸ 技術細節</div>'
    return f"""<div class="card"><div class="lv {level}"></div><div class="body">
      <div class="top"><div><div class="title">{icon} {title}<span class="pill">{state}</span></div>
      <div class="sub">{sub}</div></div><div class="btn">停止</div></div>{ab}{rs}{ws}{extra}
      {det}</div></div>"""


# 白話說明：和 Sources/Core/Rules.swift 的 aboutByTool／aboutRules 保持一致
ABOUT_CLAUDE = "Anthropic 的命令列 AI 助理，可以在你指定的資料夾裡讀寫檔案、執行指令（要看它的權限設定）。"
ABOUT_HTTP = "Python 內建的簡易網頁伺服器，常用來臨時分享資料夾；連得到它的人都看得到那個資料夾的內容。"
ABOUT_CHATGPT = "可能是 ChatGPT 桌面 App 內建的輔助程式（Codex 的工具伺服器）；平常閒置，等 App 呼叫它。"


CLAUDE = card("red", "🤖", "Claude Code", "閒置中", "已執行 2 天 3 小時・背景（沒有 Terminal 視窗）",
              ["📁 /Users/yourname/projects/my-app", '<span style="color:#6e6e73;font-size:11.5px">底下還有 2 個子程序</span>'],
              ["可操作你的電腦畫面（截圖、點擊、打字）", "自動執行模式：做事前不會逐一問你"], about=ABOUT_CLAUDE)
SERVER = card("red", "🖥️", "http.server", "閒置中", "已執行 21 秒・Terminal 分頁 ttys001",
              ["📁 /Users/yourname/Desktop", "🌐 port 9000（區網可連）"], ["對區網開放：同一個 Wi-Fi 的其他裝置也連得到"], about=ABOUT_HTTP)
MOCK = card("green", "🖥️", "mock-server.js", "忙碌中", "已執行 8 分鐘・Terminal 分頁 ttys002",
            ["📁 /Users/yourname/projects/my-app", "🌐 port 8900（僅本機）"], [])
CONFIRM = """<div class="confirm">確定要停止「Claude Code」嗎？會一併結束底下 2 個子程序。
  <div class="bs"><div class="btn red">確定停止</div><div class="btn">取消</div></div></div>"""
CLAUDE_CONFIRM = card("red", "🤖", "Claude Code", "閒置中", "已執行 2 天 3 小時・背景（沒有 Terminal 視窗）",
                      ["📁 /Users/yourname/projects/my-app", '<span style="color:#6e6e73;font-size:11.5px">底下還有 2 個子程序</span>'],
                      ["可操作你的電腦畫面（截圖、點擊、打字）", "自動執行模式：做事前不會逐一問你"], CONFIRM, about=ABOUT_CLAUDE)


DETAIL = card("green", "🖥️", "server.mjs", "閒置中", "已執行 15 分鐘・背景（沒有 Terminal 視窗）",
              ["📁 /Users/yourname/.example/tools"], [], about=ABOUT_CHATGPT,
              details="誰啟動的：ChatGPT.app → CodexCLI.app（在 ChatGPT.app 裡） → server.mjs<br>PID 12345"
                      '<span class="mono">/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node ./server.mjs --interaction-client-id local-chatgpt:xxxxxxxx</span>')


def panel(cards, summary, sym):
    return f"""<div class="stage"><div class="badge" style="top:38px">示意圖</div>
    <div class="bar"><span>Wi-Fi</span><span>🔋</span><span class="item sel">{sym}<b>{summary[0]}</b></span><span>週一 15:30</span></div>
    <div class="pop"><h1>Term Procscope</h1><div class="sum">{summary[1]}</div>{cards}
    <div class="foot"><div class="btn">立即更新</div><div class="btn">結束 Term Procscope</div></div></div></div>"""


STATES = f"""<div class="stage"><div class="badge">示意圖</div><div class="states">
 <div class="st"><div class="cap"><span class="item">{EYE_OPEN}</span></div><div class="ic"></div>空心終端機<br>沒偵測到任何工具</div>
 <div class="st"><div class="cap"><span class="item">{EYE_FILL}<b style="font-size:12px"> 1</b></span></div><div class="ic"></div>實心終端機＋數字<br>有工具在跑，沒有特別風險</div>
 <div class="st"><div class="cap"><span class="item">{WARN}<b style="font-size:12px"> 3</b></span></div><div class="ic"></div>警告三角形＋數字<br>至少一個需要你注意</div>
</div></div>"""

WHERE = f"""<div class="stage"><div class="badge" style="top:40px">示意圖</div><div class="desk">
  <div class="mbar"><b>Finder</b><span>檔案</span><span>編輯</span><span>顯示</span><span class="sp"></span>
    <span>Wi-Fi</span><span>🔋</span><span class="ours">{EYE_OPEN}</span><span>週一 15:30</span></div>
  <div class="arrow" style="left:612px;top:34px;height:62px"></div>
  <div class="note" style="left:430px;top:96px;width:300px"><b>① 圖示在這裡</b>：螢幕最上方的選單列。<br>點它，才會往下展開清單。</div>
  <div class="note" style="left:60px;top:160px;width:300px"><b>② 打開之後不會跳出視窗</b>。<br>桌面看起來和平常一模一樣，它安靜地在選單列工作。</div>
  <div class="dock"><i></i><i></i><i></i><i></i><div class="ghost">✕</div></div>
  <div class="note" style="left:395px;top:226px;width:290px;font-size:12.5px"><b>③ Dock 裡也不會有它</b><br>（紅色虛線框就是它「不會出現」的位置）</div>
  <div class="arrow" style="left:488px;top:278px;height:46px"></div>
</div></div>"""

SCOPE = """<div class="stage"><div class="badge">示意圖</div><div class="scope">
 <div class="col yes"><h2>✅ 會列出來</h2><div class="hint">被辨識成 AI 或開發工具的程式</div><ul>
  <li>AI 工具<small>Claude Code、Codex、Gemini CLI、Aider、Cursor Agent</small></li>
  <li>MCP 伺服器<small>給 AI 工具接外部功能的小程式</small></li>
  <li>開發用的程式<small>用 node、python、ruby、php 等跑起來的腳本或伺服器</small></li>
  <li>它們啟動的子程序<small>停止時會一起收乾淨</small></li></ul></div>
 <div class="col no"><h2>🚫 不會列出來</h2><div class="hint">寧可漏列，也不要誤列</div><ul>
  <li>macOS 的系統程式<small>例如 /System 底下的東西</small></li>
  <li>一般指令<small>例如 ls、sleep、vim</small></li>
  <li>桌面 App 與網頁版 AI<small>例如 Claude 桌面 App、瀏覽器裡的 AI 聊天</small></li>
  <li>CPU／記憶體曲線<small>想看整台電腦，請用「活動監視器」</small></li></ul></div>
</div></div>"""

PAGES = {
    "panel.png": panel(CLAUDE + SERVER + MOCK, ("3", "目前有 3 個 AI／開發工具在執行，2 個需要你注意。"), WARN),
    "stop-confirm.png": panel(CLAUDE_CONFIRM, ("1", "目前有 1 個 AI／開發工具在執行，1 個需要你注意。"), WARN),
    "menubar-states.png": STATES,
    "details.png": panel(DETAIL, ("1", "目前有 1 個 AI／開發工具在執行，都沒有特別的風險。"), EYE_FILL),
    "where-it-lives.png": WHERE,
    "scope.png": SCOPE,
}


async def main():
    async with async_playwright() as p:
        browser = await p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        page = await browser.new_page(device_scale_factor=2)
        for name, html in PAGES.items():
            await page.set_content(f"<html><head><meta charset='utf-8'><style>{CSS}</style></head><body>{html}</body></html>")
            await page.wait_for_timeout(200)
            await page.locator("body").screenshot(path=str(OUT / name))
            print("已產生", OUT / name)
        await browser.close()


asyncio.run(main())
