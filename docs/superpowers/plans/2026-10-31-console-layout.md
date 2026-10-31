# Console Layout Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild the Scriptures screen as Preview + Program monitors with one TAKE, red for on-air only, orange for Take only, tools in one menu.

**Architecture:** All UI lives in `Sources/Euthus/MainView.swift` (screen) and `Sources/Euthus/Style.swift` (tokens, shared controls). `AppState` is not changed: Suggestions filters `state.detections` by kind; the toast watches the newest command/word detection. Old panels that the new ones replace are deleted, not kept.

**Tech Stack:** SwiftUI, macOS 26, SwiftPM. No test target exists; verification is `swift build` and a self-snapshot (`VC_SNAP=<png> VC_DEMO=1 .build/debug/Euthus`), which never links to the real running app.

**Spec:** `docs/superpowers/specs/2026-10-31-console-layout-design.md`

## Global Constraints

- `Tab` and `Sheet` enum raw values unchanged (DebugSnapshot reads them).
- `UI.live` appears only on: ON AIR button, Program border, on-air verse marker. `UI.accent` only on TAKE buttons (Preview footer, Suggestions rows).
- No verse canvas drawn more than twice on the Scriptures screen.
- Reuse `Panel`, `PanelBox`, `PillButtonStyle`, `IconButtonStyle`, `ScaledCanvas`; no new dependencies.
- Never run `build_app.sh` or point a test copy at real outputs; the user's real app may be running.

## Review Focus

1. Outputs paused (`outputsLive == false`): Program must show the dimmed canvas with "PAUSED", ON AIR button must read as off. Check in snapshot with the toggle flipped.
2. Blackout on: Program border must not be red (spec: red = on air and not black); canvas shows black.
3. Empty state: no preview, no live, no detections, no queue. Monitors show placeholders, Suggestions shows hint text, nothing crashes on `state.preview == nil` TAKE.
4. Live content is a slide, not a verse: no verse in the chapter list gets the on-air marker; Program renders the slide.
5. Rapid command detections: toast shows the newest and resets its 3 s timer; it never stacks or blocks clicks beneath it.

---

### Task 1: Tokens and dead control removal (Style.swift)

**Files:** Modify `Sources/Euthus/Style.swift`

- [ ] Add `static let selected = Color.white.opacity(0.14)` to `UI`.
- [ ] Delete `struct TopIcon` (replaced by the Tools menu in Task 2). Task 2 removes its only callers in the same commit series; build will fail between tasks, so commit Tasks 1+2 together.

### Task 2: Top bar (MainView.swift `topBar`)

**Files:** Modify `Sources/Euthus/MainView.swift` (`topBar`)

- [ ] Tabs: selected background `UI.selected`, not `UI.accent`.
- [ ] Replace LIVE button with ON AIR: `PillButtonStyle(fill: state.outputsLive ? UI.live : UI.raised)`, label `Text(state.outputsLive ? "ON AIR" : "PAUSED")` with the dot; width 92, height 38. Same `.help` text.
- [ ] BLACK unchanged. CLEAR: `PillButtonStyle()` neutral (no orange outline).
- [ ] Replace six `TopIcon`s with `Menu { Button("Outputs", systemImage: "display.2") { sheet = .outputs } … Settings } label: { Label("Tools", systemImage: "ellipsis.circle") }` styled `.menuStyle(.borderlessButton)` inside a 38pt raised pill. Order: Outputs, Themes, Studio, Alerts, Get help, Settings.
- [ ] `swift build` passes. Commit: "Console: top bar with stateful ON AIR and a Tools menu".

### Task 3: Monitors row (MainView.swift)

**Files:** Modify `Sources/Euthus/MainView.swift`: delete `LiveDisplayPanel`, `MainOutputPanel`, `PreviewPanel`; add `PreviewMonitor`, `ProgramMonitor`.

**Interfaces:** `struct PreviewMonitor: View` (no params). `struct ProgramMonitor: View { let openLexicon: () -> Void }`, keeps `@State which = "main"`.

