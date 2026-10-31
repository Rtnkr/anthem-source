import SwiftUI

enum Tab: String, CaseIterable, Identifiable { case scriptures = "Scriptures", slides = "Slides", songs = "Songs"; var id: String { rawValue } }
enum Sheet: String, Identifiable { case settings, outputs, themes, studio, alerts, help, lexicon; var id: String { rawValue } }

struct MainView: View {
    @EnvironmentObject var state: AppState
    @State private var tab = Tab.scriptures
    @State private var sheet: Sheet?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Group {
                switch tab {
                case .scriptures: ScripturesView(openLexicon: { sheet = .lexicon })
                case .slides: SlidesView()
                case .songs: SongsView()
                }
            }
            .padding(8)
        }
        .background(UI.bg)
        .focusEffectDisabled()
        .onAppear {
            state.uiAppeared()
            if let t = DebugSnapshot.tab, let tt = Tab(rawValue: t.capitalized) { tab = tt }
            if let sh = DebugSnapshot.sheet { sheet = Sheet(rawValue: sh) }
        }
        .task {
            if ProcessInfo.processInfo.environment["VC_AUTOLISTEN"] != nil { try? await Task.sleep(for: .seconds(2)); state.toggleListening() }
            await DebugSnapshot.engineTest(state: state)
            await DebugSnapshot.run(state: state)
        }
        .preferredColorScheme(.dark)
        .tint(UI.accent)
        .sheet(item: $sheet) { s in
            Group { switch s {
            case .settings: SettingsSheet(close: { sheet = nil }).frame(width: 980, height: 640)
            case .outputs: OutputSettingsSheet(close: { sheet = nil }).frame(width: 980, height: 620)
            case .themes: ThemeDesignerView(close: { sheet = nil }).frame(minWidth: 1240, minHeight: 780)
            case .studio: ModalFrame(title: "Studio — sermon notes & slides", close: { sheet = nil }) { SermonsView() }.frame(width: 1100, height: 720)
            case .alerts: AlertsSheet(close: { sheet = nil }).frame(width: 640, height: 520)
            case .help: HelpSheet(close: { sheet = nil }).frame(width: 760, height: 640)
            case .lexicon: LexiconSheet(close: { sheet = nil }).frame(width: 680, height: 560)
            } }
            .tint(UI.accent).preferredColorScheme(.dark).focusEffectDisabled()
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            ForEach(Tab.allCases) { t in
                Button(t.rawValue) { tab = t }
                    .buttonStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tab == t ? .white : UI.dim)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(tab == t ? UI.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
            }
            Spacer()
            if state.settings.link, !state.link.peers.isEmpty {
                Label(state.link.peers.map(\.name).joined(separator: ", "), systemImage: "link")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.green).lineLimit(1)
                    .help("Linked: these Macs show the same verse")
            }
            Button { state.outputsLive.toggle() } label: {
                HStack(spacing: 6) {
                    Circle().fill(.white.opacity(state.outputsLive ? 1 : 0.35)).frame(width: 8, height: 8)
                    Text(state.outputsLive ? "ON AIR" : "PAUSED")
                }
                .frame(width: 92, height: 38)
            }
            .buttonStyle(PillButtonStyle(fill: state.outputsLive ? UI.live : UI.raised))
            .help("Outputs are showing live content. Turn off to stage content without sending it.")
            Button("BLACK") { state.blackout.toggle() }
                .buttonStyle(PillButtonStyle(fill: state.blackout ? .white : UI.raised, foreground: state.blackout ? .black : .white))
                .frame(height: 38)
            Button("CLEAR") { state.clear() }
                .buttonStyle(PillButtonStyle())
                .frame(height: 38)
            Divider().frame(height: 36).padding(.horizontal, 4)
            Menu {
                Button("Outputs", systemImage: "display.2") { sheet = .outputs }
                Button("Themes", systemImage: "paintpalette") { sheet = .themes }
                Button("Studio", systemImage: "note.text") { sheet = .studio }
                Button("Alerts", systemImage: "exclamationmark.bubble") { sheet = .alerts }
                Button("Get help", systemImage: "questionmark.bubble") { sheet = .help }
                Button("Settings", systemImage: "gearshape") { sheet = .settings }
            } label: {
                Label("Tools", systemImage: "ellipsis.circle").font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(width: 90, height: 38)
            .background(UI.raised, in: RoundedRectangle(cornerRadius: 9))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

// MARK: - Scriptures tab

struct ScripturesView: View {
    @EnvironmentObject var state: AppState
    let openLexicon: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        TranscriptPanel().frame(width: geo.size.width * 0.24)
                        DetectionsPanel(openLexicon: openLexicon).frame(width: geo.size.width * 0.29)
                        LiveDisplayPanel()
                    }
                    .frame(height: geo.size.height * 0.52)
                    HStack(spacing: 8) {
                        ScriptureBrowser()
                        PreviewPanel().frame(width: geo.size.width * 0.36)
                    }
                }
            }
            VStack(spacing: 8) {
                MainOutputPanel(openLexicon: openLexicon)
                QueuePanel()
            }
            .frame(width: 330)
        }
    }
}

