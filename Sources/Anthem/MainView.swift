import SwiftUI

enum Tab: String, CaseIterable, Identifiable { case scriptures = "Scriptures", slides = "Slides", songs = "Songs"; var id: String { rawValue } }
enum Sheet: String, Identifiable { case outputs, alerts, help, lexicon, licence, export, importPackage, quickScreen, legal; var id: String { rawValue } }

struct MainView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    private var current: Tab { state.tab }

    var body: some View {
        NavigationSplitView {
            PlanSidebar()
                .modifier(PinnedToColumn())
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 360)
                .safeAreaInset(edge: .bottom) {
                    if state.settings.link, !state.link.peers.isEmpty {
                        Label(state.link.peers.map(\.name).joined(separator: ", "), systemImage: "link")
                            .font(.caption).foregroundStyle(.green).lineLimit(1).padding(10)
                            .help("Linked Macs")
                    }
                }
        } detail: {
            Group {
                switch current {
                case .scriptures: ScripturesView(openLexicon: { state.sheet = .lexicon }).modifier(PinnedToColumn())
                case .slides: SlidesView().modifier(PinnedToColumn())
                case .songs: SongsView()   // not pinned: under a fixed size its layout loops re-parsing ChordPro (to fix separately)
                }
            }
            .padding(8)
            .overlay(alignment: .top) { OperatorWarnings(speech: state.speech) }
            .frame(minWidth: 480)   // pinned content no longer holds the column open; keep the monitors usable
            .inspector(isPresented: $state.showInspector) {
                InspectorColumn().modifier(PinnedToColumn()).inspectorColumnWidth(min: 280, ideal: 330, max: 440)
                    .modifier(LiveControlsBar())
            }
        }
        .overlay(alignment: .bottom) { OutsideApprovalCard(approvals: state.approvals) }
        .toolbar { toolbarItems }
        .modifier(NoToolbarTitle())   // the bar needs the room for Quick Screens, Logo and Blank screen on a laptop
        .onAppear {
            state.uiAppeared()
            if let t = DebugSnapshot.tab, let tt = Tab(rawValue: t.capitalized) { state.tab = tt }
            if let sh = DebugSnapshot.sheet { state.sheet = Sheet(rawValue: sh) }
        }
        .task {
            if ProcessInfo.processInfo.environment["VC_AUTOLISTEN"] != nil { try? await Task.sleep(for: .seconds(2)); state.toggleListening() }
            await DebugSnapshot.engineTest(state: state)
            await DebugSnapshot.run(state: state)
        }
        .sheet(item: $state.sheet) { s in
            Group { switch s {
            case .outputs: OutputSettingsSheet(close: { state.sheet = nil }).frame(width: 980, height: 620)
            case .alerts: AlertsSheet(close: { state.sheet = nil }).frame(width: 640, height: 520)
            case .help: HelpSheet(close: { state.sheet = nil }).frame(width: 760, height: 640)
            case .lexicon: LexiconSheet(close: { state.sheet = nil }).frame(width: 680, height: 560)
            case .licence: LicenceSheet(close: { state.sheet = nil }).frame(width: 560, height: 420)
            case .export: ExportSheet(close: { state.sheet = nil }).frame(width: 520)
            case .importPackage: ImportSheet(close: { state.sheet = nil; state.importing = nil }).frame(width: 520)
            case .quickScreen: QuickScreenSheet(close: { state.sheet = nil }).frame(width: 520)
            case .legal: LegalSheet(close: { state.sheet = nil }).frame(width: 760, height: 640)
            } }
        }
    }

    /// A fixed bar: library tabs, tools and Listen on the left; the live controls (On Air, Clear Text, Blank Screen) on the right.
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Picker("Library", selection: $state.tab) {
                ForEach(Tab.allCases) { t in Text(t.rawValue).tag(t) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .help("Library")
        }
        // The tools sit in the bar, each one click away (they used to hide in a wrench menu).
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 2) {
                Button { openWindow(id: "studio") } label: { Label("Studio", systemImage: "note.text") }.help("Studio (⇧⌘S)")
                Button { openWindow(id: "themes") } label: { Label("Themes", systemImage: "paintpalette") }.help("Theme Designer (⇧⌘T)")
                Button { state.sheet = .outputs } label: { Label("Outputs", systemImage: "display.2") }.help("Outputs")
                Button { state.sheet = .alerts } label: { Label("Alerts", systemImage: "exclamationmark.bubble") }.help("Alerts")
                Button {
                    state.showAssistant = !(state.showAssistant && state.showInspector)
                    if state.showAssistant { state.showInspector = true }
                } label: { Label("Ask Anthem", systemImage: "sparkles") }.help("Ask Anthem: prepare songs, slides and services")
            }
            .labelStyle(.iconOnly)   // icons keep Logo and Blank screen in the bar on a laptop; names show on hover
        }
        ToolbarItem(placement: .navigation) { ListenControl() }
        // On Air, Clear Text and Blank Screen: at the right end, in the right-hand column's part of the bar when it is
        // open (the detail column's items can't reach over it), else here.
        if !state.showInspector { ToolbarItem(placement: .primaryAction) { LiveControls() } }   // no empty glass platter when hidden
    }
}

