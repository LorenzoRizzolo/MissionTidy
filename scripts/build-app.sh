#!/bin/bash
# Builds MissionTidy.app into ./build (release, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/MissionTidy"

APP="build/MissionTidy.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MissionTidy"
cp Resources/Info.plist "$APP/Contents/Info.plist"

codesign --force --sign - --identifier local.missiontidy "$APP"
echo "Creato $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/MissionTidy.app
  cp -R "$APP" /Applications/
  echo "Installato in /Applications/MissionTidy.app"
fi
