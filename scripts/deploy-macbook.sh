#!/bin/bash
# Build MyTelegram (Release, arm64), sign with Apple Development, install to macbook:/Applications.
set -euo pipefail
WT="$(cd "$(dirname "$0")/.." && pwd)"
LOG=${TMPDIR:-/tmp}/mytelegram-release.log
IDENTITY="Apple Development: lance70176@gmail.com (YBWQZSP23Z)"
ENT="$WT/MyTelegram/Resources/MyTelegram.entitlements"

cd "$WT"
echo "== xcodegen"
xcodegen generate -q

echo "== build Release arm64"
xcodebuild -project MyTelegram.xcodeproj -scheme MyTelegram -configuration Release \
  -derivedDataPath build/DD -destination 'platform=macOS,arch=arm64' \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build > "$LOG" 2>&1 || { grep -E "error:" "$LOG" | sort -u | head -20; exit 1; }
grep -E "BUILD SUCCEEDED" "$LOG"

APP="$WT/build/DD/Build/Products/Release/MyTelegram.app"
STAGE=$WT/build/stage/MyTelegram.app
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
codesign -dv "$STAGE" 2>&1 | grep -E "Authority=Apple Development|TeamIdentifier"
lipo -archs "$STAGE/Contents/MacOS/MyTelegram"
VER=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$STAGE/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$STAGE/Contents/Info.plist")
echo "version $VER ($BUILD)"

echo "== rsync to macbook"
rsync -a --delete "$STAGE/" macbook:MyTelegram-staged.app/

echo "== install on macbook"
ssh macbook bash -s <<'EOF'
set -e
osascript -e 'quit app "MyTelegram"' >/dev/null 2>&1 & ASK=$!
for i in $(seq 1 10); do pgrep -x MyTelegram >/dev/null || break; sleep 1; done
kill $ASK 2>/dev/null || true
pgrep -x MyTelegram >/dev/null && { pkill -TERM -x MyTelegram; sleep 2; }
if [ -d /Applications/MyTelegram.app ]; then
  rm -rf ~/MyTelegram-previous.app
  ditto /Applications/MyTelegram.app ~/MyTelegram-previous.app
  rm -rf /Applications/MyTelegram.app
fi
ditto ~/MyTelegram-staged.app /Applications/MyTelegram.app
xattr -cr /Applications/MyTelegram.app
codesign --verify --deep --strict /Applications/MyTelegram.app && echo "macbook: signature OK"
/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' /Applications/MyTelegram.app/Contents/Info.plist
open -a /Applications/MyTelegram.app
sleep 6
pgrep -lx MyTelegram && echo "macbook: MyTelegram running"
EOF
