#!/bin/bash
# Build Foldlock (Release, arm64), sign with Apple Development, install to macbook:/Applications/Foldlock.app.
# The Xcode project/target is still called MyTelegram; only the product (app) name is Foldlock.
# Bundle id stays com.friday.MyTelegram (keeps sandbox data, Keychain, camera permission, AppGate protection).
set -euo pipefail
WT="$(cd "$(dirname "$0")/.." && pwd)"
LOG=${TMPDIR:-/tmp}/foldlock-release.log
IDENTITY="Apple Development: lance70176@gmail.com (YBWQZSP23Z)"
ENT="$WT/MyTelegram/Resources/MyTelegram.entitlements"
APP_NAME=Foldlock

cd "$WT"
echo "== xcodegen"
xcodegen generate -q

echo "== build Release arm64"
xcodebuild -project MyTelegram.xcodeproj -scheme MyTelegram -configuration Release \
  -derivedDataPath build/DD -destination 'platform=macOS,arch=arm64' \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build > "$LOG" 2>&1 || { grep -E "error:" "$LOG" | sort -u | head -20; exit 1; }
grep -E "BUILD SUCCEEDED" "$LOG"

APP="$WT/build/DD/Build/Products/Release/$APP_NAME.app"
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
codesign -dv "$STAGE" 2>&1 | grep -E "Identifier=|TeamIdentifier"
lipo -archs "$STAGE/Contents/MacOS/$APP_NAME"
echo "version $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$STAGE/Contents/Info.plist")"

echo "== rsync to macbook"
# 改名前的暫存版當 rsync 基底，只傳有變的檔案
ssh macbook "[ -d ~/MyTG-staged.app ] && [ ! -d ~/$APP_NAME-staged.app ] && mv ~/MyTG-staged.app ~/$APP_NAME-staged.app || true"
rsync -a --delete "$STAGE/" "macbook:$APP_NAME-staged.app/"

echo "== install on macbook"
ssh macbook bash -s <<'EOF'
set -e
APP_NAME=Foldlock
# 結束執行中的版本（新名 Foldlock，或改名前的 MyTG／MyTelegram）
for name in Foldlock MyTG MyTelegram; do
  osascript -e "quit app \"$name\"" >/dev/null 2>&1 & ASK=$!
  for i in $(seq 1 10); do pgrep -x "$name" >/dev/null || break; sleep 1; done
  kill $ASK 2>/dev/null || true
  pgrep -x "$name" >/dev/null && { pkill -TERM -x "$name"; sleep 2; }
done
# 備份現有版本後移除（含改名前的 MyTelegram.app／MyTG.app，避免出現兩個 App）
for old in /Applications/MyTelegram.app /Applications/MyTG.app /Applications/$APP_NAME.app; do
  if [ -d "$old" ]; then
    base=$(basename "$old" .app)
    mkdir -p ~/.foldlock-backups
    rm -rf ~/.foldlock-backups/"$base-previous.app"
    ditto "$old" ~/.foldlock-backups/"$base-previous.app"
    rm -rf "$old"
    echo "macbook: backed up $old -> ~/.foldlock-backups/$base-previous.app"
  fi
done
rm -rf ~/MyTelegram-staged.app ~/MyTG-staged.app
ditto ~/$APP_NAME-staged.app /Applications/$APP_NAME.app
xattr -cr /Applications/$APP_NAME.app
codesign --verify --deep --strict /Applications/$APP_NAME.app && echo "macbook: signature OK"
/usr/libexec/PlistBuddy -c 'Print CFBundleDisplayName' /Applications/$APP_NAME.app/Contents/Info.plist
ls -d /Applications/My{TG,Telegram}.app /Applications/Foldlock.app 2>/dev/null || true
# 剛複製進去時 LaunchServices 可能還沒登記，第一次 open 偶爾不會啟動 → 最多重試 3 次
for attempt in 1 2 3; do
  open -a /Applications/$APP_NAME.app
  sleep 5
  if pgrep -x $APP_NAME >/dev/null; then
    echo "macbook: $APP_NAME running (attempt $attempt)"
    # 換了 App 之後 Dock 圖示快取會變空白：重新登記並重開 Dock
    touch /Applications/$APP_NAME.app
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/$APP_NAME.app
    killall Dock || true
    exit 0
  fi
done
echo "macbook: $APP_NAME failed to start"; exit 1
EOF