/// A column takes exactly the space it is given, top-leading, and clips what does not fit. Without it, a column whose
/// content needed more height than the window (a new suggestion card, an open Media grid) made SwiftUI centre the
/// overflow: the whole window slid up under the toolbar and back, with headers and verse text cut off (26 Nov).
struct PinnedToColumn: ViewModifier {
    func body(content: Content) -> some View { PinnedLayout { content }.clipped() }
}

/// Takes whatever size it is offered and gives exactly that to its content, from the top-leading corner; it never
/// reports the content's minimum upward. A Layout, not a GeometryReader: nested readers (Scriptures has one inside)
/// thrash layout, and that froze the Songs tab.
struct PinnedLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews { s.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// Hides the window title in the toolbar (the app's name, already in the menu bar). macOS 15+; older systems keep it.
struct NoToolbarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: .title) } else { content }
    }
}

// MARK: - Scriptures tab

struct ScripturesView: View {
    @EnvironmentObject var state: AppState
    let openLexicon: () -> Void

    var body: some View {
        VSplitView {
            // Selected and Program side by side; the other screens (stage, ATEM) sit small under Program, as in Proclaim.
            // Program is what matters live, so it gets the larger share (about 60%).
            GeometryReader { geo in
                HStack(spacing: 8) {
                    PreviewMonitor().frame(width: max(260, (geo.size.width - 8) * 0.4))
                    ProgramMonitor(openLexicon: openLexicon, strip: true)
                }
            }
            .frame(minHeight: 260)
            .padding(.bottom, 8)
            ScriptureBrowser().frame(minHeight: 200).padding(.top, 8)
        }
    }
}

/// Suggestions, Queue and the transcript bar, in the inspector so the operator can hide them.
struct InspectorColumn: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if state.showAssistant { AssistantPanel(assistant: state.assistant).padding(8) } else { panels }
    }

    private var panels: some View {
        VStack(spacing: 8) {
            if state.tab == .scriptures {
                SuggestionsPanel().fixedSize(horizontal: false, vertical: true)
            }
            // Open panels share the height; folded ones are just their title bar, stacked at the top.
            QuickScreensPanel().fixedSize(horizontal: false, vertical: true)
            MediaPanel(collapsible: state.tab == .scriptures).layoutPriority(1)
            Spacer(minLength: 0)
        }
        .padding(8)
    }
}

/// What one output shows right now: the confidence layout or the audience canvas with that output's theme.
struct OutputPreview: View {
    @EnvironmentObject var state: AppState
    let output: String

    var body: some View {
        if state.outputConfig(output).layout == .confidence {
            ConfidenceView(output: output, monitor: true).aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            ScaledCanvas(content: state.monitored, translation: state.outputTranslation(output), theme: state.outputTheme(output),
                         alert: state.alert(for: output), blackout: state.blackout)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .topTrailing) {
                    if !state.effectiveOutput(output).enabled { Text(state.outputConfig(output).enabled ? "PRO" : "OFF").font(.caption2.weight(.bold)).foregroundStyle(.white).padding(5).background(.black.opacity(0.7)).padding(4) }
                }
        }
    }
}

