#!/bin/zsh
# Builds Euthus.app (release) next to this script.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=Euthus.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Euthus "$APP/Contents/MacOS/Euthus"
cp Info.plist "$APP/Contents/Info.plist"
# Public-domain Bibles ship inside the app so a fresh install has something to show.
mkdir -p "$APP/Contents/Resources/Bibles"
cp Resources/Bibles/* "$APP/Contents/Resources/Bibles/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [[ -n "$SIGN_ID" ]]; then
  # Release: Developer ID + hardened runtime + secure timestamp, as notarization requires. See docs/SHIPPING.md.
  codesign --force --deep --options runtime --timestamp --entitlements Euthus.entitlements \
    --sign "$SIGN_ID" --identifier com.ratnakar.euthus "$APP"
  codesign --verify --strict --verbose=1 "$APP"
else
  # Ad-hoc signing normally produces a new identity per build, so macOS forgets Microphone/Speech/Documents
  # permissions after every rebuild. Pinning the designated requirement to the bundle id keeps them.
  codesign --force --deep --sign - --identifier com.ratnakar.euthus \
    -r='designated => identifier "com.ratnakar.euthus"' "$APP"
fi
echo "Built $PWD/$APP"
