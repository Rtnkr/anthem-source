# Anthem

Anthem is worship presentation software for Mac: songs, scripture, slides, stage screens and stream lower thirds. It listens to a sermon and puts the Bible verses on the church screens as they are
preached. Native macOS app, built with SwiftUI for macOS 14 Sonoma or later (Apple silicon or Intel).
On macOS 14–15, Apple's speech engine is its older recogniser and sermon notes are a basic summary (the on-device
model needs macOS 26). Parakeet, the default, is unchanged; on Intel Macs it runs on the CPU (no Neural Engine).

- Speech runs on the Mac (Apple SpeechTranscriber, optionally NVIDIA Parakeet via Core ML). Nothing leaves the room.
- Spoken references ("turn to John 3:16", "verse 9", "from 8 onwards"), word-for-word quotes and paraphrases are detected.
- Preview and Program monitors, one Live button, queue, suggestions, read-along in the open chapter.
- Up to four outputs: projector displays, floating windows or NDI; themes with image and video backgrounds; a Media
  gallery for live backgrounds; a confidence monitor for the preacher (current verse, next verse, timer, clock);
  a green-key lower third for ATEM/vMix.
- Two Macs on one network link so both show the same verse.
- Sermon notes and slides (on-device model), songs, alerts, phone remote and OSC.

## Install

Download the latest DMG from [Releases](https://github.com/Rtnkr/euthus/releases), drag Anthem to Applications and open it.
macOS will say it cannot verify the developer: open System Settings → Privacy & Security and click **Open Anyway**.
That happens once; later versions arrive through **Anthem → Check for Updates…**.

The app includes the public-domain King James Version. Put other Bibles (Zefania/OpenSong XML or MyBible SQLite)
in Documents › Anthem Bibles, or choose a folder in Settings → Scripture. Use only translations you are licensed to use.

## Build

Open `Package.swift` in Xcode, or:

```
swift build            # debug binary in .build/debug/Euthus (the target keeps its old name)
./build_app.sh         # Anthem.app (ad-hoc signed)
```

Releases: `docs/SHIPPING.md`. Design notes: `docs/superpowers/specs/`.