/// Songs and Slides: the other screens (stage/confidence, lower third for the ATEM…) in place of Suggestions and Queue.
struct OtherOutputsPanel: View {
    @EnvironmentObject var state: AppState
    private static let keyThemes: Set<String> = ["greenkey", "blackkey", "lowerthird"]
    /// Outputs in use, plus a lower third set up for the switcher even while it is switched off.
    private var others: [String] { state.watchedOutputs }
    private func isKey(_ id: String) -> Bool { state.screenKind(id) == .stream || (state.outputConfig(id).layout != .confidence && Self.keyThemes.contains(state.outputConfig(id).themeID)) }
    private var hasKey: Bool { others.contains(where: isKey) }

    /// One click for the ATEM feed: a free output becomes a Stream / ATEM screen (lower third on green); Outputs opens to pick its HDMI display.
    private func addATEM() {
        guard let id = AppState.outputIDs.first(where: { $0 != "main" && !state.outputConfig($0).enabled }) else { state.sheet = .outputs; return }
        state.setScreenKind(id, .stream)
        var c = state.outputConfig(id)
        c.name = c.name ?? "ATEM"
        c.enabled = true; c.target = "none"   // watched here until its HDMI display is picked; never a pop-up window
        state.outputs[id] = c
        state.sheet = .outputs
    }

    var body: some View {
        Panel("Other screens", trailing: {
            HStack(spacing: 4) {
                WatchMenu()
                if !hasKey {
                    Button { addATEM() } label: { Label("ATEM", systemImage: "plus") }.buttonStyle(PillButtonStyle())
                        .help("Add ATEM Screen")
                }
                Button { state.sheet = .outputs } label: { Image(systemName: "gearshape") }.buttonStyle(IconButtonStyle()).help("Outputs…").accessibilityLabel("Outputs")
            }
        }) {
            if others.isEmpty {
                Text("Choose screens with the eye button.")
                    .font(.subheadline).foregroundStyle(UI.dim).multilineTextAlignment(.center).padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(others, id: \.self) { id in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(state.outputs[id]?.name == nil && isKey(id) ? "ATEM · Lower third" : state.outputTitle(id))
                                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(state.screenKind(id) == .stage ? "STAGE" : state.screenKind(id) == .stream ? "STREAM · KEY" : state.outputTheme(id).name.uppercased())
                                        .font(.caption2.weight(.semibold)).foregroundStyle(UI.dim).lineLimit(1).fixedSize()
                                }
                                OutputPreview(output: id).aspectRatio(16 / 9, contentMode: .fit)
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
    }
}

/// Which screens are watched beside Program, switched-off ones included.
struct WatchMenu: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Menu {
            ForEach(AppState.outputIDs.filter { $0 != "main" }, id: \.self) { id in
                Toggle(state.outputTitle(id) + (state.outputConfig(id).enabled ? "" : " (Off)"),
                       isOn: Binding(get: { state.watchedOutputs.contains(id) }, set: { state.setWatched(id, $0) }))
            }
        } label: { Image(systemName: "eye") }
        .menuIndicator(.hidden).fixedSize().buttonStyle(IconButtonStyle())
        .help("Choose Screens").accessibilityLabel("Choose screens to watch")
    }
}

