#!/bin/zsh
# Builds VerseCast.app (release) next to this script.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=VerseCast.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/VerseCast "$APP/Contents/MacOS/VerseCast"
cp Info.plist "$APP/Contents/Info.plist"
# Public-domain Bibles ship inside the app so a fresh install has something to show.
mkdir -p "$APP/Contents/Resources/Bibles"
cp Resources/Bibles/* "$APP/Contents/Resources/Bibles/"
# Ad-hoc signing normally produces a new identity per build, so macOS forgets Microphone/Speech/Documents
# permissions after every rebuild. Pinning the designated requirement to the bundle id keeps them.
codesign --force --deep --sign - --identifier com.ratnakar.versecast \
  -r='designated => identifier "com.ratnakar.versecast"' "$APP"
echo "Built $PWD/$APP"
