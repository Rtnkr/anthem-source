#!/bin/zsh
# Builds Anthem.app (release) next to this script.
set -e
cd "$(dirname "$0")"
# Universal: one app for Apple silicon and Intel Macs.
ARCHS=(--arch arm64 --arch x86_64)
# This toolchain stamps the binary "sdk 14.0" (the deployment target), so macOS 26+ draws the old pre-Liquid Glass
# look. Stamp the real SDK; minos stays 14.0 so older Macs still run it.
ARCHS+=(-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker $(xcrun --show-sdk-version))
swift build -c release $ARCHS
BIN=$(swift build -c release $ARCHS --show-bin-path)
APP=${APP:-Anthem.app}   # APP=Anthem-Test.app builds a side-by-side test copy
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Anthem" "$APP/Contents/MacOS/Anthem"
cp "$BIN/anthem-mcp" "$APP/Contents/MacOS/anthem-mcp"
# Compatibility: AI-assistant configs set up before the rename point at the old helper name.
ln -s anthem-mcp "$APP/Contents/MacOS/euthus-mcp"
cp Info.plist "$APP/Contents/Info.plist"
# Public-domain Bibles ship inside the app so a fresh install has something to show.
mkdir -p "$APP/Contents/Resources/Bibles"
cp Resources/Bibles/* "$APP/Contents/Resources/Bibles/"
# The prebuilt KJV meaning index (tools/bundle_index.swift), so a new Mac does not spend minutes building it.
ditto Resources/Index "$APP/Contents/Resources/Index"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Licence and third-party notices (shown in Help › Licence & Acknowledgements); Credits.html feeds the About panel.
cp LICENSE-MIT LICENSE-APACHE NOTICE THIRD-PARTY-NOTICES.md Resources/Credits.html "$APP/Contents/Resources/"
# Sparkle is a binary framework: it has to travel inside the bundle, and the executable has to know where.
FW=$(find .build/artifacts -path "*macos*" -name Sparkle.framework -type d 2>/dev/null | head -1)
[[ -d "$FW" ]] || { echo "Sparkle.framework not found under .build/artifacts (run swift build first)"; exit 1; }
mkdir -p "$APP/Contents/Frameworks"
ditto "$FW" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Anthem" 2>/dev/null || true
# The bundle id stays com.ratnakar.euthus: saved settings, Microphone/Speech permissions and Sparkle updates are tied to it.
if [[ -n "$SIGN_ID" ]]; then
  # Release: Developer ID + hardened runtime + secure timestamp, as notarization requires. See docs/SHIPPING.md.
  codesign --force --deep --options runtime --timestamp --entitlements Anthem.entitlements \
    --sign "$SIGN_ID" --identifier com.ratnakar.euthus "$APP"
  codesign --verify --strict --verbose=1 "$APP"
else
  # Ad-hoc signing normally produces a new identity per build, so macOS forgets Microphone/Speech/Documents
  # permissions after every rebuild. Pinning the designated requirement to the bundle id keeps them.
  codesign --force --deep --sign - --identifier com.ratnakar.euthus \
    -r='designated => identifier "com.ratnakar.euthus"' "$APP"
fi
echo "Built $PWD/$APP"