/// The next thing to go on air. TAKE sends it to Program.
struct PreviewMonitor: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Panel("Selected") {
            ZStack {
                UI.bg
                ScaledCanvas(content: state.preview.map { .verse($0) }, translation: state.outputTranslation("main"),
                             theme: state.outputTheme("main"), animated: false)
                    .clipShape(RoundedRectangle(cornerRadius: 6)).padding(12)
            }
            QueueStrip()
            Divider().overlay(UI.stroke)
            HStack {
                Button { state.stepPreview(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Previous verse in Preview")
                Button { state.stepPreview(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Next verse in Preview")
                Text(state.preview?.label ?? "No verse selected").font(.caption).foregroundStyle(UI.dim).lineLimit(1)
                Spacer(minLength: 0)
                Button { if let p = state.preview { state.addToQueue(p) } } label: { Image(systemName: "text.badge.plus") }
                    .buttonStyle(IconButtonStyle()).disabled(state.preview == nil).help("Add to Queue").accessibilityLabel("Add to queue")
                Button("Show") { state.showPreview() }
                    .buttonStyle(.borderedProminent).fixedSize()
                    .disabled(state.preview == nil)
                    .help("Show (Return)")
            }
            .padding(.horizontal, 14).frame(height: 52)
        }
    }
}

/// What the audience sees right now, on the chosen output.
struct ProgramMonitor: View {
    @EnvironmentObject var state: AppState
    let openLexicon: () -> Void
    /// Scriptures: the other screens as small previews under Program; clicking one makes it the big one.
    var strip = false
    @State private var which = ProcessInfo.processInfo.environment["VC_OUTPUT"] ?? "main"

    private var onAir: Bool { state.displayed != nil && !state.blackout }

    var body: some View {
        Panel("Program", trailing: {
            Text(!state.outputsLive ? "Preview only" : state.blackout ? "Blank" : state.cleared ? "Cleared" : "On air")
                .font(.caption.weight(.semibold)).foregroundStyle(onAir ? UI.live : UI.dim)
        }) {
            ZStack {
                UI.bg
                OutputPreview(output: which).padding(12)
            }
            .overlay(alignment: .bottom) { VideoTransport().padding(16) }
            .overlay(alignment: .bottom) { DetectionToast() }
            if strip {
                let small = (["main"] + state.watchedOutputs).filter { $0 != which }
                if small.count > 0 {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(small, id: \.self) { id in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(state.outputTitle(id)).font(.caption2.weight(.semibold)).foregroundStyle(UI.dim).lineLimit(1)
                                OutputPreview(output: id).aspectRatio(16 / 9, contentMode: .fit)
                            }
                            .frame(maxWidth: 118)
                            .contentShape(Rectangle())
                            .onTapGesture { which = id }
                            .help("Enlarge \(state.outputTitle(id))")
                        }
                        Spacer(minLength: 0)
                        WatchMenu()
                    }
                    .frame(height: 74).padding(.horizontal, 12).padding(.bottom, 6)
                }
            }
            Divider().overlay(UI.stroke)
            HStack(spacing: 8) {
                Picker("", selection: $which) {
                    ForEach(AppState.outputIDs, id: \.self) { Text(state.outputTitle($0)).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).frame(minWidth: 96, maxWidth: 150)
                // Squeezes away first, so a narrow Program column never pushes its controls past its frame.
                ViewThatFits(in: .horizontal) {
                    Text(statusLine).font(.caption2).foregroundStyle(UI.dim).lineLimit(1).fixedSize()
                    Color.clear.frame(width: 0, height: 0)   // hidden rather than a stray letter
                }
                .layoutPriority(-1)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    Button { openLexicon() } label: { Label("Lexicon", systemImage: "character.book.closed.fill").fixedSize() }
                        .buttonStyle(PillButtonStyle())
                    Button { openLexicon() } label: { Image(systemName: "character.book.closed.fill") }
                        .buttonStyle(IconButtonStyle()).help("Lexicon").accessibilityLabel("Lexicon")
                }
                .disabled(!state.settings.wordStudy)
                Button { state.step(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Previous verse")
                Button { state.step(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Next verse")
            }
            .padding(.horizontal, 14).frame(height: 52)
        }
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(onAir ? UI.live : .clear, lineWidth: 2))
    }

    private var statusLine: String {
        let cfg = state.outputConfig(which)
        let theme = state.outputTheme(which).name.uppercased()
        guard cfg.enabled else { return "\(theme) · Off in Outputs" }
        if cfg.target == "ndi" { return "\(theme) · NDI “\(cfg.ndiName)” · \(state.ndi.status)" }
        return theme
    }
}

/// The newest three verses and quotes heard in the sermon, each one Live away from Program.
struct SuggestionsPanel: View {
    @EnvironmentObject var state: AppState

    private var items: [Detection] { Array(state.detections.filter { [.spoken, .quote, .paraphrase].contains($0.kind) }.prefix(3)) }

    var body: some View {
        Panel("Suggestions", trailing: {
            Button { state.clearSuggestions() } label: { Label("Clear", systemImage: "xmark").font(.caption) }.buttonStyle(.plain)
        }) {
            VStack(spacing: 8) {
                if items.isEmpty {
                    Text("Detected verses appear here.")
                        .font(.callout).foregroundStyle(UI.dim).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(items) { d in card(d) }
                Spacer(minLength: 0)
            }
            .padding(10)
        }
    }

    private func card(_ d: Detection) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            // Every card is the same height whatever the column width: a squeezed title once wrapped a letter per line
            // ("Psal/ms/34:1/5"), the column grew past the window and the whole window jumped up under the toolbar.
            HStack(spacing: 6) {
                Text(d.title).font(.headline).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                Spacer(minLength: 4)
                Button { if let r = d.ref { state.addToQueue(r) } } label: { Image(systemName: "text.badge.plus") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Add to queue")
                    .help("Add to Queue")
                Button("Live") { if let r = d.ref { state.show(r) } }.modifier(InspectorProminent()).fixedSize()
            }
            HStack(spacing: 6) {
                Text(d.subtitle).font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(UI.selected, in: Capsule()).lineLimit(1).fixedSize()
                if let s = d.score { Text("\(Int(s * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(UI.dim).fixedSize() }
            }
            Text(d.ref.flatMap { state.translation?.text(for: $0) } ?? " ")
                .font(.caption).foregroundStyle(UI.dim).lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10).background(UI.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { if let r = d.ref { state.goTo(r) } }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { if let r = d.ref { state.goTo(r) } }
    }
}

/// The live controls in the right-hand column's part of the bar, pushed to its right end (the spacer is macOS 26+;
/// older systems show them at the column's left edge).
struct LiveControlsBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.toolbar {
                ToolbarSpacer(.flexible)
                ToolbarItem(placement: .automatic) { LiveControls() }
            }
        } else {
            content.toolbar { ToolbarItem(placement: .automatic) { LiveControls() } }
        }
    }
}

/// The live controls: On Air, Clear Text, Blank Screen.
struct LiveControls: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Toggle("On Air", isOn: $state.outputsLive).toggleStyle(.switch).tint(.red).labelsHidden().controlSize(.small)
                Text(state.outputsLive ? "ON AIR" : "PREVIEW").font(.callout.weight(.heavy))
                    .foregroundStyle(state.outputsLive ? .white : .black)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(state.outputsLive ? UI.live : Color.yellow, in: controlShape(radius: 5))
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 6)
            .help(state.outputsLive ? "On Air (⌘L)" : "Preview Only (⌘L)")
            Button { state.toggleClear() } label: { Label(state.cleared ? "Show Text" : "Clear Text", systemImage: state.cleared ? "text.badge.checkmark" : "xmark.rectangle") }
                .labelStyle(.titleAndIcon).disabled(state.live == nil)
                .help(state.cleared ? "Show Text (⌘K)" : "Clear Text (⌘K)")
            Toggle(isOn: $state.blackout) { Label("Blank Screen", systemImage: "rectangle.fill") }
                .toggleStyle(.button).labelStyle(.titleAndIcon)
                .help("Blank Screen (⌘B)")
        }
        .fixedSize()
    }
}

