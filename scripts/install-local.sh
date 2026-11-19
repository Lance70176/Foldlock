#!/bin/bash
# 在「這台 Mac」編譯 Foldlock（Release、arm64）、用 Apple Development 憑證簽章，安裝到 /Applications/Foldlock.app 並開啟。
# 用法（在專案資料夾）：git pull && bash scripts/install-local.sh
#
# 會自動移除改名前的 /Applications/MyTG.app、MyTelegram.app（先備份到 ~/.foldlock-backups/<名稱>-previous.app；隱藏資料夾不會被 Spotlight／LaunchServices 登記，避免通知圖示抓錯）。
# bundle id 一直是 com.friday.MyTelegram，所以登入資料、Keychain、攝影機權限、AppGate 保護都沿用。
set -euo pipefail
WT="$(cd "$(dirname "$0")/.." && pwd)"
LOG=${TMPDIR:-/tmp}/foldlock-local.log
APP_NAME=Foldlock
ENT="$WT/MyTelegram/Resources/MyTelegram.entitlements"

# 簽章身分：預設用鑰匙圈裡第一張 Apple Development 憑證；可用 FOLDLOCK_SIGN_IDENTITY 指定
IDENTITY="${FOLDLOCK_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
if [ -z "$IDENTITY" ]; then
  echo "找不到 Apple Development 簽章憑證，改用 ad-hoc 簽章（第一次開啟可能會再問一次 Keychain 存取）"
  IDENTITY="-"
fi

cd "$WT"
command -v xcodegen >/dev/null || { echo "需要 xcodegen：brew install xcodegen"; exit 1; }
echo "== xcodegen"
xcodegen generate -q

# SYMROOT/OBJROOT 明確指定：Xcode 偏好若設成自訂建置位置（IDEBuildLocationStyle=Custom），
# 會忽略 -derivedDataPath，產物跑到 ~/Library/Developer/Xcode/DerivedData/Build/ 而找不到 App
echo "== build Release arm64（第一次會下載約 300MB 的 TDLib，需要幾分鐘）"
xcodebuild -project MyTelegram.xcodeproj -scheme MyTelegram -configuration Release \
  -derivedDataPath build/DD -destination 'platform=macOS,arch=arm64' \
  SYMROOT="$WT/build/DD/Build/Products" OBJROOT="$WT/build/DD/Build/Intermediates.noindex" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build > "$LOG" 2>&1 || { grep -E "error:" "$LOG" | sort -u | head -20; echo "完整紀錄：$LOG"; exit 1; }
grep -E "BUILD SUCCEEDED" "$LOG"

APP="$WT/build/DD/Build/Products/Release/$APP_NAME.app"
[ -d "$APP" ] || { echo "找不到建置產物：$APP（完整紀錄：$LOG）"; exit 1; }
STAGE="$WT/build/stage/$APP_NAME.app"
rm -rf "$(dirname "$STAGE")"; mkdir -p "$(dirname "$STAGE")"
ditto "$APP" "$STAGE"
xattr -cr "$STAGE"

echo "== sign ($IDENTITY)"
if [ -d "$STAGE/Contents/Frameworks" ]; then
  for f in "$STAGE"/Contents/Frameworks/*; do
    codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$f"
  done
fi
codesign --force --options runtime --timestamp=none --entitlements "$ENT" --sign "$IDENTITY" "$STAGE"
codesign --verify --deep --strict "$STAGE" && echo "signature OK"

echo "== install"
# 結束執行中的版本（含改名前的 MyTG／MyTelegram）
for name in Foldlock MyTG MyTelegram; do
  if pgrep -x "$name" >/dev/null; then
    osascript -e "quit app \"$name\"" >/dev/null 2>&1 || true
    for i in $(seq 1 10); do pgrep -x "$name" >/dev/null || break; sleep 1; done
    pgrep -x "$name" >/dev/null && { pkill -TERM -x "$name"; sleep 2; }
  fi
done
for old in /Applications/MyTelegram.app /Applications/MyTG.app /Applications/$APP_NAME.app; do
  if [ -d "$old" ]; then
    base=$(basename "$old" .app)
    mkdir -p ~/.foldlock-backups
    rm -rf ~/.foldlock-backups/"$base-previous.app"
    ditto "$old" ~/.foldlock-backups/"$base-previous.app"
    rm -rf "$old"
    echo "backed up $old -> ~/.foldlock-backups/$base-previous.app"
  fi
done
ditto "$STAGE" /Applications/$APP_NAME.app
xattr -cr /Applications/$APP_NAME.app
codesign --verify --deep --strict /Applications/$APP_NAME.app

# 同一個 bundle id 的其他副本（build 產物、stage、舊的 ~/…-previous.app 備份、垃圾桶裡的舊版）
# 都會被 LaunchServices 登記；通知中心用 bundle id 找圖示時可能挑到讀不到的那份 → 通知圖示變空白。
# 只保留 /Applications 這份的登記（只取消登記，不刪檔）
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "/Applications/$APP_NAME.app/Contents/Info.plist")
"$LSREG" -dump 2>/dev/null \
  | awk -v id="$BUNDLE_ID" '/^path:/{sub(/^path: +/,""); sub(/ \(0x[0-9a-f]+\)$/,""); p=$0}
                            $1=="identifier:" && $2==id {print p}' \
  | sort -u | { grep -vx "/Applications/$APP_NAME.app" || true; } \
  | while IFS= read -r p; do "$LSREG" -u "$p" 2>/dev/null || true; done

# 換 App 後 Dock／通知圖示快取會空白：重新登記並重開 Dock、通知中心
touch /Applications/$APP_NAME.app
"$LSREG" -f /Applications/$APP_NAME.app
killall Dock 2>/dev/null || true
killall usernoted NotificationCenter 2>/dev/null || true

open /Applications/$APP_NAME.app
echo "done: /Applications/$APP_NAME.app（如果被 AppGate 藏起來，點選單列鎖頭解鎖）"
