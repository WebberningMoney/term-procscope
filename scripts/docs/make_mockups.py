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
.foot { display: flex; justify-content: space-between; border-top: 1px solid #dcdce0; padding-top: 10px; margin-top: 4px; }
.states { display: flex; gap: 18px; background: rgba(245,245,247,.95); padding: 16px 20px; border-radius: 12px; }
.st { width: 150px; text-align: center; font-size: 12px; color: #444; line-height: 1.5; }
.st .ic { font-size: 22px; height: 30px; }
.st .cap { background: #fff; border-radius: 6px; padding: 3px 6px; margin-bottom: 6px; display: inline-block; }
"""

TERM = '<svg width="18" height="18" viewBox="0 0 24 24"><rect x="2" y="4" width="20" height="16" rx="3.5" fill="{bg}" stroke="#222" stroke-width="1.8"/><path d="M6.5 9.5l3.2 2.5-3.2 2.5" fill="none" stroke="{fg}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><path d="M12 15h5" stroke="{fg}" stroke-width="1.8" stroke-linecap="round"/></svg>'
EYE_OPEN = TERM.replace("{bg}", "none").replace("{fg}", "#222")
EYE_FILL = TERM.replace("{bg}", "#222").replace("{fg}", "#f6f6f8")
WARN = '<svg width="18" height="18" viewBox="0 0 24 24"><path d="M12 3l10 18H2z" fill="#222"/><rect x="11" y="9" width="2" height="6" fill="#f6f6f8"/><rect x="11" y="16.5" width="2" height="2" fill="#f6f6f8"/></svg>'


def card(level, icon, title, state, sub, rows, warns, extra=""):
    ws = "".join(f'<div class="warn {"r" if level == "red" else "o"}">⚠️ {w}</div>' for w in warns)
    rs = "".join(f'<div class="row">{r}</div>' for r in rows)
    return f"""<div class="card"><div class="lv {level}"></div><div class="body">
      <div class="top"><div><div class="title">{icon} {title}<span class="pill">{state}</span></div>
      <div class="sub">{sub}</div></div><div class="btn">停止</div></div>{rs}{ws}{extra}
      <div class="det">▸ 技術細節</div></div></div>"""


CLAUDE = card("red", "🤖", "Claude Code", "閒置中", "已執行 2 天 3 小時・背景（沒有 Terminal 視窗）",
              ["📁 /Users/yourname/projects/my-app", '<span style="color:#6e6e73;font-size:11.5px">底下還有 2 個子程序</span>'],
              ["可操作你的電腦畫面（截圖、點擊、打字）", "自動執行模式：做事前不會逐一問你"])
SERVER = card("red", "🖥️", "http.server", "閒置中", "已執行 21 秒・Terminal 分頁 ttys001",
              ["📁 /Users/yourname/Desktop", "🌐 port 9000（區網可連）"], ["對區網開放：同一個 Wi-Fi 的其他裝置也連得到"])
MOCK = card("green", "🖥️", "mock-server.js", "忙碌中", "已執行 8 分鐘・Terminal 分頁 ttys002",
            ["📁 /Users/yourname/projects/my-app", "🌐 port 8900（僅本機）"], [])
CONFIRM = """<div class="confirm">確定要停止「Claude Code」嗎？會一併結束底下 2 個子程序。
  <div class="bs"><div class="btn red">確定停止</div><div class="btn">取消</div></div></div>"""
CLAUDE_CONFIRM = card("red", "🤖", "Claude Code", "閒置中", "已執行 2 天 3 小時・背景（沒有 Terminal 視窗）",
                      ["📁 /Users/yourname/projects/my-app", '<span style="color:#6e6e73;font-size:11.5px">底下還有 2 個子程序</span>'],
                      ["可操作你的電腦畫面（截圖、點擊、打字）", "自動執行模式：做事前不會逐一問你"], CONFIRM)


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

PAGES = {
    "panel.png": panel(CLAUDE + SERVER + MOCK, ("3", "目前有 3 個 AI／開發工具在執行，2 個需要你注意。"), WARN),
    "stop-confirm.png": panel(CLAUDE_CONFIRM, ("1", "目前有 1 個 AI／開發工具在執行，1 個需要你注意。"), WARN),
    "menubar-states.png": STATES,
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