struct TranscriptPanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Panel("Live transcript", trailing: { LiveLevelMeter(meter: state.speech.meter, bars: 10).scaleEffect(0.8) }) {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            if state.speech.displayText.isEmpty {
                                Text(state.speech.isListening ? "Listening… start speaking." : "Press “Start transcribing” and speak. Verses are detected as you say them.")
                                    .foregroundStyle(UI.dim)
                            } else {
                                Text(state.speech.displayText).textSelection(.enabled)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }
                    .onChange(of: state.speech.displayText) { _, _ in proxy.scrollTo("end") }
                }
                if let p = state.speech.problem {
                    Text(p).font(.system(size: 12)).foregroundStyle(UI.live).padding(.horizontal, 14).padding(.bottom, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider().overlay(UI.stroke)
                HStack {
                    Button { state.toggleListening() } label: {
                        Label(state.speech.isListening ? "Stop transcribing" : "Start transcribing",
                              systemImage: state.speech.isListening ? "stop.circle.fill" : "mic.fill")
                            .foregroundStyle(state.speech.isListening ? UI.live : .green)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text(state.speech.status).font(.system(size: 11)).foregroundStyle(UI.dim).lineLimit(1)
                }
                .padding(.horizontal, 14).frame(height: 52)
            }
        }
    }
}

struct DetectionsPanel: View {
    @EnvironmentObject var state: AppState
    let openLexicon: () -> Void

