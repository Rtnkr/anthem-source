#!/bin/zsh
# Builds dist/Anthem-<version>.dmg for anyone to download: the app (with the open-licensed Bibles in Resources/Bibles),
# an Applications shortcut and first-run notes. No commercial Bibles go in — each church adds its own.
set -e
cd "$(dirname "$0")"
./build_app.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
STAGE=$(mktemp -d)
ditto Anthem.app "$STAGE/Anthem.app"
ln -s /Applications "$STAGE/Applications"
cp LICENSE-MIT LICENSE-APACHE NOTICE THIRD-PARTY-NOTICES.md "$STAGE/"
cat > "$STAGE/Read Me First.txt" <<TXT
Anthem $VERSION — shows Bible verses as they are preached (macOS 14 Sonoma or later, Apple silicon or Intel)

INSTALL
1. Drag Anthem onto Applications.
2. Open it. macOS will say it can't verify the developer: open System Settings →
   Privacy & Security, scroll down and click "Open Anyway", then confirm.

BIBLES
Anthem includes the KJV, WEB, BSB, ASV and Telugu IRV. To add more translations, put Bible files
(Zefania/OpenSong XML or MyBible .SQLite3) in Documents › Anthem Bibles, or choose
any folder in Settings → Scripture. Only use translations you are licensed to use.

FIRST USE
Open Anthem once with an internet connection before the service: it fetches Apple's
speech model in the background. Then allow the microphone on the Mac that listens to
the sermon, and in Settings → Audio pick the microphone and run "Test microphone" —
a quiet input is the most common reason verses are slow to appear (raise Gain).
To link two Macs, open Anthem on both on the same network and allow "find devices
on your local network".

LICENCE
Anthem is open source under MIT or Apache-2.0 (LICENSE-MIT, LICENSE-APACHE); see NOTICE for
the components and Bibles it includes. Source: https://github.com/Rtnkr/anthem-source
TXT
mkdir -p dist
rm -f "dist/Anthem-$VERSION.dmg"
hdiutil create -volname "Anthem $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "dist/Anthem-$VERSION.dmg" >/dev/null
rm -rf "$STAGE"
DMG="dist/Anthem-$VERSION.dmg"
if [[ -n "$SIGN_ID" ]]; then
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
fi
if [[ -n "$NOTARY_PROFILE" ]]; then
  # Apple scans the disk image (and the app inside it); the ticket is then stapled so it opens offline. See docs/SHIPPING.md.
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG"
fi
echo "Built $PWD/$DMG ($(du -h "$DMG" | cut -f1))"
