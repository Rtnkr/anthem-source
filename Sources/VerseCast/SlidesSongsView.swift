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
                            Text(d.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            Text("\(d.slides.count) slides").font(.system(size: 11)).foregroundStyle(UI.dim)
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
        Panel("", trailing: { EmptyView() }) {
            VStack(spacing: 10) {
                HStack {
                    TextField("Deck title", text: $state.library.decks[i].title).textFieldStyle(.plain).font(.system(size: 17, weight: .semibold))
                    Spacer()
                    if let s = state.slideSuggestion, state.activeSlides == deck.slides, deck.slides.indices.contains(s) {
                        Button { state.present(slides: deck.slides, at: s) } label: { Label("Suggested: slide \(s + 1)", systemImage: "sparkles") }
                            .buttonStyle(PillButtonStyle(fill: UI.accent))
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
                                    Text("\(n + 1). \(slide.title)").font(.system(size: 11)).lineLimit(1)
                                    Spacer()
                                    Button { state.library.decks[i].slides.removeAll { $0.id == slide.id } } label: { Image(systemName: "trash").font(.system(size: 11)) }.buttonStyle(.plain)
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

struct SongsView: View {
    @EnvironmentObject var state: AppState
    @State private var songID: UUID?

    private var index: Int? { state.library.songs.firstIndex { $0.id == songID } }

    var body: some View {
        HStack(spacing: 8) {
            Panel("Songs", trailing: {
                HStack {
                    Button { importSong() } label: { Image(systemName: "square.and.arrow.down") }.buttonStyle(IconButtonStyle()).help("Import lyrics from a .txt file")
                    Button { newSong() } label: { Image(systemName: "plus") }.buttonStyle(IconButtonStyle())
                }
            }) {
                List(selection: $songID) {
                    ForEach(state.library.songs) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            if !s.author.isEmpty { Text(s.author).font(.system(size: 11)).foregroundStyle(UI.dim) }
                        }
                        .tag(s.id)
                        .contextMenu { Button("Delete", role: .destructive) { state.library.songs.removeAll { $0.id == s.id } } }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .frame(width: 260)

            if let i = index {
                Panel("Lyrics") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Title", text: $state.library.songs[i].title).textFieldStyle(.roundedBorder)
                        TextField("Author", text: $state.library.songs[i].author).textFieldStyle(.roundedBorder)
                        Text("Separate sections with a blank line. Start a section with a label ending in “:” (for example “Chorus:”).")
                            .font(.system(size: 11)).foregroundStyle(UI.dim)
                        TextEditor(text: $state.library.songs[i].lyrics).font(.system(size: 14)).scrollContentBackground(.hidden)
                            .padding(6).background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(14)
                }
                sections(state.library.songs[i])
            } else {
                Panel("Lyrics") { Text("Add a song with +, then press a section to put it on screen.").foregroundStyle(UI.dim).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }
        .onAppear { songID = songID ?? state.library.songs.first?.id }
    }

    private func sections(_ song: Song) -> some View {
        let slides = song.sections.map { Slide(kind: .lyric, title: song.title, body: $0.text) }
        return Panel("Sections", trailing: {
            HStack {
                Button { state.stepSlide(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle())
                Button { state.stepSlide(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(IconButtonStyle())
            }
        }) {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(song.sections.enumerated()), id: \.element.id) { n, sec in
                        let isLive = { if case .slide(let s)? = state.live { return s.body == sec.text && s.kind == .lyric } else { return false } }()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sec.label.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(UI.accent)
                            Text(sec.text).font(.system(size: 13)).lineLimit(5)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(isLive ? UI.live.opacity(0.2) : UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isLive ? UI.live : .clear))
                        .contentShape(Rectangle())
                        .onTapGesture { state.present(slides: slides, at: n) }
                    }
                }
                .padding(10)
            }
        }
        .frame(width: 320)
    }

    private func newSong() {
        let s = Song(title: "New song", lyrics: "Verse 1:\nFirst line\nSecond line\n\nChorus:\nChorus line")
        state.library.songs.insert(s, at: 0)
        songID = s.id
    }

    private func importSong() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let s = Song(title: url.deletingPathExtension().lastPathComponent, lyrics: text)
        state.library.songs.insert(s, at: 0)
        songID = s.id
    }
}