    var body: some View {
        Panel("Recent detections", trailing: {
            Button { state.detections.removeAll() } label: { Label("Clear all", systemImage: "xmark").font(.system(size: 12)) }.buttonStyle(.plain)
        }) {
            ScrollView {
                LazyVStack(spacing: 8) {
                    if state.detections.isEmpty {
                        Text("Detected verses, quotes, voice commands and word studies appear here.")
                            .font(.system(size: 13)).foregroundStyle(UI.dim).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(state.detections) { d in card(d) }
                }
                .padding(10)
            }
        }
    }

    @ViewBuilder
    private func card(_ d: Detection) -> some View {
        switch d.kind {
        case .command:
            HStack {
                Image(systemName: "waveform").foregroundStyle(UI.accent)
                Text(d.title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(d.subtitle).font(.system(size: 11)).foregroundStyle(UI.dim)
            }
            .padding(10).background(UI.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        case .word:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(d.title).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button("Show") { if let e = d.entry { state.showWord(e) } }.buttonStyle(PillButtonStyle()).controlSize(.small)
                }
                Text(d.subtitle).font(.system(size: 12)).foregroundStyle(UI.dim)
            }
            .padding(10).background(UI.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        default:
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(d.title).font(.system(size: 14, weight: .semibold))
                    Text(d.subtitle).font(.system(size: 10, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(d.kind == .spoken ? UI.accent.opacity(0.25) : Color.blue.opacity(0.25), in: Capsule()).fixedSize()
                    if let s = d.score { Text("\(Int(s * 100))%").font(.system(size: 10)).foregroundStyle(UI.dim) }
                    Spacer()
                    Button { if let r = d.ref { state.addToQueue(r) } } label: { Image(systemName: "text.badge.plus") }.buttonStyle(IconButtonStyle())
                    Button("Show") { if let r = d.ref { state.show(r) } }.buttonStyle(PillButtonStyle(fill: UI.accent))
                }
                if let r = d.ref, let t = state.translation?.text(for: r) {
                    Text(t).font(.system(size: 12)).foregroundStyle(UI.dim).lineLimit(2)
                }
            }
            .padding(10).background(UI.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture { if let r = d.ref { state.goTo(r) } }
        }
    }
}

struct LiveDisplayPanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Panel("Live display", trailing: {
            if !state.outputsLive { Text("OUTPUT PAUSED").font(.system(size: 10, weight: .bold)).foregroundStyle(UI.live) }
            else if state.blackout { Text("BLACK").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
        }) {
            GeometryReader { geo in
                ZStack {
                    UI.bg
                    ScaledCanvas(content: state.live, translation: state.outputTranslation("main"), theme: state.outputTheme("main"),
                                 alert: state.alert, blackout: state.blackout)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(12)
                        .opacity(state.outputsLive ? 1 : 0.35)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
}

struct MainOutputPanel: View {
    @EnvironmentObject var state: AppState
    let openLexicon: () -> Void
    @State private var which = "main"

    var body: some View {
        PanelBox {
            VStack(spacing: 12) {
                HStack {
                    Picker("", selection: $which) {
                        ForEach(AppState.outputIDs, id: \.self) { Text(AppState.outputTitle($0)).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).font(.system(size: 15, weight: .semibold)).frame(width: 160)
                    Spacer()
                    Text(state.outputTheme(which).name.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(UI.dim)
                }
                .padding(.bottom, 2)
                ScaledCanvas(content: state.displayed, translation: state.outputTranslation(which), theme: state.outputTheme(which),
                             alert: state.alert, blackout: state.blackout)
                    .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .topTrailing) {
                        if !state.outputConfig(which).enabled { Text("OFF").font(.system(size: 10, weight: .bold)).padding(5).background(.black.opacity(0.7)) }
                    }
                HStack {
                    Button { openLexicon() } label: { Label("Lexicon", systemImage: "character.book.closed.fill") }
                        .buttonStyle(PillButtonStyle()).disabled(!state.settings.wordStudy)
                    Spacer()
                    Button { state.step(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle())
                    Button { state.step(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle())
                }
                if let line = statusLine { Text(line).font(.system(size: 11)).foregroundStyle(UI.dim).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(14)
        }
        .frame(height: 316)
    }

    private var statusLine: String? {
        let cfg = state.outputConfig(which)
        guard cfg.enabled else { return "Output is disabled — enable it in Outputs." }
        if cfg.target == "ndi" { return "NDI “\(cfg.ndiName)” · \(state.ndi.status)" }
        return nil
    }
}

struct QueuePanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Panel("Queue", trailing: {
            Button { state.queue.removeAll() } label: { Label("Clear all", systemImage: "xmark").font(.system(size: 12)) }.buttonStyle(.plain)
        }) {
            List {
                if state.queue.isEmpty {
                    Text("Add verses with the + button, or right-click a verse.").font(.system(size: 12)).foregroundStyle(UI.dim)
                        .listRowBackground(Color.clear)
                }
                ForEach(state.queue) { item in
                    HStack {
                        Text(item.title).font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button { state.queue.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark").font(.system(size: 10)) }.buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture { state.show(item) }
                    .listRowBackground(Color.clear)
                }
                .onMove { state.queue.move(fromOffsets: $0, toOffset: $1) }
            }
            .scrollContentBackground(.hidden)
        }
    }
}

struct PreviewPanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Panel("Preview", trailing: {
            HStack {
                Button { if let p = state.preview { state.addToQueue(p) } } label: { Image(systemName: "text.badge.plus") }.buttonStyle(IconButtonStyle())
                Button("Go live") { state.showPreview() }.buttonStyle(PillButtonStyle(fill: UI.accent))
                    .keyboardShortcut(.return, modifiers: [.command])
            }
        }) {
            ZStack {
                UI.bg
                ScaledCanvas(content: state.preview.map { .verse($0) }, translation: state.outputTranslation("main"),
                             theme: state.outputTheme("main"), animated: false)
                    .clipShape(RoundedRectangle(cornerRadius: 6)).padding(14)
            }
        }
    }
}

struct ScriptureBrowser: View {
    @EnvironmentObject var state: AppState
    @State private var field = ""
    @State private var searching = false
    @State private var hits: [VerseHit] = []
    @State private var words: [VerseEntry] = []
    @FocusState private var focused: Bool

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
                    .help(state.searchByTopic ? "Topic search — finds verses by meaning. Tab switches to reference search."
                                              : "Reference search — type a book and chapter. Tab switches to topic search.")
                    TextField(refPlaceholder, text: $field)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit(submit)
                        .onChange(of: field) { _, _ in typed() }
                    if !field.isEmpty { Button { field = ""; searching = false } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(UI.dim) }
                }
                .padding(.horizontal, 12).frame(height: 44)
                .background(UI.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
                Button { state.stepChapter(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle())
                Button { state.stepChapter(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle())
            }
            .frame(height: 48)
            .onChange(of: state.focusSearch) { _, _ in focused = true; typed() }

            VStack(spacing: 0) {
                HStack {
                    Text(searching ? "SEARCH RESULTS" : !books.isEmpty ? "BOOKS" : "\(Canon.name(state.browseBook).uppercased()) \(state.browseChapter)")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(UI.dim)
                    Spacer()
                    if searching { Button("Back to chapter") { searching = false }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(UI.accent) }
                }
                .padding(.horizontal, 14).frame(height: 38)
                if searching { searchList } else if !books.isEmpty { bookList } else { verseList }
            }
            .background(UI.panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
        }
    }

    private var refPlaceholder: String {
        state.searchByTopic ? "Search by topic or phrase — “do not worry about tomorrow”" : state.preview?.label ?? "Genesis 1:1"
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
                        Text(Canon.name(b)).font(.system(size: 14, weight: .medium))
                        Spacer()
                        Text("\(state.translation?.lastChapter(b) ?? 0) chapters").font(.system(size: 11)).foregroundStyle(UI.dim)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(UI.raised.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .onTapGesture { openBook(b) }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 10)
        }
    }

    private var verseList: some View {
        let chapter = state.translation?.verses[state.browseBook]?[state.browseChapter]?.sorted { $0.key < $1.key } ?? []
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(chapter, id: \.key) { n, text in
                        let selected = state.selStart.map { s in n >= min(s, state.selEnd ?? s) && n <= max(s, state.selEnd ?? s) } ?? false
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(n)").foregroundStyle(UI.accent).frame(width: 24, alignment: .trailing)
                            Text(text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 14))
                        .padding(.horizontal, 12).padding(.vertical, 11)
                        .background(selected ? UI.accent.opacity(0.18) : UI.raised.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? UI.accent : .clear))
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { focused = false; state.selectVerse(n, extend: false); state.showPreview() }
                        .onTapGesture { focused = false; state.selectVerse(n, extend: NSEvent.modifierFlags.contains(.shift)) }
                        .contextMenu {
                            Button("Go live") { state.show(VerseRef(book: state.browseBook, chapter: state.browseChapter, start: n)) }
                            Button("Add to queue") { state.addToQueue(VerseRef(book: state.browseBook, chapter: state.browseChapter, start: n)) }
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
        Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(UI.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }

    private func result(_ ref: VerseRef, text: String, badge: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(ref.label).font(.system(size: 13, weight: .semibold)); Spacer(); if let badge { Text(badge).font(.system(size: 11)).foregroundStyle(UI.dim) } }
            Text(text).font(.system(size: 13)).foregroundStyle(UI.dim).lineLimit(2)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(UI.raised.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.show(ref) }
        .onTapGesture { state.goTo(ref) }
    }
}
