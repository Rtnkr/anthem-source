# Native Mac Shell Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox syntax.

**Goal:** Replace the hand-drawn chrome with NavigationSplitView, toolbar, inspector, menu commands, a Settings scene and two windows, following the system appearance.
**Architecture:** Tokens in Style.swift become semantic so every file adapts. MainView becomes the split view + toolbar + inspector; the top bar is deleted. AnthemApp owns the scenes and commands; `AppState` gains `sheet` and `showInspector` so menus can drive them. SettingsSheet becomes a `SettingsView` for the Settings scene. ThemeDesignerView loses its `close` parameter.
**Tech Stack:** SwiftUI, macOS 26 SDK (27.0 installed). No test target: `swift build` + VC_SNAP snapshot.
**Spec:** docs/superpowers/specs/2026-10-31-native-mac-design.md

## Global Constraints
- Operator window title stays "Anthem" (DebugSnapshot finds it by title). `Tab` raw values unchanged.
- No `.preferredColorScheme`, `.tint(UI.accent)`, `.focusEffectDisabled()` left in the app.
- Never run build_app.sh or point a test copy at real outputs.

## Review Focus
1. Light appearance: every panel, pill, badge and the toast must be legible (no white-on-white). Snapshot in the current system appearance; read the other by code.
2. Menu commands while a text field has focus: ⌘↩ must still TAKE; unmodified keys keep going to the key monitor.
3. Opening Studio/Themes twice must focus the existing window, not stack windows (`Window` scene guarantees one).
4. Inspector hidden: monitors + browser fill the width; nothing is clipped.
5. Sheets opened from the menu while another sheet is up: `state.sheet` is a single optional, so the second replaces the first.

### Task 1: Semantic tokens and native shared controls (Style.swift, DetectionToast.swift)
- [ ] `UI` tokens as in spec. `PillButtonStyle.foreground` default `.primary`. `IconButtonStyle` foreground `.primary`. LevelMeter off-bars `.primary.opacity(0.12)`. `SegmentedChoice` body → native segmented `Picker`. Panel title `.headline`; ModalFrame title `.title2`; SettingRow `.body`/`.callout`.
- [ ] Prominent pills (5 sites: MainView:150,242; SlidesSongsView:60; SettingsViews:429; ThemeDesignerView:35) → `.buttonStyle(.borderedProminent)`.
- [ ] `swift build`. Commit "Native: semantic colours and system text styles".

### Task 2: App scenes and commands (AnthemApp.swift, AppState.swift, ThemeDesignerView.swift, SettingsViews.swift)
- [ ] `AppState`: `@Published var sheet: Sheet?`, `@Published var showInspector = true`. `Sheet` enum → `outputs, alerts, help, lexicon`.
- [ ] `ThemeDesignerView`: drop `close`, the Close button, `.background(UI.bg)`, `.preferredColorScheme`.
- [ ] `SettingsSheet` → `struct SettingsView: View` = `TabView` of six pages, each `ScrollView { Page() }.tabItem { Label(name, systemImage:) }`, `.frame(width: 760, height: 560)`.
- [ ] `AnthemApp.body`: `Window("Anthem", id: "operator")` unchanged content; `.commands { OutputCommands; View inspector; Window Studio/Themes; Help }`; `Settings { SettingsView().environmentObject(state) }`; `Window("Studio", id: "studio") { SermonsView() }` 1100×720 default; `Window("Theme Designer", id: "themes") { ThemeDesignerView() }` 1240×780 default.
- [ ] `swift build`. Commit "Native: Settings scene, Studio and Theme Designer windows, Output menu".

### Task 3: Split view, toolbar, inspector (MainView.swift)
- [ ] `MainView`: `NavigationSplitView { sidebar } detail: { content.inspector(isPresented: $state.showInspector) { InspectorColumn() } }` with `.toolbar { … }`, `.sheet(item: $state.sheet)`, `.navigationSubtitle(tab)`. Delete `topBar`. Remove `.preferredColorScheme`, `.tint`, `.focusEffectDisabled`.
- [ ] Sidebar: `List(selection: $tab)`: Section "Library" = Tab cases with icons (book, rectangle.on.rectangle, music.note); Section "Tools" = Studio (openWindow "studio"), Theme Designer (openWindow "themes"), Outputs… (sheet). Column width min 170 ideal 200.
- [ ] Toolbar: `.navigation`: ◀ ▶ (`state.step`). `.primaryAction` group: Take (`.borderedProminent`, disabled when preview nil) · Toggle On Air (`.toggleStyle(.button)`, `.tint(.red)`, label "On Air" + "dot.radiowaves.left.and.right") · Toggle Black (`.toggleStyle(.button)`) · Button Clear · Button Alerts (sheet) · Button inspector toggle ("sidebar.trailing").
- [ ] `ScripturesView` = `VSplitView { monitors HStack .frame(minHeight: 260); ScriptureBrowser().frame(minHeight: 200) }`. `InspectorColumn` = `VStack(spacing: 8) { SuggestionsPanel(); QueuePanel(); TranscriptBar() }.padding(8)`, `.inspectorColumnWidth(min: 280, ideal: 330, max: 440)`.
- [ ] PreviewMonitor TAKE loses `.keyboardShortcut` (menu owns ⌘↩); label "Take". Program border `.red`. BLACK badge `.primary`; selection stroke `.primary.opacity(0.3)`.
- [ ] Text styles in MainView/DetectionToast via the size→style map (15sb→headline, 14→body, 13→callout, 12→caption, 11/10→caption2).
- [ ] `swift build`. Commit "Native: sidebar, toolbar, inspector and resizable split replace the custom chrome".

### Task 4: Snapshot
- [ ] `VC_SNAP=… VC_DEMO=1 .build/debug/Anthem`; read PNG; check Review Focus 1 and 4 by eye; tune; commit "Native: tune from snapshot".
