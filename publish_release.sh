#!/bin/zsh
# Publishes the current version to GitHub Releases with a Sparkle appcast, so installed copies offer the update.
# Needs: gh (logged in), the Sparkle EdDSA private key in this Mac's keychain (generate_keys ran here once).
# Usage: bump CFBundleShortVersionString + CFBundleVersion in Info.plist, add its section to CHANGELOG.md, quit Anthem, then ./publish_release.sh
set -e
cd "$(dirname "$0")"
# "Euthus" is the executable of a copy built before the rename.
# Only the copy built here is replaced (./Anthem.app); an installed copy in /Applications can keep running.
if pgrep -f "$PWD/Anthem.app/Contents/MacOS/" >/dev/null; then echo "Quit the Anthem.app in this folder first: the build replaces it."; exit 1; fi
REPO=${REPO:-Rtnkr/anthem}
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
cp "dist/Anthem-$VERSION.dmg" "$STAGE/"
# This version's notes from CHANGELOG.md: shown in the update window (an HTML fragment next to the DMG is embedded
# by generate_appcast) and on the GitHub release.
NOTES_MD=$(awk -v v="## $VERSION" '$0==v{on=1;next} /^## /{on=0} on' CHANGELOG.md | sed '/^$/d')
[[ -n "$NOTES_MD" ]] || { echo "Add a \"## $VERSION\" section to CHANGELOG.md first."; exit 1; }
print -r -- "<h3>What's new in Anthem $VERSION</h3><ul>$(print -r -- "$NOTES_MD" | sed -E 's/^- (.*)$/<li>\1<\/li>/; s/\*\*([^*]+)\*\*/<b>\1<\/b>/g' | tr -d '\n')</ul>" > "$STAGE/Anthem-$VERSION.html"
# Signs the DMG with the EdDSA key and writes the feed Sparkle reads (the feed URL in Info.plist points at the latest release's copy).
"$TOOLS/bin/generate_appcast" --embed-release-notes --download-url-prefix "https://github.com/$REPO/releases/download/v$VERSION/" -o "$STAGE/appcast.xml" "$STAGE"
# The website's download link always asks for this name. Added after the appcast, which must list the DMG only once.
cp "$STAGE/Anthem-$VERSION.dmg" "$STAGE/Anthem-Mac.dmg"
gh release create "v$VERSION" "$STAGE/Anthem-$VERSION.dmg" "$STAGE/Anthem-Mac.dmg" "$STAGE/appcast.xml" --repo "$REPO" --title "Anthem $VERSION" --notes "${NOTES:-$NOTES_MD}"
echo "Published https://github.com/$REPO/releases/tag/v$VERSION"
