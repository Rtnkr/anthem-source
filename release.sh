#!/bin/zsh
# Packages Euthus for the church's other Macs: dist/Euthus-<version>.zip with the app,
# a copy of the Bible files, and install steps. For our own use only — the Bibles are licensed texts.
set -e
cd "$(dirname "$0")"
./build_app.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
BIBLES="${BIBLES:-$HOME/Documents/Church & Ministry/media-tool-kit-xml-bibles}"
STAGE=dist/Euthus-$VERSION
rm -rf "$STAGE" "$STAGE.zip"
mkdir -p "$STAGE/Euthus Bibles"
ditto Euthus.app "$STAGE/Euthus.app"
cp "$BIBLES"/*.xml "$BIBLES"/*.SQLite3 "$STAGE/Euthus Bibles/" 2>/dev/null || true
cat > "$STAGE/Install.txt" <<TXT
Euthus $VERSION — install on another Mac (macOS 26 or later)

1. Drag Euthus.app into Applications.
2. Drag the "Euthus Bibles" folder into your Documents folder.
3. Open Euthus. macOS will say it can't verify the developer (it's our own build):
   open System Settings → Privacy & Security, scroll down and click "Open Anyway".
   (Or in Terminal: xattr -dr com.apple.quarantine /Applications/Euthus.app)
4. When asked, allow Euthus to find devices on your local network — that's how the
   two Macs link. Allow the microphone only on the Mac that listens to the sermon.
5. Settings → Linked Macs should list the other Mac. Set up this Mac's outputs in Outputs
   (e.g. Main Output → projector display, Output 2 → Confidence monitor layout).

The Mac that listens downloads the Parakeet speech model (~450 MB) the first time it
listens, so do that once on church Wi-Fi before the service.
TXT
ditto -c -k --norsrc --keepParent "$STAGE" "$STAGE.zip"
echo "Packaged $PWD/$STAGE.zip ($(du -h "$STAGE.zip" | cut -f1))"
