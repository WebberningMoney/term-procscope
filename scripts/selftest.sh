#!/bin/bash
# selftest.sh — 自我測試。安裝時會自動執行；不通過就不會安裝。
#
# 做四件事（全部只在本機，不連網；會暫時開幾個「假的」程序來測，測完自動收掉）：
#   1. 辨識規則：用一組假的指令範例，檢查「哪些算 AI／開發工具、哪些不算」「權限警示」「讀 ps／lsof 文字」都正確
#   2. 偵測：開一個假的 Claude（自動模式、底下有子程序）、一個對區網開放的網頁伺服器、一個普通的 sleep，
#      確認前兩個被列出（而且風險是紅色），普通的 sleep 不會被列出
#   3. 停止：確認「沒被列出的程序」停不掉；假的 Claude 能連子程序一起停掉；
#      不理會溫和停止的程序，要加 --force 才停得掉
#   4. App 外殼：確認 build/TermProcscope.app 的基本資料格式正確、有簽章
#
# 假的程序都放在系統暫存資料夾裡，名稱是 claude；它們不會做任何事，只是睡覺。

cd "$(dirname "$0")/.."
BIN="build/term-procscope"
APP="build/TermProcscope.app"
[ -x "$BIN" ] || { echo "❌ 找不到 ${BIN}，請先編譯（scripts/build.sh）"; exit 1; }

ok=1
pass() { echo "✔ $1"; }
fail() { echo "❌ $1"; ok=0; }
has() { grep -q -F -- "$2" <<<"$1"; }   # has "<文字>" "<要找的片段>"
# 還活著＝程序存在，而且不是「已結束但還沒被回收」的殭屍狀態（Z）
alive() {
    local st
    st=$(ps -o stat= -p "$1" 2>/dev/null)
    [ -n "$st" ] && [ "${st#Z}" = "$st" ]
}

# ---------- 1. 辨識規則 ----------
echo "── 測試 1：辨識規則（用假的指令範例）──"
out=$("$BIN" --rules-test); rc=$?
grep '^❌' <<<"$out"
tail -n 1 <<<"$out"
[ $rc -eq 0 ] || ok=0

# ---------- 準備假的程序 ----------
T=$(mktemp -d "${TMPDIR:-/tmp}/termprocscope-selftest.XXXXXX")
cleanup() {
    # 先收掉「自己啟動的」假程序（用編號，不靠指令文字去找：網頁伺服器和 sleep 的指令列裡沒有暫存資料夾路徑）
    kill ${CL:-} ${CHILD:-} ${DECOY:-} ${WEB:-} ${STUBBORN:-} 2>/dev/null
    pkill -f "$T" 2>/dev/null      # 其餘指令裡含有暫存資料夾路徑的（假的 claude 腳本）
    sleep 0.3
    kill -9 ${CL:-} ${DECOY:-} ${WEB:-} ${STUBBORN:-} 2>/dev/null   # 頑固的程序不理會一般停止，補一刀
    rm -rf "$T"
}
trap cleanup EXIT

mkdir "$T/fake" "$T/fake2"
# 假的 Claude：自動模式＋預先允許電腦操作，底下有一個子程序
printf '#!/bin/bash\nsleep 600 &\nwait\n' > "$T/fake/claude"
# 假的 Claude（頑固版）：不理會溫和的停止（SIGTERM），要強制結束才停得掉
printf '#!/bin/bash\ntrap "" TERM\nwhile true; do sleep 1; done\n' > "$T/fake2/claude"
chmod +x "$T/fake/claude" "$T/fake2/claude"

"$T/fake/claude" --permission-mode auto --allowed-tools mcp__computer-use__screenshot >/dev/null 2>&1 &
CL=$!
sleep 600 >/dev/null 2>&1 &     # 普通的程序：不應該被列出
DECOY=$!

HAVE_PY=0
if command -v python3 >/dev/null 2>&1; then
    HAVE_PY=1
    PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("", 0)); print(s.getsockname()[1])')
    ( cd "$T" && exec python3 -m http.server "$PORT" --bind 0.0.0.0 >/dev/null 2>&1 ) &
    WEB=$!
fi
sleep 1.5
CHILD=$(pgrep -P "$CL" | head -n 1)

# ---------- 2. 偵測 ----------
echo ""
echo "── 測試 2：偵測（假的 Claude、網頁伺服器、普通 sleep）──"
SCAN=$("$BIN" --scan)
line_of() { awk -F'\t' -v p="pid=$1" '$1==p' <<<"$SCAN"; }

L=$(line_of "$CL")
if [ -z "$L" ]; then
    fail "假的 Claude 沒有被偵測到"
