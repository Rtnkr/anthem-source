import SwiftUI
import UniformTypeIdentifiers

// MARK: - Preview / Program for slides and songs

/// Preview and Program side by side, as on the Scriptures tab. Preview is the slide that goes on next:
/// the one clicked, or else the one after what's live. Live (or ⌘↩) puts it on.
struct SlideMonitors: View {
    @EnvironmentObject var state: AppState
    let slides: [Slide]
    @Binding var pick: Int?

    private var presenting: Bool { !slides.isEmpty && state.activeSlides.map(\.body) == slides.map(\.body) && state.activeSlides.map(\.chords) == slides.map(\.chords) }
    /// The slide Preview shows.
    var next: Int? { Self.next(pick: pick, presenting: presenting, active: state.activeSlideIndex, count: slides.count) }

    /// The clicked slide, else the one after what's live, else the first.
    static func next(pick: Int?, presenting: Bool, active: Int, count: Int) -> Int? {
        if let p = pick, (0..<count).contains(p) { return p }
        if presenting { let n = active + 1; return n < count ? n : nil }
        return count == 0 ? nil : 0
    }

    var body: some View {
        HStack(spacing: 8) {
            Panel("Preview", trailing: { Text("Next").font(.caption.weight(.semibold)).foregroundStyle(UI.dim) }) {
                ZStack {
                    UI.bg
                    ScaledCanvas(content: next.map { .slide(slides[$0]) }, translation: state.outputTranslation("main"),
                                 theme: state.outputTheme("main"), animated: false)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).padding(12)
                }
                Divider().overlay(UI.stroke)
                HStack {
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle())
                    Button { move(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle())
                    Text(next.map { label($0) } ?? state.planNeighbour(1).map { "Up next: \($0.title) — press →" } ?? "Nothing next").font(.caption).foregroundStyle(UI.dim).lineLimit(1)
                    Spacer()
                    Button("Live") { take() }
                        .buttonStyle(.borderedProminent)
                        .disabled(next == nil)
                        .help("Put Preview on screen (Return)")
                }
                .padding(.horizontal, 14).frame(height: 52)
            }
            ProgramMonitor(openLexicon: {})
        }
        .onAppear { state.takePreviewSlide = take }
        .onChange(of: slides) { state.takePreviewSlide = take }    // the closure holds this song's slides
        .onDisappear { if state.tab == .scriptures { state.takePreviewSlide = nil } }
        .onChange(of: state.activeSlideIndex) { pick = nil }   // after each change on air, Preview follows what comes next
        .onChange(of: state.live?.key) { pick = nil }
    }

    private func label(_ i: Int) -> String {
        "Slide \(i + 1) of \(slides.count)" + (slides[i].section.map { " · \($0)" } ?? "")
    }

    private func move(_ d: Int) {
        guard let n = next else { return }
        pick = min(max(n + d, 0), slides.count - 1)
    }

    func take() {
        guard let n = next else { return }
        state.present(slides: slides, at: n)
        pick = nil
    }
}

// MARK: - Slides

struct SlidesView: View {
    @EnvironmentObject var state: AppState
    private var deckID: UUID? { state.deckID }
    @State private var slideID: UUID?
    @State private var pick: Int?

    private var deckIndex: Int? { state.library.decks.firstIndex { $0.id == deckID } }

    var body: some View {
        VSplitView {
            SlideMonitors(slides: deckIndex.map { state.library.decks[$0].slides } ?? [], pick: $pick)
                .frame(minHeight: 260).padding(.bottom, 8)
            deckArea.frame(minHeight: 240).padding(.top, 8)
        }
        .onChange(of: deckID) { pick = nil }
    }