- [ ] `PreviewMonitor`: `Panel("PREVIEW · next", trailing: { EmptyView() })`; body = `ScaledCanvas(content: state.preview.map { .verse($0) }, translation: outputTranslation("main"), theme: outputTheme("main"), animated: false)` on `UI.bg`, padding 12; footer 52pt: step ◀ ▶ (`state.stepPreview(±1)`, `IconButtonStyle`), `Spacer`, `Button("TAKE  ⌘↩") { state.showPreview() }` with `PillButtonStyle(fill: UI.accent)` and `.keyboardShortcut(.return, modifiers: [.command])`, disabled when `state.preview == nil`.
- [ ] `ProgramMonitor`: `Panel("PROGRAM · on air", trailing: { paused/black badge as LiveDisplayPanel had })`; body = `ScaledCanvas(content: state.displayed, …outputTranslation(which), outputTheme(which), alert: state.alert, blackout: state.blackout)` with `.opacity(outputsLive ? 1 : 0.35)` and "OFF" overlay when output disabled; footer 52pt: output `Picker` (width 150, `.menu`), theme name dim, `statusLine` dim (moved from MainOutputPanel), `Spacer`, Lexicon button (`PillButtonStyle()`, disabled when `!settings.wordStudy`), step ◀ ▶ (`state.step(±1)`).
- [ ] Program border: `.overlay(RoundedRectangle(cornerRadius: 10).stroke(state.outputsLive && !state.blackout && state.live != nil ? UI.live : .clear, lineWidth: 2))`.
- [ ] `ScripturesView` body: `HStack(spacing: 8) { VStack(spacing: 8) { HStack(spacing: 8) { PreviewMonitor(); ProgramMonitor(openLexicon:) }.frame(height: geo.size.height * 0.46); ScriptureBrowser() }; rightColumn.frame(width: 330) }`. Right column temporarily = existing `DetectionsPanel` + `QueuePanel` + `TranscriptPanel` so it builds.
- [ ] `swift build` passes. Commit: "Console: Preview and Program monitors replace three verse views".

### Task 4: Right column (MainView.swift)

**Files:** Modify `Sources/Euthus/MainView.swift`: rename `DetectionsPanel` → `SuggestionsPanel`, replace `TranscriptPanel` with `TranscriptBar`; `QueuePanel` unchanged.

**Interfaces:** `struct SuggestionsPanel: View` (no params; lexicon handled by toast). `struct TranscriptBar: View` with `@State private var expanded = false`.

- [ ] `SuggestionsPanel`: title "Suggestions"; `private var items: [Detection] { Array(state.detections.filter { [.spoken, .quote, .paraphrase].contains($0.kind) }.prefix(3)) }`; one card shape (the old `default:` card) with: title, kind badge (neutral `UI.selected` fill), score, queue button, `Button("TAKE") { state.show(r) }` with `PillButtonStyle(fill: UI.accent)`. Empty text: "Verses and quotes heard in the sermon appear here. Newest three."
- [ ] `TranscriptBar`: `PanelBox` with a 52pt header row = mic button (same label/colour logic as before), status text dim, `LiveLevelMeter(bars: 10)`, chevron; tapping the chevron toggles `expanded`; when expanded, the old transcript `ScrollView` appears below at `.frame(height: 220)` with `problem` text. Collapsed is the default.
- [ ] Right column = `VStack(spacing: 8) { SuggestionsPanel(); QueuePanel(); TranscriptBar() }`.
- [ ] `swift build`. Commit: "Console: Suggestions (newest three, takeable), collapsed transcript".

### Task 5: Verse list markers (MainView.swift `ScriptureBrowser.verseList`)

- [ ] Compute `let onAir: Int? = { if case .verse(let r)? = state.live, r.book == state.browseBook, r.chapter == state.browseChapter { return r.start } ; return nil }()` once per body.
- [ ] Row: number text `foregroundStyle(UI.dim)` (was accent); background `selected ? UI.selected : UI.raised.opacity(0.35)`; overlay stroke `selected ? Color.white.opacity(0.35) : .clear`; leading 3pt `RoundedRectangle` in `UI.live` when `n >= onAir && n <= (live range end)` using `r.end` the same way `selected` uses `selEnd`.
- [ ] Search results / book list: no colour change needed (already neutral).
- [ ] `swift build`. Commit: "Console: on-air verse marked red, selection neutral".

### Task 6: Toast for commands and word studies (new file)

**Files:** Create `Sources/Euthus/DetectionToast.swift`; modify `ProgramMonitor` to overlay it at `.bottom`.

**Interfaces:** `struct DetectionToast: View { let openLexicon: () -> Void }`.

- [ ] `DetectionToast`: `@State private var shown: Detection?`; `.onChange(of: state.detections.first?.id)` → if `first.kind` is `.command` or `.word`, set `shown = first` and restart a `Task` that sleeps 3 s then clears if the id matches. Layout: capsule `UI.raised` 0.95, icon (`waveform` / `character.book.closed.fill`), title, subtitle dim; for `.word` a `Button("Show") { if let e = shown?.entry { state.showWord(e) } }` neutral pill. `.allowsHitTesting(shown != nil)`, `.transition(.move(edge: .bottom).combined(with: .opacity))`, `.animation(.easeOut(duration: 0.2), value: shown?.id)`.
- [ ] `swift build`. Commit: "Console: commands and word studies surface as a toast".

### Task 7: Snapshot verification

- [ ] `swift build` (debug). Run `VC_SNAP=/private/tmp/claude-501/-Users-ratnakarb/6f0e7f8d-0e61-42f2-bea3-440d685c513d/scratchpad/console.png VC_DEMO=1 .build/debug/Euthus &` then wait for the file, kill the process. Read the PNG.
- [ ] Check against Review Focus 1–4 by eye: ON AIR red, Program red border, John 3:16 marked in list, three suggestions, transcript collapsed, no duplicate canvas beyond Preview+Program.
- [ ] Commit any proportion tweaks: "Console: tune proportions from snapshot".
