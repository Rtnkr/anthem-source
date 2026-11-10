import SwiftUI
import UniformTypeIdentifiers

// MARK: - Slides

struct SlidesView: View {
    @EnvironmentObject var state: AppState
    @State private var deckID: UUID?
    @State private var slideID: UUID?

    private var deckIndex: Int? { state.library.decks.firstIndex { $0.id == deckID } }

    var body: some View {
        HStack(spacing: 8) {
            Panel("Decks", trailing: {
                Button { newDeck() } label: { Image(systemName: "plus") }.buttonStyle(IconButtonStyle())
            }) {
                List(selection: $deckID) {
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
        .onAppear { deckID = deckID ?? state.library.decks.first?.id }
    }

    private func newDeck() {
        let d = Deck(title: "New deck", slides: [Slide(kind: .title, title: "Welcome", body: "")])
        state.library.decks.insert(d, at: 0)
        deckID = d.id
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
                                    .onTapGesture { slideID = slide.id }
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
    @State private var songID: UUID?
    @State private var showUG = false
    @State private var filter = ""

    private var index: Int? { state.library.songs.firstIndex { $0.id == songID } }
    private var listed: [Song] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? state.library.songs : state.library.songs.filter { ($0.title + " " + $0.author).lowercased().contains(q) }
    }

    var body: some View {
        HStack(spacing: 8) {
            Panel("Songs", trailing: {
                HStack {
                    Button { showUG = true } label: { Image(systemName: "globe") }.buttonStyle(IconButtonStyle()).help("Find a song on Ultimate Guitar")
                    Button { importSong() } label: { Image(systemName: "square.and.arrow.down") }.buttonStyle(IconButtonStyle())
                        .help("Import a ChordPro (.cho, .chordpro) or text file")
                    Button { newSong() } label: { Image(systemName: "plus") }.buttonStyle(IconButtonStyle()).help("New song")
                }
            }) {
                VStack(spacing: 0) {
                    TextField("Filter", text: $filter).textFieldStyle(.roundedBorder).padding(8)
                    List(selection: $songID) {
                        ForEach(listed) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.body.weight(.medium)).lineLimit(1)
                                let sub = [s.author, s.key.map { "Key \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !sub.isEmpty { Text(sub).font(.subheadline).foregroundStyle(UI.dim) }
                            }
                            .tag(s.id)
                            .contextMenu { Button("Delete", role: .destructive) { state.library.songs.removeAll { $0.id == s.id } } }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(width: 260)

            if let i = index {
                editor(i)
                slides(state.library.songs[i])
            } else {
                Panel("Song") {
                    Text("Add a song with +, find one on Ultimate Guitar with the globe, or import a ChordPro file.")
                        .foregroundStyle(UI.dim).multilineTextAlignment(.center).padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear { songID = songID ?? state.library.songs.first?.id }
        .sheet(isPresented: $showUG) {
            UltimateGuitarSheet { song in
                state.library.songs.insert(song, at: 0)
                songID = song.id; filter = ""
            }
        }
    }

    private func editor(_ i: Int) -> some View {
        let text = state.library.songs[i].lyrics
        let needsConvert = !ChordPro.isChordPro(text) && text.split(separator: "\n").contains { ChordPro.isChordOnlyLine(String($0)) }
        return Panel("ChordPro") {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Title", text: $state.library.songs[i].title).textFieldStyle(.roundedBorder)
                HStack {
                    TextField("Artist", text: $state.library.songs[i].author).textFieldStyle(.roundedBorder)
                    TextField("Key", text: Binding(get: { state.library.songs[i].key ?? "" },
                                                   set: { state.library.songs[i].key = $0.isEmpty ? nil : $0 }))
                        .textFieldStyle(.roundedBorder).frame(width: 60)
                    TextField("CCLI #", text: Binding(get: { state.library.songs[i].ccli ?? "" },
                                                      set: { state.library.songs[i].ccli = $0.isEmpty ? nil : $0 }))
                        .textFieldStyle(.roundedBorder).frame(width: 90)
                }
                HStack(spacing: 6) {
                    Text("Transpose").font(.subheadline).foregroundStyle(UI.dim)
                    Button { transpose(i, -1) } label: { Image(systemName: "minus") }.buttonStyle(IconButtonStyle()).help("Down a semitone")
                    Button { transpose(i, 1) } label: { Image(systemName: "plus") }.buttonStyle(IconButtonStyle()).help("Up a semitone")
                    Spacer()
                    if needsConvert {
                        Button { state.library.songs[i].lyrics = ChordPro.convert(text) } label: { Label("Convert to ChordPro", systemImage: "wand.and.stars") }
                            .buttonStyle(.borderedProminent)
                            .help("Chords sit above the lyrics: put them inline, two lines to a slide")
                    }
                }
                Text("A section name on its own line (Verse 1, Chorus) starts a section; a blank line starts a new slide. Chords in [brackets] show only on the stage screen.")
                    .font(.subheadline).foregroundStyle(UI.dim)
                TextEditor(text: $state.library.songs[i].lyrics).font(.system(.body, design: .monospaced)).scrollContentBackground(.hidden)
                    .padding(6).background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(14)
        }
    }

    private func slides(_ song: Song) -> some View {
        let slides = ChordPro.slides(song.lyrics, title: song.title)
        let presenting = state.activeSlides.map(\.chords) == slides.map(\.chords) && state.activeSlides.map(\.body) == slides.map(\.body)
        return Panel("Slides", trailing: {
            HStack {
                Button { step(-1, slides, presenting) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle())
                Button { step(1, slides, presenting) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle())
            }
        }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(slides.enumerated()), id: \.offset) { n, slide in
                        let isLive = presenting && state.activeSlideIndex == n && { if case .slide? = state.live { return true } else { return false } }()
                        if let sec = slide.section, n == 0 || slides[n - 1].section != sec {
                            Text(sec.uppercased()).font(.caption.weight(.bold)).foregroundStyle(UI.accent).padding(.top, n == 0 ? 0 : 6)
                        }
                        Text(slide.body).font(.body).lineLimit(4)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(isLive ? UI.live.opacity(0.2) : UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isLive ? UI.live : .clear))
                            .contentShape(Rectangle())
                            .onTapGesture { state.present(slides: slides, at: n) }
                    }
                    if slides.isEmpty { Text("No lyrics yet.").foregroundStyle(UI.dim) }
                }
                .padding(10)
            }
        }
        .frame(width: 320)
    }

    private func step(_ d: Int, _ slides: [Slide], _ presenting: Bool) {
        if presenting { state.stepSlide(d) } else if !slides.isEmpty { state.present(slides: slides, at: d > 0 ? 0 : slides.count - 1) }
    }

    private func transpose(_ i: Int, _ steps: Int) {
        state.library.songs[i].lyrics = ChordPro.transpose(state.library.songs[i].lyrics, steps)
        if let k = state.library.songs[i].key, !k.isEmpty { state.library.songs[i].key = ChordPro.transposeChord(k, steps) }
    }

    private func newSong() {
        let s = Song(title: "New song", lyrics: "Verse 1\n[G]First line of the [C]verse\n[D]Second line\n\nChorus\n[C]Chorus [G]line")
        state.library.songs.insert(s, at: 0)
        songID = s.id; filter = ""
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
            songID = s.id
        }
        filter = ""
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
