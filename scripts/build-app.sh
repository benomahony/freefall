#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || { echo 'macOS is required'; exit 1; }
swift build -c release
BIN=$(swift build -c release --show-bin-path)
APP="$PWD/dist/Freefall.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/Freefall" "$APP/Contents/MacOS/Freefall"
cp scripts/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "$APP"