/// The top bar's record button: start/stop listening, a live level meter so you can see it hears you,
/// and the transcript one click away to check the words are coming through.
struct ListenControl: View {
    @EnvironmentObject var state: AppState
    @State private var showTranscript = false

    var body: some View {
        let on = state.speech.isListening
        HStack(spacing: 6) {
            Button { state.toggleListening() } label: {
                Label(state.speech.isStarting ? "Starting…" : state.speech.isStopping ? "Stopping…" : on ? "Listening" : "Listen",
                      systemImage: on ? "record.circle.fill" : "mic")
                    .foregroundStyle(on ? UI.live : .primary)
            }
            .labelStyle(.titleAndIcon)
            .help(on ? "Stop Listening" : "Start Listening")
            if on { LiveLevelMeter(meter: state.speech.meter, bars: 6).frame(width: 34).scaleEffect(0.8) }
            // The transcript, to check the words are coming through: a small arrow, not another look-alike icon.
            Button { showTranscript.toggle() } label: { Image(systemName: "chevron.down").font(.caption.weight(.semibold)) }
                .accessibilityLabel(showTranscript ? "Hide transcript" : "Show transcript")
                .help("Show Transcript")
                .popover(isPresented: $showTranscript, arrowEdge: .bottom) {
                    TranscriptBar(alwaysOpen: true).frame(width: 420).padding(8)
                }
        }
        .fixedSize()
    }
}

