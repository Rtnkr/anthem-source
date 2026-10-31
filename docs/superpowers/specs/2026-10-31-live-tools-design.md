# Live tools: type-ahead, book picker, sermon timer, media backgrounds

User requests after the native shell (2026-10-31): Take → Live; the reference box must follow typing before the book name is complete, plus a click-through book/chapter/verse picker; the confidence output needs a timer beside the clock; a chosen folder of pictures and videos appears as a gallery and a pick becomes the live background.

**Decisions.** Timer counts up from Start (Output menu, ⇧⌘R restarts, ⌥⇧⌘R stops). A picked background applies to every audience output and is not saved between launches; confidence outputs ignore it. Media folder is a Settings → Data item and a first-run button in the panel.

**How.** `Canon.completeBook` resolves a typed prefix ("joh 3 16") to the first canon book; `AppState.goToTyped` falls back to it. `BookPicker` popover from the browser toolbar. `AppState.backgroundOverride` is applied inside `outputTheme(_:)` so every consumer (monitors, projector windows, NDI, previews) follows; theme background files may now be absolute paths (`AppPaths.backgroundURL`), and imported themes are stripped of any path containing "/". `MediaPanel` lives in the inspector between Queue and the transcript bar.

**Verified.** VC_TYPED run: joh→John 1:1, joh 3→John 3:1, joh 3 16→John 3:16, ps 2, 1 sa, rom 8 28; xyz→no match. Snapshots: Media panel with thumbnails, picked picture behind the verse on both monitors, picker popover. Timer verified by code only (needs a confidence output window).
