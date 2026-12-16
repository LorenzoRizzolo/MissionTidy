#!/bin/bash
# Builds MissionTidy.app into ./build (release, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."

# Universal binary (Apple Silicon + Intel): build each architecture, then merge.
BINS=()
for ARCH in arm64 x86_64; do
  swift build -c release --triple "$ARCH-apple-macosx13.0"
  BINS+=("$(swift build -c release --triple "$ARCH-apple-macosx13.0" --show-bin-path)/MissionTidy")
done
mkdir -p build
BIN="build/MissionTidy-universal"
lipo -create "${BINS[@]}" -output "$BIN"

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