/// Mic control and status in one row; the transcript itself unfolds on demand.
struct TranscriptBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var speech: SpeechEngine   // observed directly: transcript updates don't redraw the whole app
    var alwaysOpen = false
    @AppStorage("transcriptOpen") private var storedOpen = true
    private var expanded: Bool { alwaysOpen || storedOpen }

    var body: some View {
        PanelBox {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button { state.toggleListening() } label: {
                        Label(speech.isStarting ? "Cancel" : speech.isStopping ? "Stopping…" : speech.isListening ? "Stop" : "Listen",
                              systemImage: speech.isListening ? "stop.circle.fill" : "mic.fill")
                            .foregroundStyle(speech.isListening ? UI.live : .green)
                            .font(.headline)
                    }
                    .buttonStyle(.plain)
                    Text(speech.status).font(.caption2).foregroundStyle(UI.dim).lineLimit(1)
                    Spacer()
                    LiveLevelMeter(meter: speech.meter, bars: 10).scaleEffect(0.8)
                    if !alwaysOpen { Button { withAnimation(.easeOut(duration: 0.15)) { storedOpen.toggle() } } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.up").font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(UI.dim).help(expanded ? "Hide Transcript" : "Show Transcript") }
                }
                .padding(.horizontal, 14).frame(height: 52)
                if expanded {
                    Divider().overlay(UI.stroke)
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                if speech.displayText.isEmpty {
                                    Text(speech.isListening ? "Listening…" : "Press Listen to detect verses.")
                                        .foregroundStyle(UI.dim)
                                } else {
                                    Text(speech.displayText).textSelection(.enabled)
                                }
                                Color.clear.frame(height: 1).id("end")
                            }
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        }
                        .onChange(of: speech.displayText) { _, _ in proxy.scrollTo("end") }
                    }
                    .frame(height: 220)
                }
                if let p = speech.problem {
                    Text(p).font(.caption).foregroundStyle(UI.live).padding(.horizontal, 14).padding(.bottom, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// The queue, always in view under the selected verse: one chip per verse, click to show it, × to drop it.
struct QueueStrip: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 6) {
            Text("QUEUE").font(.caption2.weight(.semibold)).foregroundStyle(UI.dim)
            if state.queue.isEmpty {
                Text("Empty").font(.caption).foregroundStyle(UI.dim)
                Spacer()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.queue) { item in
                            HStack(spacing: 5) {
                                Text(item.title).font(.callout.weight(.medium)).lineLimit(1)
                                Button { state.queue.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark").font(.caption2) }.accessibilityLabel("Remove from queue")
                                    .buttonStyle(.plain).foregroundStyle(UI.dim)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(UI.raised, in: Capsule())
                            .contentShape(Capsule())
                            .onTapGesture { state.show(item) }
                            .accessibilityAddTraits(.isButton).accessibilityAction { state.show(item) }
                            .help("Show \(item.title)")
                        }
                    }
                }
                Button { state.clearQueue() } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).foregroundStyle(UI.dim).help("Clear Queue").accessibilityLabel("Clear queue")
            }
        }
        .padding(.horizontal, 14).frame(height: 36)
        .overlay(alignment: .top) { Divider().overlay(UI.stroke) }
    }
}

