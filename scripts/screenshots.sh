#!/bin/bash
# 重新產生 README 的截圖（docs/screenshots/）。
# 用 Debug 版的示範模式：離線、虛構資料，並使用獨立的 bundle id，不會碰到已安裝的 Foldlock 與真實帳號。
# 用法（在專案資料夾）：bash scripts/screenshots.sh
set -euo pipefail
WT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$WT"
LOG="$WT/build/screenshots.log"
OUT="$WT/docs/screenshots"
mkdir -p "$WT/build" "$OUT"

xcodegen generate -q
xcodebuild -project MyTelegram.xcodeproj -scheme MyTelegram -configuration Debug \
  -derivedDataPath build/DD -destination 'platform=macOS,arch=arm64' \
  SYMROOT="$WT/build/DD/Build/Products" OBJROOT="$WT/build/DD/Build/Intermediates.noindex" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
  PRODUCT_BUNDLE_IDENTIFIER=com.friday.FoldlockDemo build > "$LOG" 2>&1 \
  || { grep -E "error:" "$LOG" | sort -u | head -20; exit 1; }

BIN="$WT/build/DD/Build/Products/Debug/Foldlock.app/Contents/MacOS/Foldlock"
shot() { # 檔名 聊天id 其他設定…
  local name=$1 chat=$2; shift 2
  "$BIN" -demo YES -demoChat "$chat" -demoShot "$OUT/$name.png" -app.language zhHant -ApplePersistenceIgnoreState YES "$@" 2>/dev/null
  echo "$OUT/$name.png"
}
shot chat-light 1001 -app.appearance light
shot chat-dark 1001 -app.appearance dark
shot bot-buttons 206 -app.appearance light -app.accent blue -chat.layout bubble
