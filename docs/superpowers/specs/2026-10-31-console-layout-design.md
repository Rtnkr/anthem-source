# Console layout for the Scriptures screen

**Intent.** The operator must see at a glance what is on air and what comes next, and send the next thing with one action. Today the same verse is drawn three times, orange carries five meanings, and secondary tools compete with the transport buttons.

**Goals.** One Program monitor, one Preview monitor, one TAKE. Red means on air only. Orange means Take only. At most three suggestions, each takeable. Secondary tools in one menu.

**Non-goals.** Slides, Songs, Studio, settings sheets, the Confidence monitor, and the output canvas renderer stay as they are. No new features.

**Anti-goals.** Any verse drawn more than twice on screen. Any new colour meaning.

**Constraints.** SwiftUI, macOS 26, existing `AppState` API unchanged. Reuse `Panel`, `PanelBox`, `PillButtonStyle`, `IconButtonStyle`, `ScaledCanvas`. Keep the `VC_SNAP`/`DebugSnapshot` hooks working (`Tab`, `Sheet` enums keep their raw values).

## Approaches considered

1. Rearrange only (MainView.swift). Smallest, leaves the colour problem.
2. **Chosen.** Rearrange + colour tokens + Tools menu + toast for commands/word studies. Touches MainView.swift, Style.swift, one small new view.
3. Full re-skin of every screen. Large, not motivated by the problem list.

## Layout (decided)

- Top bar: tabs left (neutral, selected = raised background, no orange); right: `ON AIR` (red fill when live, raised when paused, label shows state), `BLACK`, `CLEAR`, a `Tools` menu (Outputs, Themes, Studio, Alerts, Get help, Settings). Linked-Macs label stays.
- Row 1: `PREVIEW · next` and `PROGRAM · on air` monitors, equal width. Preview footer: step ◀ ▶ + `TAKE ⌘↩` (orange). Program: red border when live and not black; footer has the output picker, theme name, NDI status line, step ◀ ▶, Lexicon button.
- Row 2: `ScriptureBrowser` full width under the monitors. Verse rows: on-air verse gets a red left marker, selected verse gets a neutral outline. Verse numbers neutral.
- Right column (330): Suggestions (verses + quotes only, newest 3, each with queue + TAKE), Queue, Transcript collapsed to a 52pt bar (mic button, status, meter) that expands on click.
- Commands and word studies: a transient toast at the bottom of the Program monitor, 3 s, instead of Suggestions cards. Word-study toast keeps its Show button.

## Colour tokens (Style.swift)

`UI.live` red: ON AIR button, Program border, on-air verse marker only. `UI.accent` orange: TAKE buttons only. Add `UI.selected` (white 0.14) for selection fills.

## Left to the builder

Exact proportions, toast animation, how the collapsed transcript expands (disclosure vs sheet). Snapshot with `VC_SNAP` to tune.