struct ScriptureBrowser: View {
    @EnvironmentObject var state: AppState
    @State private var field = ""
    @State private var searching = false
    @State private var hits: [VerseHit] = []
    @State private var words: [VerseEntry] = []
    @FocusState private var focused: Bool
    @State private var browsing = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("", selection: $state.selectedID) { ForEach(state.translations) { Text($0.id).tag($0.id) } }
                    .labelsHidden().frame(width: 100)
                    .padding(6).background(UI.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
                HStack {
                    Button { state.searchByTopic.toggle(); focused = true } label: {
                        Image(systemName: state.searchByTopic ? "text.quote" : "book.closed").frame(width: 18)
                    }
                    .buttonStyle(.plain).foregroundStyle(state.searchByTopic ? UI.accent : UI.dim)
                    .help(state.searchByTopic ? "Topic Search (Tab)" : "Reference Search (Tab)")
                    TextField(refPlaceholder, text: $field)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit(submit)
                        .onChange(of: field) { _, _ in typed() }
                    if !field.isEmpty { Button { field = ""; searching = false } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(UI.dim).accessibilityLabel("Clear search") }
                }
                .padding(.horizontal, 12).frame(height: 44)
                .background(UI.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
                Button { state.stepChapter(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Previous chapter")
                Button { state.stepChapter(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Next chapter")
                Button { browsing.toggle() } label: { Image(systemName: "books.vertical") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Browse books")
                    .help("Browse Books")
                    .popover(isPresented: $browsing, arrowEdge: .bottom) { BookPicker() }
            }
            .frame(height: 48)
            .onChange(of: state.focusSearch) { _, _ in focused = true; typed() }
            .onAppear { if ProcessInfo.processInfo.environment["VC_BROWSE"] != nil { browsing = true } }

            VStack(spacing: 0) {
                HStack {
                    Text(searching ? "SEARCH RESULTS" : !books.isEmpty ? "BOOKS" : "\(Canon.name(state.browseBook).uppercased()) \(state.browseChapter)")
                        .font(.callout.weight(.medium)).foregroundStyle(UI.dim)
                    Spacer()
                    if searching { Button("Back to Chapter") { searching = false }.buttonStyle(.plain).font(.caption).foregroundStyle(UI.accent) }
                }
                .padding(.horizontal, 14).frame(height: 38)
                if searching { searchList } else if !books.isEmpty { bookList } else { verseList }
            }
            .background(UI.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
        }
    }

    private var refPlaceholder: String {
        state.searchByTopic ? "Search by topic or phrase" : state.preview?.label ?? "Genesis 1:1"
    }

    /// Book names matching what's been typed so far ("jo" → Joshua, Job, Joel, John, Jonah…), before any chapter number.
    private var books: [Int] {
        let q = field.trimmingCharacters(in: .whitespaces).lowercased()
        guard !state.searchByTopic, focused, !q.isEmpty, !q.contains(where: { $0.isNumber && q.first != $0 }), q.count <= 20 else { return [] }
        return Canon.data.indices.filter { i in
            ([Canon.data[i].name] + Canon.data[i].aliases).contains { $0.lowercased().hasPrefix(q) }
        }.map { $0 + 1 }
    }

    @State private var searchTask: Task<Void, Never>?

    /// Reference mode follows the typing ("john 3:16" selects it as you go); topic mode searches after a short pause.
    private func typed() {
        searchTask?.cancel()
        let q = field.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { searching = false; return }
        if !state.searchByTopic { searching = false; state.goToTyped(q); return }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            runSearch(q)
        }
    }

    /// Embedding + scan of every verse takes a noticeable moment: do it off the main thread, drop it if typing moved on.
    private func runSearch(_ q: String) {
        searchTask?.cancel()
        let index = state.index, translation = state.translation
        searchTask = Task {
            let found = await Task.detached(priority: .userInitiated) {
                (index?.search(q, limit: 15) ?? [], translation?.search(q, limit: 30) ?? [])
            }.value
            guard !Task.isCancelled else { return }
            hits = found.0; words = found.1; searching = true
        }
    }

    private func submit() {
        let q = field.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { focused = false; return }
        if state.searchByTopic { runSearch(q); return }
        defer { focused = false }          // hand the arrow keys back to verse navigation
        if state.goToTyped(q) { field = ""; searching = false; return }
        if let b = books.first { openBook(b); return }
        runSearch(q)                       // not a reference: search by meaning instead
    }

    private func openBook(_ b: Int) {
        state.goTo(VerseRef(book: b, chapter: 1, start: 1))
        field = ""; searching = false; focused = false
    }

    private var bookList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(books, id: \.self) { b in
                    HStack {
                        Text(Canon.name(b)).font(.body.weight(.medium))
                        Spacer()
                        Text("\(state.translation?.lastChapter(b) ?? 0) chapters").font(.caption2).foregroundStyle(UI.dim)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(UI.raised.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .onTapGesture { openBook(b) }
                    .accessibilityAddTraits(.isButton).accessibilityAction { openBook(b) }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 10)
        }
    }

    private var verseList: some View {
        let chapter = state.translation?.verses[state.browseBook]?[state.browseChapter]?.sorted { $0.key < $1.key } ?? []
        // The verse range on air, when it is in this chapter: it gets the red marker.
        let onAir: ClosedRange<Int>? = {
            guard state.displayed != nil, !state.blackout, case .verse(let r)? = state.live, r.book == state.browseBook, r.chapter == state.browseChapter else { return nil }
            return r.start...max(r.start, r.end)
        }()
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(chapter, id: \.key) { n, text in
                        let selected = state.selStart.map { s in n >= min(s, state.selEnd ?? s) && n <= max(s, state.selEnd ?? s) } ?? false
                        let live = onAir?.contains(n) ?? false
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(n)").foregroundStyle(UI.dim).frame(width: 24, alignment: .trailing)
                            Text(text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.body)
                        .padding(.horizontal, 12).padding(.vertical, 11)
                        .background(selected ? UI.selected : UI.raised.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.primary.opacity(0.3) : .clear))
                        .overlay(alignment: .leading) { if live { RoundedRectangle(cornerRadius: 1.5).fill(UI.live).frame(width: 3).padding(.vertical, 6) } }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { focused = false; state.selectVerse(n, extend: false); state.showPreview() }
                        .onTapGesture { focused = false; state.selectVerse(n, extend: NSEvent.modifierFlags.contains(.shift)) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { state.selectVerse(n, extend: false) }
                        .accessibilityAction(named: "Show on screen") { state.selectVerse(n, extend: false); state.showPreview() }
                        .contextMenu {
                            Button("Go Live") { state.show(VerseRef(book: state.browseBook, chapter: state.browseChapter, start: n)) }
                            Button("Add to Queue") { state.addToQueue(VerseRef(book: state.browseBook, chapter: state.browseChapter, start: n)) }
                        }
                        .id(n)
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .onChange(of: state.selStart) { _, n in if let n { withAnimation { proxy.scrollTo(n, anchor: .center) } } }
            .onChange(of: state.browseChapter) { _, _ in proxy.scrollTo(chapter.first?.key ?? 1, anchor: .top) }
        }
    }

    private var searchList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if !hits.isEmpty { section("By meaning") }
                ForEach(hits) { h in result(h.ref, text: state.translation?.text(for: h.ref) ?? "", badge: "\(Int(h.score * 100))%") }
                if !words.isEmpty { section("Exact words") }
                ForEach(words, id: \.ref) { w in result(w.ref, text: w.text, badge: nil) }
            }
            .padding(.horizontal, 10).padding(.bottom, 10)
        }
    }

    private func section(_ t: String) -> some View {
        Text(t.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(UI.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }

    private func result(_ ref: VerseRef, text: String, badge: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(ref.label).font(.callout.weight(.semibold)); Spacer(); if let badge { Text(badge).font(.caption2).foregroundStyle(UI.dim) } }
            Text(text).font(.callout).foregroundStyle(UI.dim).lineLimit(2)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(UI.raised.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.show(ref) }
        .onTapGesture { state.goTo(ref) }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { state.goTo(ref) }
        .accessibilityAction(named: "Show on screen") { state.show(ref) }
    }
}

/// A prominent button inside the inspector column: on macOS 26+ that column is glass, where `.borderedProminent`
/// came out pale cyan with white text; the glass style is the system's own for buttons on glass.
struct InspectorProminent: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) { content.buttonStyle(.glassProminent).tint(.blue) } else { content.buttonStyle(.borderedProminent) }
    }
}

/// What the operator must know at once during a service: listening that has stopped working, or library files that
/// can't be saved. Shown over the top of the window (never moving the layout) until it's fixed.
struct OperatorWarnings: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var speech: SpeechEngine

    var body: some View {
        VStack(spacing: 6) {
            if speech.isListening, let p = speech.problem { warning(p, icon: "mic.slash") }
            if !state.library.unsaved.isEmpty {
                warning("\(state.library.unsaved.joined(separator: ", ")) couldn't be read, so changes to them aren't being saved. Quit Anthem and check the Anthem folder in Application Support.",
                        icon: "externaldrive.badge.exclamationmark")
            }
        }
        .padding(.horizontal, 12).padding(.top, 6)
    }

    private func warning(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.callout.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.92), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
    }
}
