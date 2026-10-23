#!/bin/zsh
# Builds dist/VerseCast-<version>.dmg for anyone to download: the app (with the public-domain KJV inside),
# an Applications shortcut and first-run notes. No licensed Bibles go in — each church adds its own.
set -e
cd "$(dirname "$0")"
./build_app.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
STAGE=$(mktemp -d)
ditto VerseCast.app "$STAGE/VerseCast.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read Me First.txt" <<TXT
VerseCast $VERSION — shows Bible verses as they are preached (macOS 26 or later)

INSTALL
1. Drag VerseCast onto Applications.
2. Open it. macOS will say it can't verify the developer: open System Settings →
   Privacy & Security, scroll down and click "Open Anyway", then confirm.

BIBLES
VerseCast includes the King James Version. To add more translations, put Bible files
(Zefania/OpenSong XML or MyBible .SQLite3) in Documents › VerseCast Bibles, or choose
any folder in Settings → Scripture. Only use translations you are licensed to use.

FIRST USE
Allow the microphone on the Mac that listens to the sermon. The first time it listens it
downloads a speech model (~450 MB), so do that once before the service.
To link two Macs, open VerseCast on both on the same network and allow "find devices
on your local network".
TXT
mkdir -p dist
rm -f "dist/VerseCast-$VERSION.dmg"
hdiutil create -volname "VerseCast $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "dist/VerseCast-$VERSION.dmg" >/dev/null
rm -rf "$STAGE"
echo "Built $PWD/dist/VerseCast-$VERSION.dmg ($(du -h "dist/VerseCast-$VERSION.dmg" | cut -f1))"
