#!/bin/zsh
# Publishes the current version to GitHub Releases with a Sparkle appcast, so installed copies offer the update.
# Needs: gh (logged in), the Sparkle EdDSA private key in this Mac's keychain (generate_keys ran here once).
# Usage: bump CFBundleShortVersionString + CFBundleVersion in Info.plist, quit Euthus, then  NOTES="what changed" ./publish_release.sh
set -e
cd "$(dirname "$0")"
if pgrep -f "Euthus.app/Contents/MacOS/Euthus" >/dev/null; then echo "Quit Euthus first: the build replaces the app under it."; exit 1; fi
REPO=${REPO:-Rtnkr/euthus}
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
TOOLS=.build/sparkle-tools
if [[ ! -x $TOOLS/bin/generate_appcast ]]; then
  mkdir -p "$TOOLS"
  gh release download -R sparkle-project/Sparkle --pattern 'Sparkle-2.*.tar.xz' -D "$TOOLS" --clobber
  tar -xf "$TOOLS"/Sparkle-2.*.tar.xz -C "$TOOLS"
fi
./make_dmg.sh
STAGE=dist/release-$VERSION
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp "dist/Euthus-$VERSION.dmg" "$STAGE/"
# Signs the DMG with the EdDSA key and writes the feed Sparkle reads (the feed URL in Info.plist points at the latest release's copy).
"$TOOLS/bin/generate_appcast" --download-url-prefix "https://github.com/$REPO/releases/download/v$VERSION/" -o "$STAGE/appcast.xml" "$STAGE"
gh release create "v$VERSION" "$STAGE/Euthus-$VERSION.dmg" "$STAGE/appcast.xml" --repo "$REPO" --title "Euthus $VERSION" --notes "${NOTES:-Euthus $VERSION}"
echo "Published https://github.com/$REPO/releases/tag/v$VERSION"
