#!/bin/bash
# build.sh — 把原始碼編譯成兩個程式，放在 build/ 資料夾：
#   build/term-procscope        命令列版本（自我測試和除錯用）
#   build/TermProcscope.app     選單列版本（平常用這個）
#
# 一般使用者不用直接執行它：雙擊「安裝.command」時會自動呼叫。
# 需要 Apple 的「命令列開發者工具」（裡面有 Swift 編譯器），沒有的話會提示安裝。

set -e
cd "$(dirname "$0")/.."

if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "❌ 找不到 Swift 編譯器（Apple 的「命令列開發者工具」還沒裝）。"
    echo "   即將跳出安裝視窗，請按「安裝」；裝好（約 5～10 分鐘）後再執行一次安裝。"
    xcode-select --install 2>/dev/null || true
    exit 1
fi

echo "Swift：$(xcrun swiftc --version 2>&1 | head -1)"
echo "SDK：macOS $(xcrun --sdk macosx --show-sdk-version)"

mkdir -p build
# 編譯成和這台電腦相同的晶片架構（Apple 晶片＝arm64，Intel＝x86_64）；最低 macOS 14（選單列元件 MenuBarExtra 需要 13 以上）
FLAGS=(-O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)")

echo "▶ 編譯命令列版本 ..."
xcrun swiftc "${FLAGS[@]}" Sources/Core/*.swift Sources/CLI/main.swift -o build/term-procscope

echo "▶ 編譯選單列版本 ..."
# App 先在系統暫存資料夾組裝、簽章，再搬回 build/。
# 原因：專案放在「桌面」或「文件」且開了 iCloud 同步時，檔案會被加上 Finder 的附加資訊（擴充屬性），
# codesign 會拒絕簽章（錯誤訊息：resource fork, Finder information, or similar detritus not allowed）。
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/termprocscope-build.XXXXXX")"
APP_STAGE="$STAGE/TermProcscope.app"
mkdir -p "$APP_STAGE/Contents/MacOS" "$APP_STAGE/Contents/Resources"
cp Resources/Info.plist "$APP_STAGE/Contents/Info.plist"
xcrun swiftc "${FLAGS[@]}" -parse-as-library Sources/Core/*.swift Sources/App/*.swift \
    -o "$APP_STAGE/Contents/MacOS/TermProcscope"

# 圖示：把 assets/AppIcon.iconset 裡的圖片組成 macOS 用的 .icns。失敗也不影響使用。
iconutil -c icns assets/AppIcon.iconset -o "$APP_STAGE/Contents/Resources/AppIcon.icns" 2>/dev/null \
    || echo "（圖示建立失敗，App 會使用預設圖示）"

# 簽章：用「本機簽章」（ad-hoc），讓 macOS 願意執行在這台電腦上自己編譯的程式。
# 「replacing existing signature」是正常訊息（編譯器已先簽過一次），不顯示；真的失敗才顯示錯誤。
sign() {
    xattr -cr "$1" 2>/dev/null || true
    local err
    if ! err=$(codesign --force --sign - "$1" 2>&1); then
        echo "$err" | grep -v "replacing existing signature"
        return 1
    fi
}
sign build/term-procscope
sign "$APP_STAGE"

APP="build/TermProcscope.app"
rm -rf "$APP"
ditto --norsrc --noextattr "$APP_STAGE" "$APP"
rm -rf "$STAGE"

echo "✅ 編譯完成"