    private var deckArea: some View {
        HStack(spacing: 8) {
            Panel("Decks", trailing: {
                Button { newDeck() } label: { Image(systemName: "plus") }.buttonStyle(IconButtonStyle())
            }) {
                List(selection: $state.deckID) {
                    ForEach(state.library.decks) { d in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(d.slides.count) slides").font(.subheadline).foregroundStyle(UI.dim)
                        }
                        .tag(d.id)
                        .contextMenu { Button("Delete", role: .destructive) { state.library.decks.removeAll { $0.id == d.id } } }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .frame(width: 260)

            if let i = deckIndex {
                deckView(i)
            } else {
                Panel("Slides") {
                    Text("Create a deck with +, or build one from a sermon in Studio.").foregroundStyle(UI.dim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear { state.deckID = deckID ?? state.library.decks.first?.id }
    }

    private func newDeck() {
        let d = Deck(title: "New deck", slides: [Slide(kind: .title, title: "Welcome", body: "")])
        state.library.decks.insert(d, at: 0)
        state.deckID = d.id
    }

    @ViewBuilder
    private func deckView(_ i: Int) -> some View {
        let deck = state.library.decks[i]
        PanelBox {
            VStack(spacing: 10) {
                HStack {
                    TextField("Deck title", text: $state.library.decks[i].title).textFieldStyle(.plain).font(.title3.weight(.semibold))
                    Spacer()
                    if let s = state.slideSuggestion, state.activeSlides == deck.slides, deck.slides.indices.contains(s) {
                        Button { state.present(slides: deck.slides, at: s) } label: { Label("Suggested: slide \(s + 1)", systemImage: "sparkles") }
                            .buttonStyle(.borderedProminent)
                    }
                    Button { addSlide(i) } label: { Label("Add slide", systemImage: "plus") }.buttonStyle(PillButtonStyle())
                    Button { step(-1, deck) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle())
                    Button { step(1, deck) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle())
                        .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                }
                .padding(.horizontal, 14).padding(.top, 10)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12)], spacing: 12) {
                        ForEach(Array(deck.slides.enumerated()), id: \.element.id) { n, slide in
                            let isLive = { if case .slide(let s)? = state.live { return s.id == slide.id } else { return false } }()
                            VStack(spacing: 4) {
                                ScaledCanvas(content: .slide(slide), translation: state.outputTranslation("main"), theme: state.outputTheme("main"), animated: false)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(isLive ? UI.live : slide.id == slideID ? UI.accent : .clear, lineWidth: 3))
                                    .onTapGesture(count: 2) { present(deck, n) }
                                    .onTapGesture { slideID = slide.id; pick = n }
                                HStack {
                                    Text("\(n + 1). \(slide.title)").font(.subheadline).lineLimit(1)
                                    Spacer()
                                    Button { state.library.decks[i].slides.removeAll { $0.id == slide.id } } label: { Image(systemName: "trash").font(.subheadline) }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                }
                if let j = state.library.decks[i].slides.firstIndex(where: { $0.id == slideID }) { editor(i, j) }
            }
        }
    }

    private func editor(_ i: Int, _ j: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Slide title", text: $state.library.decks[i].slides[j].title).textFieldStyle(.roundedBorder)
                Picker("", selection: $state.library.decks[i].slides[j].kind) {
                    Text("Title").tag(Slide.Kind.title); Text("Point").tag(Slide.Kind.point); Text("Text").tag(Slide.Kind.text)
                }.labelsHidden().frame(width: 110)
            }
            if state.library.decks[i].slides[j].kind != .verse {
                TextEditor(text: $state.library.decks[i].slides[j].body).frame(height: 70).scrollContentBackground(.hidden)
                    .background(UI.raised, in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(14)
    }

    private func addSlide(_ i: Int) {
        let s = Slide(kind: .text, title: "New slide", body: "")
        state.library.decks[i].slides.append(s)
        slideID = s.id
    }

    private func present(_ deck: Deck, _ n: Int) { state.present(slides: deck.slides, at: n) }
    private func step(_ d: Int, _ deck: Deck) {
        if state.activeSlides != deck.slides { present(deck, d > 0 ? 0 : deck.slides.count - 1) } else { state.stepSlide(d) }
    }
}

// MARK: - Songs

/// Songs the way the church uses Proclaim: paste ChordPro (or a chords-over-lyrics sheet, converted on the spot) and every
/// output takes what it needs — lyrics for the audience and the lower third, chords for the stage screen.
struct SongsView: View {
    @EnvironmentObject var state: AppState
    private var songID: UUID? { state.songID }
    @State private var showUG = false
    @State private var filter = ""
    @State private var pick: Int?
    @State private var editing = false

    private var index: Int? { state.library.songs.firstIndex { $0.id == songID } }
    private var listed: [Song] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? state.library.songs : state.library.songs.filter { ($0.title + " " + $0.author).lowercased().contains(q) }
    }

    var body: some View {
        VSplitView {
            SlideMonitors(slides: index.map { ChordPro.slides(state.library.songs[$0].lyrics, title: state.library.songs[$0].title) } ?? [], pick: $pick)
                .frame(minHeight: 260).padding(.bottom, 8)
            songArea.frame(minHeight: 300).padding(.top, 8)
        }
        .onChange(of: songID) { pick = nil }
        .sheet(isPresented: $showUG) {
            UltimateGuitarSheet { song in
                state.library.songs.insert(song, at: 0)
                state.songID = song.id; filter = ""
            }
        }
    }

    private var songArea: some View {
        HStack(spacing: 8) {
            Panel("Songs", trailing: {
                Menu {
                    Button { newSong() } label: { Label("New Song", systemImage: "square.and.pencil") }
                    Button { importSong() } label: { Label("Import ChordPro File…", systemImage: "square.and.arrow.down") }
                    Button { showUG = true } label: { Label("Find on Ultimate Guitar…", systemImage: "globe") }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Add a song")
            }) {
                VStack(spacing: 0) {
                    TextField("Search songs", text: $filter).textFieldStyle(.roundedBorder).padding(8)
                    List(selection: $state.songID) {
                        ForEach(listed) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.body.weight(.medium)).lineLimit(1)
                                let sub = [s.author, s.key.map { "Key \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !sub.isEmpty { Text(sub).font(.subheadline).foregroundStyle(UI.dim).lineLimit(1) }
                            }
                            .padding(.vertical, 2)
                            .tag(s.id)
                            .contextMenu {
                                Button("Edit…") { state.songID = s.id; editing = true }
                                Button("Add to Plan") { addToPlan(s) }
                                Divider()
                                Button("Delete", role: .destructive) { state.library.songs.removeAll { $0.id == s.id } }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(width: 250)

            if let i = index {
                songDetail(state.library.songs[i])
            } else {
                Panel("Song") {
                    ContentUnavailableView("No song selected", systemImage: "music.note.list",
                                           description: Text("Pick a song, or add one with + (new, ChordPro file, or Ultimate Guitar)."))
                }
            }
        }
        .onAppear {
            state.songID = songID ?? state.library.songs.first?.id
            if ProcessInfo.processInfo.environment["VC_SONGEDIT"] != nil { editing = true }   // snapshot the editor
        }
        .sheet(isPresented: $editing) {
            if let id = songID { SongEditor(songID: id) }
        }
    }

    private func songDetail(_ song: Song) -> some View {
        let slides = ChordPro.slides(song.lyrics, title: song.title)
        let presenting = !slides.isEmpty && state.activeSlides.map(\.chords) == slides.map(\.chords) && state.activeSlides.map(\.body) == slides.map(\.body)
        let liveIndex: Int? = presenting && { if case .slide? = state.live { return true } else { return false } }() ? state.activeSlideIndex : nil
        let cue = SlideMonitors.next(pick: pick, presenting: presenting, active: state.activeSlideIndex, count: slides.count)
        let inPlan = state.plan.contains { $0.kind == .song && $0.refID == song.id }
        let details = [song.author, song.key.map { "Key \($0)" }, song.ccli.map { "CCLI \($0)" }, "\(slides.count) slides"]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        return PanelBox {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.title3.weight(.semibold)).lineLimit(1)
                        Text(details).font(.subheadline).foregroundStyle(UI.dim).lineLimit(1)
                    }
                    Spacer()
                    Button { addToPlan(song) } label: { Label(inPlan ? "In Plan" : "Add to Plan", systemImage: inPlan ? "checkmark" : "text.badge.plus") }
                        .disabled(inPlan).help("Add this song to the service plan for \(state.planDate.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
                    Button { editing = true } label: { Label("Edit", systemImage: "pencil") }
                        .help("Edit lyrics, chords, key and details")
                }
                .controlSize(.large)
                .padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                if slides.isEmpty {
                    ContentUnavailableView("No lyrics yet", systemImage: "text.alignleft", description: Text("Click Edit to paste the song."))
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                                ForEach(Array(slides.enumerated()), id: \.offset) { n, slide in
                                    card(slide, n, live: liveIndex == n, cued: cue == n)
                                        .id(n)
                                        .onTapGesture(count: 2) { state.present(slides: slides, at: n); pick = nil }
                                        .onTapGesture { pick = n }
                                }
                            }
                            .padding(16)
                        }
                        .onChange(of: liveIndex) { _, n in if let n { withAnimation { proxy.scrollTo(n, anchor: .center) } } }
                    }
                }
            }
        }
    }

    /// One slide as the audience will see it, with its section badge and colour underneath (Proclaim-style).
    private func card(_ slide: Slide, _ n: Int, live: Bool, cued: Bool) -> some View {
        let colour = UI.section(slide.section)
        return VStack(spacing: 0) {
            ScaledCanvas(content: .slide(slide), translation: state.outputTranslation("main"), theme: state.outputTheme("main"), animated: false)
            HStack(spacing: 6) {
                Text(UI.sectionBadge(slide.section))
                    .font(.caption2.weight(.heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(colour, in: RoundedRectangle(cornerRadius: 3))
                Text(slide.section ?? "").font(.caption).foregroundStyle(UI.dim).lineLimit(1)
                Spacer()
                if live || cued {
                    Text(live ? "LIVE" : "PREVIEW").font(.caption2.weight(.heavy))
                        .foregroundStyle(live ? .white : .black)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(live ? UI.live : UI.cue, in: RoundedRectangle(cornerRadius: 3))
                }
                Text("\(n + 1)").font(.caption.monospacedDigit()).foregroundStyle(UI.dim)
            }
            .padding(.horizontal, 8).frame(height: 26)
            .background(UI.raised)
            colour.frame(height: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(live ? UI.live : cued ? UI.cue : UI.stroke, lineWidth: live || cued ? 3 : 1))
        .contentShape(Rectangle())
        .help("Click: Preview · Double-click: Live")
    }

    private func addToPlan(_ song: Song) {
        var items = state.plan
        let at = items.firstIndex { $0.id == state.planItemID }.map { $0 + 1 } ?? items.endIndex
        items.insert(ServiceItem(kind: .song, title: song.title, refID: song.id), at: at)
        state.plan = items
    }

    private func newSong() {
        let s = Song(title: "New song", lyrics: "Verse 1\n[G]First line of the [C]verse\n[D]Second line\n\nChorus\n[C]Chorus [G]line")
        state.library.songs.insert(s, at: 0)
        state.songID = s.id; filter = ""; editing = true
    }

    private func importSong() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText] + ["cho", "chordpro", "chopro", "crd", "pro"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let body = ChordPro.normalize(text)
            let meta = ChordPro.meta(body)
            let s = Song(title: meta.title ?? url.deletingPathExtension().lastPathComponent, author: meta.artist ?? "", key: meta.key, lyrics: body)
            state.library.songs.insert(s, at: 0)
            state.songID = s.id
        }
        filter = ""
    }
}

/// Editing a song, away from the live screens: details and ChordPro on the left, the slides it makes on the right.
struct SongEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let songID: UUID

    var body: some View {
        if let i = state.library.songs.firstIndex(where: { $0.id == songID }) {
            let song = state.library.songs[i]
            let slides = ChordPro.slides(song.lyrics, title: song.title)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    form(i).frame(minWidth: 460)
                    Divider()
                    preview(slides).frame(width: 340)
                }
                Divider()
                HStack {
                    Text("Changes save as you type.").font(.subheadline).foregroundStyle(UI.dim)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).controlSize(.large)
                }
                .padding(14)
            }
            .frame(width: 940, height: 680)
        }
    }

    private func form(_ i: Int) -> some View {
        let text = state.library.songs[i].lyrics
        let needsConvert = !ChordPro.isChordPro(text) && text.split(separator: "\n").contains { ChordPro.isChordOnlyLine(String($0)) }
        return VStack(alignment: .leading, spacing: 12) {
            TextField("Song title", text: $state.library.songs[i].title)
                .textFieldStyle(.plain).font(.title2.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Artist").foregroundStyle(UI.dim)
                    TextField("Artist", text: $state.library.songs[i].author).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Key").foregroundStyle(UI.dim)
                    HStack {
                        TextField("Key", text: optional(i, \.key)).textFieldStyle(.roundedBorder).frame(width: 70)
                        ControlGroup {
                            Button { transpose(i, -1) } label: { Image(systemName: "minus") }.help("Down a semitone")
                            Button { transpose(i, 1) } label: { Image(systemName: "plus") }.help("Up a semitone")
                        }
                        .frame(width: 80)
                        Text("Transpose").font(.subheadline).foregroundStyle(UI.dim)
                        Spacer()
                        Text("CCLI").foregroundStyle(UI.dim)
                        TextField("Number", text: optional(i, \.ccli)).textFieldStyle(.roundedBorder).frame(width: 110)
                    }
                }
            }
            HStack {
                Text("Lyrics & chords").font(.headline)
                Spacer()
                if needsConvert {
                    Button { state.library.songs[i].lyrics = ChordPro.convert(text) } label: { Label("Convert to ChordPro", systemImage: "wand.and.stars") }
                        .buttonStyle(.borderedProminent)
                        .help("Chords sit above the lyrics: put them inline, two lines to a slide")
                }
            }
            TextEditor(text: $state.library.songs[i].lyrics)
                .font(.system(.body, design: .monospaced)).scrollContentBackground(.hidden)
                .padding(8).background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
            Text("A section name on its own line (Verse 1, Chorus) starts a section. A blank line starts a new slide. Chords in [brackets] show only on the stage screen.")
                .font(.subheadline).foregroundStyle(UI.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
    }

    private func preview(_ slides: [Slide]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(slides.count) slides").font(.headline).padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(slides.enumerated()), id: \.offset) { n, slide in
                        HStack(alignment: .top, spacing: 8) {
                            Text(UI.sectionBadge(slide.section))
                                .font(.caption2.weight(.heavy)).foregroundStyle(.white).frame(minWidth: 22)
                                .padding(.vertical, 2).background(UI.section(slide.section), in: RoundedRectangle(cornerRadius: 3))
                            Text(slide.body).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(n + 1)").font(.caption.monospacedDigit()).foregroundStyle(UI.dim)
                        }
                        .padding(8).background(UI.raised, in: RoundedRectangle(cornerRadius: 6))
                    }
                    if slides.isEmpty { Text("Slides appear here as you type.").foregroundStyle(UI.dim) }
                }
                .padding(14)
            }
        }
        .background(UI.bg.opacity(0.5))
    }

    private func optional(_ i: Int, _ path: WritableKeyPath<Song, String?>) -> Binding<String> {
        Binding(get: { state.library.songs[i][keyPath: path] ?? "" },
                set: { state.library.songs[i][keyPath: path] = $0.isEmpty ? nil : $0 })
    }

    private func transpose(_ i: Int, _ steps: Int) {
        state.library.songs[i].lyrics = ChordPro.transpose(state.library.songs[i].lyrics, steps)
        if let k = state.library.songs[i].key, !k.isEmpty { state.library.songs[i].key = ChordPro.transposeChord(k, steps) }
    }
}

