#!/bin/bash
# 安裝.command — 雙擊這個檔案就會：
#   1. 檢查這台 Mac 能不能用（macOS 14 以上）
#   2. 把原始碼編譯成程式（scripts/build.sh）
#   3. 自我測試（scripts/selftest.sh）：用「假的」AI 程序確認偵測、風險警示、停止都正確
#   4. 測試通過才把 Term Procscope 放進「應用程式」資料夾，並打開它（它會出現在螢幕上方的選單列，不會開視窗）
# 過程會記錄在 build/install_log.txt，出問題時可以把它提供給開發者。
# 更新到新版時，再雙擊一次即可（會取代舊版的 App）。

cd "$(dirname "$0")" || exit 1
mkdir -p build
LOG="$PWD/build/install_log.txt"
exec > >(tee "$LOG") 2>&1

fail() {
    echo ""
    echo "❌ $1"
    echo "   安裝紀錄：$LOG"
    echo ""
    read -r -p "按 Enter 關閉這個視窗…" _
    exit 1
}

echo "=== Term Procscope 安裝 $(date '+%Y-%m-%d %H:%M:%S') ==="
echo "macOS $(sw_vers -productVersion)（$(uname -m)）"

# ---- 1. 檢查電腦 ----
ver=$(sw_vers -productVersion)
lowest=$(printf '%s\n%s\n' "14.0" "$ver" | sort -V | head -1)
[ "$lowest" = "14.0" ] || fail "需要 macOS 14 以上（你的是 ${ver}）。請先到「系統設定 → 一般 → 軟體更新」更新。"

# ---- 2. 編譯 ----
echo ""
bash scripts/build.sh || fail "編譯失敗。請把上面的錯誤訊息（或安裝紀錄）提供給開發者。"

# ---- 3. 自我測試 ----
echo ""
echo "▶ 自我測試：開幾個假的 AI 程序，確認偵測、風險警示、停止都正確（測完會自動收掉）..."
bash scripts/selftest.sh || fail "自我測試沒有通過，所以沒有安裝。請把安裝紀錄提供給開發者。"

# ---- 4. 放進「應用程式」 ----
DEST="/Applications"
if [ ! -w "$DEST" ]; then
    DEST="$HOME/Applications"
    mkdir -p "$DEST"
fi
TARGET="$DEST/TermProcscope.app"
pkill -x TermProcscope 2>/dev/null && sleep 1
rm -rf "$TARGET"
ditto --norsrc --noextattr build/TermProcscope.app "$TARGET" || fail "無法複製到 ${DEST}。"

echo ""
echo "✅ 安裝完成！Term Procscope 已放在：$TARGET"
echo "   它是選單列程式：打開後看螢幕「上方」的選單列，會多一個小小的終端機圖示，點它就會展開清單。"
echo "   （不會開視窗，也不會出現在 Dock。）"
open "$TARGET"
echo ""
read -r -p "按 Enter 關閉這個視窗…" _
