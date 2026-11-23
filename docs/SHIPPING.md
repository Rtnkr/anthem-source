# Shipping Anthem outside the App Store

Anthem ships as a DMG on GitHub Releases (https://github.com/Rtnkr/anthem/releases) and updates itself with
Sparkle. No Apple Developer Program is needed for this path; the only cost is a one-time "Open Anyway" on each
Mac's first install, because the app is ad-hoc signed. Sections 1–2 describe the optional paid path that removes
that dialog.

## 0. The free path (what we do)

Each release:
1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`. Quit Anthem.
2. `NOTES="what changed" ./publish_release.sh` — builds the app and DMG, signs the DMG with our Sparkle EdDSA key
   (private key in this Mac's login keychain; back it up once with `.build/sparkle-tools/bin/generate_keys -x ~/Documents/Personal/Credentials/euthus-sparkle-key.txt`; that backup kept its pre-rename file name
   and keep that file somewhere safe, never in the repo), writes `appcast.xml`, and creates the GitHub release
   `v<version>` with both files.
3. Installed copies read `https://github.com/Rtnkr/anthem/releases/latest/download/appcast.xml` on launch
   and offer the update ("Check for Updates…" in the Anthem menu forces a check). Sparkle strips the quarantine
   flag from the update it installs, so the Open Anyway step happens only on the very first install.

First install on a new Mac: download the DMG, drag Anthem to Applications, open it, then System Settings →
Privacy & Security → "Open Anyway". (Or `xattr -dr com.apple.quarantine /Applications/Anthem.app`.)

## 1. One-time: Apple Developer Program (US$99/year)

1. Enrol at https://developer.apple.com/programs/ with the Apple ID that will own the app.
2. In Xcode → Settings → Accounts, add that Apple ID, select the team, press **Manage Certificates…**
   and create a **Developer ID Application** certificate. It lands in your login keychain.
3. Find its name: `security find-identity -v -p codesigning` → something like
   `Developer ID Application: Ratnakar Boddu (TEAMID1234)`.
4. Make an app-specific password at https://account.apple.com (Sign-In and Security → App-Specific Passwords),
   then store it once for notarytool:
   ```
   xcrun notarytool store-credentials anthem-notary --apple-id you@example.com --team-id TEAMID1234
   ```
   (it asks for the app-specific password and saves a keychain profile called `anthem-notary`).

## 2. Each release: version, build, notarize

1. Bump `CFBundleShortVersionString` (what people see, e.g. 0.6) and `CFBundleVersion` (always goes up) in `Info.plist`.
2. Quit any running Anthem, then:
   ```
   SIGN_ID="Developer ID Application: Ratnakar Boddu (TEAMID1234)" NOTARY_PROFILE=anthem-notary ./make_dmg.sh
   ```
   `build_app.sh` signs with the hardened runtime and `Anthem.entitlements` (microphone, and library
   validation off so the user's own NDI runtime can be dlopen'ed). `make_dmg.sh` builds the DMG, signs it,
   submits it to Apple (`notarytool … --wait`, usually 1–5 minutes), staples the ticket and verifies with `spctl`.
3. The result is `dist/Anthem-<version>.dmg`. Test it on a Mac that has never seen Anthem: it should open
   with no "unidentified developer" dialog.

If notarization fails, `xcrun notarytool log <submission-id> --keychain-profile anthem-notary` prints the reasons
(almost always a missing hardened-runtime flag or an unsigned binary inside the bundle).

## 3. Where to host

Any HTTPS URL works: a GitHub Release on a public repo, Gumroad (also handles "pay what you want"), or the church
site. Keep every version's DMG online; Sparkle links to them.

## 4. What the church installs

The existing `release.sh` makes the internal zip with the licensed Bibles for the church's own Macs. Keep using it
for the two church machines; the DMG is for everyone else and ships only the public-domain KJV.

## 5. In-app updates (Sparkle 2) — already wired

Sparkle is the standard framework for this; the Mac App Store is not involved. The steps below are done; kept for reference.

1. Add the package `https://github.com/sparkle-project/Sparkle` (2.x) to `Package.swift` and create the updater
   in `AnthemApp` (`SPUStandardUpdaterController`), with a "Check for Updates…" item in the Anthem menu.
2. Generate the signing key once: `./bin/generate_keys` from the Sparkle tools; put the public key in `Info.plist`
   as `SUPublicEDKey`, and the feed URL as `SUFeedURL` (e.g. `https://<host>/anthem/appcast.xml`).
3. For each release, after notarizing: `./bin/generate_appcast dist/` writes `appcast.xml` with the DMG's size,
   EdDSA signature and version. Upload the DMG and the appcast to the host.
4. Anthem checks the appcast on launch and offers the download; the user clicks Install and it relaunches.

Keys and feed URL live in `Info.plist` (`SUPublicEDKey`, `SUFeedURL`); the updater is created in `AnthemApp`.

## Checklist before a release

- Quit the running Anthem before building (the build replaces the bundle under it).
- `Info.plist` versions bumped.
- `swift build` clean; snapshot run (`VC_SNAP=… VC_DEMO=1 .build/debug/Anthem`) looks right.
- Both church Macs updated together when Link messages change (`LinkState`).
