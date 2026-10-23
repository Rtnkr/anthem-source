#!/bin/zsh
# Packages VerseCast for the church's other Macs: dist/VerseCast-<version>.zip with the app,
# a copy of the Bible files, and install steps. For our own use only — the Bibles are licensed texts.
set -e
cd "$(dirname "$0")"
./build_app.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
BIBLES="${BIBLES:-$HOME/Documents/Church & Ministry/media-tool-kit-xml-bibles}"
STAGE=dist/VerseCast-$VERSION
rm -rf "$STAGE" "$STAGE.zip"
mkdir -p "$STAGE/VerseCast Bibles"
ditto VerseCast.app "$STAGE/VerseCast.app"
cp "$BIBLES"/*.xml "$BIBLES"/*.SQLite3 "$STAGE/VerseCast Bibles/" 2>/dev/null || true
cat > "$STAGE/Install.txt" <<TXT
VerseCast $VERSION — install on another Mac (macOS 26 or later)

1. Drag VerseCast.app into Applications.
2. Drag the "VerseCast Bibles" folder into your Documents folder.
3. Open VerseCast. macOS will say it can't verify the developer (it's our own build):
   open System Settings → Privacy & Security, scroll down and click "Open Anyway".
   (Or in Terminal: xattr -dr com.apple.quarantine /Applications/VerseCast.app)
4. When asked, allow VerseCast to find devices on your local network — that's how the
   two Macs link. Allow the microphone only on the Mac that listens to the sermon.
5. Settings → Linked Macs should list the other Mac. Set up this Mac's outputs in Outputs
   (e.g. Main Output → projector display, Output 2 → Confidence monitor layout).

The Mac that listens downloads the Parakeet speech model (~450 MB) the first time it
listens, so do that once on church Wi-Fi before the service.
TXT
ditto -c -k --norsrc --keepParent "$STAGE" "$STAGE.zip"
echo "Packaged $PWD/$STAGE.zip ($(du -h "$STAGE.zip" | cut -f1))"
