#!/bin/zsh
# Builds Drain.app into ./build. Usage: zsh build.sh [--install]
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=build/Drain.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f .build/release/Drain "$APP/Contents/MacOS/Drain"
cp -f Resources/Info.plist "$APP/Contents/Info.plist"

if [[ ! -f build/AppIcon.icns ]]; then
  swift Tools/MakeIcon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp -f build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Drain || true
  ditto "$APP" /Applications/Drain.app
  open /Applications/Drain.app
  echo "Installed to /Applications/Drain.app and relaunched"
fi