/// Search Ultimate Guitar and bring a chord sheet in as a ChordPro song.
struct UltimateGuitarSheet: View {
    let onImport: (Song) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var link = ""
    @State private var results: [UltimateGuitar.Result] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find a song on Ultimate Guitar").font(.title3.weight(.semibold))
            HStack {
                TextField("Song title", text: $query).textFieldStyle(.roundedBorder).onSubmit { Task { await search() } }
                Button("Search") { Task { await search() } }.disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            HStack {
                TextField("…or paste an Ultimate Guitar link", text: $link).textFieldStyle(.roundedBorder).onSubmit { Task { await importLink() } }
                Button("Import") { Task { await importLink() } }.disabled(link.isEmpty || busy)
            }
            if busy { ProgressView().controlSize(.small) }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            List(results) { r in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.song).font(.body.weight(.medium))
                        Text([r.artist, r.key.isEmpty ? "" : "Key \(r.key)", "\(r.votes) votes"].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(UI.dim)
                    }
                    Spacer()
                    Button("Import") { Task { await bring(r.url) } }.disabled(busy)
                }
            }
            .frame(minHeight: 280)
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(18)
        .frame(width: 560, height: 520)
    }

    private func search() async {
        busy = true; error = nil
        defer { busy = false }
        do {
            results = try await UltimateGuitar.search(query)
            if results.isEmpty { error = "No chord sheets found for “\(query)”." }
        } catch { self.error = error.localizedDescription }
    }

    private func importLink() async {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)) else { error = UltimateGuitar.Failure.badURL.localizedDescription; return }
        await bring(url)
    }

    private func bring(_ url: URL) async {
        busy = true; error = nil
        defer { busy = false }
        do {
            let sheet = try await UltimateGuitar.sheet(url)
            onImport(Song(title: sheet.song.isEmpty ? "Imported song" : sheet.song, author: sheet.artist,
                          key: sheet.key.isEmpty ? nil : sheet.key, lyrics: ChordPro.normalize(sheet.content)))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
