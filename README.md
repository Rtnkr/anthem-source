# Anthem

Anthem is worship presentation software for Mac: songs, scripture, slides, stage screens and stream lower thirds. It listens to a sermon and puts the Bible verses on the church screens as they are
preached. Native macOS app, built with SwiftUI for macOS 14 Sonoma or later (Apple silicon or Intel).
On macOS 14–15, Apple's speech engine is its older recogniser and sermon notes are a basic summary (the on-device
model needs macOS 26). Parakeet, the default, is unchanged; on Intel Macs it runs on the CPU (no Neural Engine).

- Speech runs on the Mac (Apple SpeechTranscriber, optionally NVIDIA Parakeet via Core ML). Audio never leaves the room.
- Spoken references ("turn to John 3:16", "verse 9", "from 8 onwards"), word-for-word quotes and paraphrases are detected.
- Preview and Program monitors, one Live button, queue, suggestions, read-along in the open chapter.
- Up to four outputs: projector displays, floating windows or NDI; themes with image and video backgrounds; a Media
  gallery for live backgrounds; a confidence monitor for the preacher (current verse, next verse, timer, clock);
  a green-key lower third for ATEM/vMix.
- Two Macs on one network link so both show the same verse.
- Sermon notes and slides (phone remote and OSC.
- Ask Anthem (optional, off until you turn it on): prepare songs, slides and services by asking, through the Claude Code on
  your Mac. What you type and what it reads is sent to Anthropic; Anthem asks you before it changes the screens., alerts, phone remote and OSC.

## Install

Download the latest DMG from [Releases](https://github.com/Rtnkr/anthem/releases), drag Anthem to Applications and open it.
macOS will say it cannot verify the developer: open System Settings → Privacy & Security and click **Open Anyway**.
That happens once; later versions are offered when you open Anthem (or through **Anthem → Check for Updates…**).

The app bundles open-licensed Bibles only: KJV, WEB, BSB and ASV (public domain) and the Telugu IRV (CC BY-SA 4.0).
Commercial translations (NIV, ESV, NKJV…) are not included: load your own Zefania/OpenSong XML or MyBible SQLite
files from Documents › Anthem Bibles, or choose a folder in Settings → Scripture. Use only translations you are
licensed to use.

## Build

Open `Package.swift` in Xcode, or:

```
swift build            # debug binary in .build/debug/Anthem
./build_app.sh         # Anthem.app (ad-hoc signed)
```

Microsoft removed the onnxruntime Swift package and its binary downloads, so its source is vendored under
`Vendor/`. The two prebuilt ONNX Runtime 1.19.2 xcframeworks (about 240 MB) are not in git; before the first build run

```
sh tools/fetch-onnxruntime.sh   # downloads them from this repo's releases and checks their SHA-256
```

## Licence

Licensed under MIT or Apache-2.0, at your option (`LICENSE-MIT`, `LICENSE-APACHE`). Third-party components, speech
models and the bundled Bibles keep their own licences: see `NOTICE` and `THIRD-PARTY-NOTICES.md`.

Releases: `docs/SHIPPING.md`. Design notes: `docs/superpowers/specs/`.