else
    has "$L" "kind=ai"        && has "$L" "name=Claude Code" && pass "假的 Claude：被辨識成 Claude Code" || fail "假的 Claude：種類不對（$L）"
    has "$L" "level=2"        && pass "假的 Claude：風險是紅色" || fail "假的 Claude：應該是紅色風險（$L）"
    has "$L" "自動執行模式"   && pass "假的 Claude：有「自動執行模式」警示" || fail "假的 Claude：缺少自動執行模式警示"
    has "$L" "可操作你的電腦畫面" && pass "假的 Claude：有「可操作電腦畫面」警示" || fail "假的 Claude：缺少電腦操作警示"
    has "$L" "children=1"     && pass "假的 Claude：算到 1 個子程序" || fail "假的 Claude：子程序數量不對（$L）"
    has "$L" "AI 助理"        && pass "假的 Claude：有白話說明" || fail "假的 Claude：缺少白話說明（$L）"
    has "$L" "> Claude Code"  && pass "假的 Claude：有「誰啟動的」，最後一個是它自己" || fail "假的 Claude：缺少「誰啟動的」（$L）"
fi

if [ "$HAVE_PY" = 1 ]; then
    L=$(line_of "$WEB")
    if [ -z "$L" ]; then
        fail "假的網頁伺服器沒有被偵測到"
    else
        has "$L" "kind=dev"            && pass "網頁伺服器：被辨識成開發用程式" || fail "網頁伺服器：種類不對（$L）"
        has "$L" "ports=${PORT}(lan)"  && pass "網頁伺服器：偵測到 port ${PORT}，而且對區網開放" || fail "網頁伺服器：port 偵測不對（$L）"
        has "$L" "level=2"             && pass "網頁伺服器：風險是紅色" || fail "網頁伺服器：應該是紅色風險（$L）"
        has "$L" "簡易網頁伺服器"      && pass "網頁伺服器：有白話說明" || fail "網頁伺服器：缺少白話說明（$L）"
        has "$L" "> http.server"       && pass "網頁伺服器：有「誰啟動的」，最後一個是它自己" || fail "網頁伺服器：缺少「誰啟動的」（$L）"
    fi
else
    echo "⚠️ 找不到 python3，略過網頁伺服器的測試（不影響安裝）"
fi

if [ -z "$(line_of "$DECOY")" ]; then
    pass "普通的 sleep：沒有被列出"
else
    fail "普通的 sleep 不應該被列出"
fi

# ---------- 3. 停止 ----------
echo ""
echo "── 測試 3：停止 ──"
"$BIN" --stop "$DECOY" >/dev/null 2>&1; rc=$?
if [ $rc -eq 2 ] && alive "$DECOY"; then
    pass "沒被列出的程序：拒絕停止，而且還活著"
else
    fail "沒被列出的程序不該被停掉（結束代碼 $rc）"
fi

if [ -n "$CL" ]; then
    "$BIN" --stop "$CL" >/dev/null 2>&1; rc=$?
    sleep 0.5
    { wait "$CL"; } 2>/dev/null   # 收掉已結束的假程序，bash 就不會多印 Terminated 的訊息
    if [ $rc -eq 0 ] && ! alive "$CL"; then
        pass "假的 Claude：停止成功"
    else
        fail "假的 Claude：停止沒成功（結束代碼 $rc）"
    fi
    if [ -n "$CHILD" ] && alive "$CHILD"; then
        fail "假的 Claude 的子程序還活著（應該一併結束）"
    else
        pass "假的 Claude 的子程序：一併結束了"
    fi
fi

# 放在子殼層裡啟動，被強制結束時 bash 才不會印出 Killed 的訊息
( "$T/fake2/claude" --yolo >/dev/null 2>&1 & echo $! > "$T/stubborn.pid" )
sleep 1.5
STUBBORN=$(cat "$T/stubborn.pid")
"$BIN" --stop "$STUBBORN" >/dev/null 2>&1; rc=$?
if [ $rc -eq 3 ] && alive "$STUBBORN"; then
    pass "頑固的程序：溫和停止沒有結束它（預期），程式有回報「還沒結束」"
else
    fail "頑固的程序：溫和停止的結果不對（結束代碼 $rc）"
fi
"$BIN" --stop "$STUBBORN" --force >/dev/null 2>&1; rc=$?
sleep 0.5
if [ $rc -eq 0 ] && ! alive "$STUBBORN"; then
    pass "頑固的程序：強制結束成功"
else
    fail "頑固的程序：強制結束沒成功（結束代碼 $rc）"
fi

# ---------- 4. App 外殼 ----------
echo ""
echo "── 測試 4：App 外殼 ──"
if [ -x "$APP/Contents/MacOS/TermProcscope" ]; then
    pass "App 主程式存在"
else
    fail "找不到 $APP/Contents/MacOS/TermProcscope"
fi
if plutil -lint "$APP/Contents/Info.plist" >/dev/null 2>&1; then
    pass "Info.plist 格式正確"
else
    fail "Info.plist 格式有問題"
fi
if [ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$APP/Contents/Info.plist" 2>/dev/null)" = "true" ]; then
    pass "只在選單列顯示（不佔 Dock）"
else
    fail "Info.plist 的 LSUIElement 應該是 true"
fi
if codesign --verify "$APP" >/dev/null 2>&1; then
    pass "App 簽章有效（本機簽章）"
else
    fail "App 簽章無效"
fi
if [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
    pass "App 圖示已建立"
else
    echo "⚠️ 沒有 App 圖示（不影響使用，會顯示預設圖示）"
fi

echo ""
[ $ok = 1 ] && echo "✅ 自我測試全部通過" && exit 0
echo "❌ 自我測試有項目沒通過"
exit 1
