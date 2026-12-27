#!/bin/bash
set -eu
cd "$(dirname "$0")"
APP="${1:-build/小栗毛团.app}"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
export MACOSX_DEPLOYMENT_TARGET=13.0
xcrun swiftc -O -target "$(uname -m)-apple-macosx13.0" -module-cache-path "${TMPDIR:-/tmp}/XiaoliSwiftModules" \
  main.swift Motion.swift PuffView.swift PuffMetal.swift Pebble.swift PhotoSnack.swift \
  ChatAPI.swift ChatSettings.swift ChatStore.swift ChatLibrary.swift ChatBrain.swift ChatBubble.swift \
  -o "$CONTENTS/MacOS/XiaoliPuff"
cp Info.plist "$CONTENTS/"
cp Silk.metal Assets/Puff.icns "$CONTENTS/Resources/"
plutil -lint "$CONTENTS/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
printf '已构建 %s\n' "$APP"
