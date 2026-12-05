#!/bin/zsh
# Packages Anthem for the church's other Macs: dist/Anthem-<version>.zip with the app,
# a copy of the Bible files, and install steps. For our own use only — the Bibles are licensed texts.
set -e
cd "$(dirname "$0")"
./build_app.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
BIBLES="${BIBLES:?set BIBLES to the folder of Bibles your church is licensed to use}"
STAGE=dist/Anthem-$VERSION
rm -rf "$STAGE" "$STAGE.zip"
mkdir -p "$STAGE/Anthem Bibles"
ditto Anthem.app "$STAGE/Anthem.app"
cp LICENSE-MIT LICENSE-APACHE NOTICE THIRD-PARTY-NOTICES.md "$STAGE/"
cp "$BIBLES"/*.xml "$BIBLES"/*.SQLite3 "$STAGE/Anthem Bibles/" 2>/dev/null || true
cat > "$STAGE/Install.txt" <<TXT
Anthem $VERSION — install on another Mac (macOS 14 Sonoma or later, Apple silicon or Intel)

1. Drag Anthem.app into Applications.
2. Drag the "Anthem Bibles" folder into your Documents folder.
3. Open Anthem. macOS will say it can't verify the developer (it's our own build):
   open System Settings → Privacy & Security, scroll down and click "Open Anyway".
   (Or in Terminal: xattr -dr com.apple.quarantine /Applications/Anthem.app)
4. When asked, allow Anthem to find devices on your local network — that's how the
   two Macs link. Allow the microphone only on the Mac that listens to the sermon.
5. Settings → Linked Macs should list the other Mac. Set up this Mac's outputs in Outputs
   (e.g. Main Output → projector display, Output 2 → Confidence monitor layout).

The Mac that listens downloads the Parakeet speech model (~450 MB) the first time it
listens, so do that once on church Wi-Fi before the service.
TXT
ditto -c -k --norsrc --keepParent "$STAGE" "$STAGE.zip"
echo "Packaged $PWD/$STAGE.zip ($(du -h "$STAGE.zip" | cut -f1))"
