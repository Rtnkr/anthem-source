# Shipping Euthus outside the App Store

Euthus is distributed as a notarized Developer ID app in a DMG, not through the Mac App Store.
Users download it, drag it to Applications, and it opens without Gatekeeper warnings. Updates arrive
inside the app once Sparkle is wired in (step 5).

## 1. One-time: Apple Developer Program (US$99/year)

1. Enrol at https://developer.apple.com/programs/ with the Apple ID that will own the app.
2. In Xcode → Settings → Accounts, add that Apple ID, select the team, press **Manage Certificates…**
   and create a **Developer ID Application** certificate. It lands in your login keychain.
3. Find its name: `security find-identity -v -p codesigning` → something like
   `Developer ID Application: Ratnakar Boddu (TEAMID1234)`.
4. Make an app-specific password at https://account.apple.com (Sign-In and Security → App-Specific Passwords),
   then store it once for notarytool:
   ```
   xcrun notarytool store-credentials euthus-notary --apple-id you@example.com --team-id TEAMID1234
   ```
   (it asks for the app-specific password and saves a keychain profile called `euthus-notary`).

## 2. Each release: version, build, notarize

1. Bump `CFBundleShortVersionString` (what people see, e.g. 0.6) and `CFBundleVersion` (always goes up) in `Info.plist`.
2. Quit any running Euthus, then:
   ```
   SIGN_ID="Developer ID Application: Ratnakar Boddu (TEAMID1234)" NOTARY_PROFILE=euthus-notary ./make_dmg.sh
   ```
   `build_app.sh` signs with the hardened runtime and `Euthus.entitlements` (microphone, and library
   validation off so the user's own NDI runtime can be dlopen'ed). `make_dmg.sh` builds the DMG, signs it,
   submits it to Apple (`notarytool … --wait`, usually 1–5 minutes), staples the ticket and verifies with `spctl`.
3. The result is `dist/Euthus-<version>.dmg`. Test it on a Mac that has never seen Euthus: it should open
   with no "unidentified developer" dialog.

If notarization fails, `xcrun notarytool log <submission-id> --keychain-profile euthus-notary` prints the reasons
(almost always a missing hardened-runtime flag or an unsigned binary inside the bundle).

## 3. Where to host

Any HTTPS URL works: a GitHub Release on a public repo, Gumroad (also handles "pay what you want"), or the church
site. Keep every version's DMG online; Sparkle links to them.

## 4. What the church installs

The existing `release.sh` makes the internal zip with the licensed Bibles for the church's own Macs. Keep using it
for the two church machines; the DMG is for everyone else and ships only the public-domain KJV.

## 5. In-app updates (Sparkle 2) — the "future updates within the build" part

Sparkle is the standard framework for this; the Mac App Store is not involved.

1. Add the package `https://github.com/sparkle-project/Sparkle` (2.x) to `Package.swift` and create the updater
   in `EuthusApp` (`SPUStandardUpdaterController`), with a "Check for Updates…" item in the Euthus menu.
2. Generate the signing key once: `./bin/generate_keys` from the Sparkle tools; put the public key in `Info.plist`
   as `SUPublicEDKey`, and the feed URL as `SUFeedURL` (e.g. `https://<host>/euthus/appcast.xml`).
3. For each release, after notarizing: `./bin/generate_appcast dist/` writes `appcast.xml` with the DMG's size,
   EdDSA signature and version. Upload the DMG and the appcast to the host.
4. Euthus checks the appcast on launch and offers the download; the user clicks Install and it relaunches.

Say the word and I will wire steps 5.1–5.2 into the code; you need the hosting URL first.

## Checklist before a release

- Quit the running Euthus before building (the build replaces the bundle under it).
- `Info.plist` versions bumped.
- `swift build` clean; snapshot run (`VC_SNAP=… VC_DEMO=1 .build/debug/Euthus`) looks right.
- Both church Macs updated together when Link messages change (`LinkState`).
