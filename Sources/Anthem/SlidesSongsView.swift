import SwiftUI
import UniformTypeIdentifiers

// MARK: - Program for slides and songs

/// Program and the other screens (stage, lower third) side by side. Clicking a slide puts it straight on Program;
/// On Air decides whether the audience sees it.
struct SlideMonitors: View {
    @EnvironmentObject var state: AppState
    let slides: [Slide]

    private var presenting: Bool { Self.presenting(slides, state) }
    var next: Int? { presenting ? (state.activeSlideIndex + 1 < slides.count ? state.activeSlideIndex + 1 : nil) : (slides.isEmpty ? nil : 0) }

    /// These slides are the ones on Program (song slides get new ids each build, so compare what they show).
    static func presenting(_ slides: [Slide], _ state: AppState) -> Bool {
        !slides.isEmpty && state.activeSlides.map(\.body) == slides.map(\.body) && state.activeSlides.map(\.chords) == slides.map(\.chords)
            && { if case .slide? = state.live { return true } else { return false } }()
    }

    var body: some View {
        HStack(spacing: 8) {
            ProgramMonitor(openLexicon: {})
            OtherOutputsPanel().frame(minWidth: 260, idealWidth: 340, maxWidth: 420)
        }
        // Return (and the toolbar's Live) put on the next slide, the same as →.
        .onAppear { state.takePreviewSlide = take }
        .onChange(of: slides) { state.takePreviewSlide = take }    // the closure holds this song's slides
        .onDisappear { if state.tab == .scriptures { state.takePreviewSlide = nil } }
    }

    private func label(_ i: Int) -> String {
        "Slide \(i + 1) of \(slides.count)" + (slides[i].section.map { " · \($0)" } ?? "")
    }

    func take() {
        guard let n = next else { return }
        state.present(slides: slides, at: n)
    }
}

/// One slide as the audience will see it, with a strip underneath: what it is, its name or section, LIVE, its number.
struct SlideCard<Leading: View>: View {
    @EnvironmentObject var state: AppState
    let slide: Slide
    let number: Int
    let live: Bool
    var accent: Color = UI.stroke
    let leading: Leading
    var caption: String

    var body: some View {
        VStack(spacing: 0) {
            ScaledCanvas(content: .slide(slide), translation: state.outputTranslation("main"), theme: state.outputTheme("main"), animated: false)
                .aspectRatio(16 / 9, contentMode: .fit)
            HStack(spacing: 6) {
                leading
                Text(caption).font(.caption).foregroundStyle(UI.dim).lineLimit(1)
                Spacer()
                if live {
                    Text("LIVE").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(UI.live, in: RoundedRectangle(cornerRadius: 3))
                }
                Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(UI.dim)
            }
            .padding(.horizontal, 8).frame(height: 26)
            .background(UI.raised)
            accent.frame(height: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(live ? UI.live : UI.stroke, lineWidth: live ? 3 : 1))
        .contentShape(Rectangle())
    }
}

// MARK: - Slides

/// Decks: announcements, sermon slides, pictures and videos. A PDF or PowerPoint comes in as its own deck.
struct SlidesView: View {
    @EnvironmentObject var state: AppState
    @State private var importing = false
    @State private var importError: String?
    @State private var renaming: UUID?
    @State private var editing: UUID?
    @FocusState private var nameFocused: Bool
    @State private var picked: Set<UUID> = []         // decks picked with ⌘/⇧-click
    @State private var deleting: Set<UUID>?           // decks waiting for "Delete" to be confirmed
    @FocusState private var listFocused: Bool

    private var deckID: UUID? { state.deckID }
    private var deckIndex: Int? { state.library.decks.firstIndex { $0.id == deckID } }

    var body: some View {
        VSplitView {
            SlideMonitors(slides: deckIndex.map { state.library.decks[$0].slides } ?? [])
                .frame(minHeight: 260).padding(.bottom, 8)
            deckArea.frame(minHeight: 300).padding(.top, 8)
        }
        .sheet(item: Binding(get: { editing.map(EditTarget.init) }, set: { editing = $0?.id })) { t in
            if let i = deckIndex { SlideEditor(deckIndex: i, slideID: t.id) }
        }
    }

    private struct EditTarget: Identifiable { let id: UUID }

    private var deckArea: some View {
        HStack(spacing: 8) {
            Panel("Decks", trailing: {
                Menu {
                    Button { newDeck() } label: { Label("New Deck", systemImage: "rectangle.stack.badge.plus") }
                    Button { pick { importDecks($0) } } label: { Label("Import PDF or PowerPoint…", systemImage: "doc.richtext") }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Add Deck")
            }) {
                List {
                    ForEach(state.library.decks) { d in deckRow(d) }
                }
                .scrollContentBackground(.hidden)
                .focused($listFocused)
                .onDeleteCommand { deleting = picked.isEmpty ? deckID.map { [$0] } : picked }
                .confirmationDialog(LibraryPick.question(deleting, "Deck"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                    Button("Delete", role: .destructive) {
                        let gone = deleting ?? []
                        state.library.decks.removeAll { gone.contains($0.id) }
                        if let id = deckID, gone.contains(id) { state.deckID = state.library.decks.first?.id }
                        picked = []; deleting = nil
                    }
                } message: { Text("This can't be undone.") }
                .dropDestination(for: URL.self) { urls, _ in importDecks(urls); return true }
            }
            .frame(width: 250)

            if let i = deckIndex {
                deckDetail(i)
            } else {
                Panel("Slides") {
                    ContentUnavailableView("No deck selected", systemImage: "rectangle.stack",
                                           description: Text("Drop a PDF or PowerPoint here."))
                }
            }
        }
        .onAppear { state.deckID = deckID ?? state.library.decks.first?.id }
    }

    @ViewBuilder
    private func deckRow(_ d: Deck) -> some View {
        Group {
            if renaming == d.id, let i = state.library.decks.firstIndex(where: { $0.id == d.id }) {
                // Focused straight away so typing renames it; Return, Esc or clicking elsewhere finishes.
                TextField("Deck name", text: $state.library.decks[i].title)
                    .textFieldStyle(.roundedBorder).focused($nameFocused)
                    .onSubmit { renaming = nil }
                    .onAppear { DispatchQueue.main.async { nameFocused = true } }
                    .onChange(of: nameFocused) { _, f in if !f { renaming = nil } }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.title).font(.body.weight(.medium)).lineLimit(1)
                    Text("\(d.slides.count) slide\(d.slides.count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(UI.dim)
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                // Double-click puts the deck on Program, like a song or a plan item; rename is in the right-click menu.
                .onTapGesture(count: 2) { state.deckID = d.id; renaming = nil; state.present(slides: d.slides, at: 0) }
                .onTapGesture {
                    renaming = nil; listFocused = true; state.planSelection = []   // Delete now means these decks, not plan rows
                    if LibraryPick.click(d.id, open: deckID, order: state.library.decks.map(\.id), picked: &picked) { state.deckID = d.id }
                }
                .draggable("deck:\(d.id.uuidString)")   // not on the name field, or it eats the clicks and typing
            }
        }
        .modifier(UI.SelectedRow(on: picked.count > 1 ? picked.contains(d.id) : d.id == deckID))
        .contextMenu {
            Button("Rename") { state.deckID = d.id; renaming = d.id }
            Button("Add to Plan") { addToPlan(d) }
            Divider()
            let gone = picked.count > 1 && picked.contains(d.id) ? picked : [d.id]
            Button(LibraryPick.deleteLabel(gone.count, "Deck"), role: .destructive) { deleting = gone }
        }
    }

    private func deckDetail(_ i: Int) -> some View {
        let deck = state.library.decks[i]
        let liveIndex: Int? = SlideMonitors.presenting(deck.slides, state) ? state.activeSlideIndex : nil
        let inPlan = state.plan.contains { $0.kind == .deck && $0.refID == deck.id }
        return PanelBox {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            TextField("Deck name", text: $state.library.decks[i].title)
                                .textFieldStyle(.plain).font(.title3.weight(.semibold)).fixedSize()
                            Image(systemName: "pencil").font(.caption).foregroundStyle(UI.dim)
                        }
                        Text("\(deck.slides.count) slide\(deck.slides.count == 1 ? "" : "s")")
                            .font(.subheadline).foregroundStyle(UI.dim)
                    }
                    Spacer()
                    if importing { ProgressView().controlSize(.small) }
                    Menu {
                        Button { addText(i) } label: { Label("Text Slide", systemImage: "textformat") }
                        Button { pick { importInto(i, $0) } } label: { Label("Pictures, Videos, PDF or PowerPoint…", systemImage: "photo.on.rectangle") }
                    } label: { Label("Add", systemImage: "plus") }
                    .fixedSize()
                    Button { addToPlan(deck) } label: { Label(inPlan ? "In Plan" : "Add to Plan", systemImage: inPlan ? "checkmark" : "text.badge.plus") }
                        .disabled(inPlan)
                }
                .controlSize(.large)
                .padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                if let error = importError {
                    Text(error).font(.callout).foregroundStyle(.orange).padding(.horizontal, 16).padding(.top, 8)
                }
                if deck.slides.isEmpty {
                    ContentUnavailableView("Empty deck", systemImage: "photo.on.rectangle.angled",
                                           description: Text("Drop pictures, videos, a PDF or PowerPoint here."))
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                                ForEach(Array(deck.slides.enumerated()), id: \.element.id) { n, slide in
                                    card(slide, n, live: liveIndex == n, deck: deck)
                                        .id(n)
                                        .onTapGesture { state.present(slides: deck.slides, at: n) }
                                }
                            }
                            .padding(16)
                        }
                        .onChange(of: liveIndex) { _, n in if let n { withAnimation { proxy.scrollTo(n, anchor: .center) } } }
                    }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in importInto(i, urls); return true }
    }

    private func card(_ slide: Slide, _ n: Int, live: Bool, deck: Deck) -> some View {
        let video = slide.media.map { VideoBackgrounds.isVideo(URL(fileURLWithPath: $0)) } == true
        let icon = slide.kind != .media ? "textformat" : video ? "film" : "photo"
        return SlideCard(slide: slide, number: n + 1, live: live,
                         leading: HStack(spacing: 4) {
                             Image(systemName: icon).font(.caption).foregroundStyle(UI.dim)
                             if video, slide.muted == true { Image(systemName: "speaker.slash.fill").font(.caption2).foregroundStyle(UI.dim) }
                             if video, slide.loop == true { Image(systemName: "repeat").font(.caption2).foregroundStyle(UI.dim) }
                         },
                         caption: slide.title)
            .help("Click to put it on Program")
            .contextMenu {
                if slide.kind != .media { Button("Edit…") { editing = slide.id } }
                Button("Use as Quick Screen") { state.addQuickScreen(slide) }
                if video {
                    Button(slide.muted == true ? "Play Sound" : "Mute") { update(deck, slide) { $0.muted = $0.muted == true ? nil : true } }
                    Button(slide.loop == true ? "Don't Loop" : "Loop") { update(deck, slide) { $0.loop = $0.loop == true ? nil : true } }
                }
                Divider()
                Button("Move Earlier") { move(deck, slide, -1) }.disabled(n == 0)
                Button("Move Later") { move(deck, slide, 1) }.disabled(n == deck.slides.count - 1)
                Divider()
                Button("Delete", role: .destructive) { update(deck, slide, delete: true) { _ in } }
            }
    }

    // MARK: Changes

    private func update(_ deck: Deck, _ slide: Slide, delete: Bool = false, _ change: (inout Slide) -> Void) {
        guard let d = state.library.decks.firstIndex(where: { $0.id == deck.id }),
              let j = state.library.decks[d].slides.firstIndex(where: { $0.id == slide.id }) else { return }
        if delete { state.library.decks[d].slides.remove(at: j) } else { change(&state.library.decks[d].slides[j]) }
    }

    private func move(_ deck: Deck, _ slide: Slide, _ by: Int) {
        guard let d = state.library.decks.firstIndex(where: { $0.id == deck.id }),
              let j = state.library.decks[d].slides.firstIndex(where: { $0.id == slide.id }) else { return }
        state.library.decks[d].slides.swapAt(j, j + by)
    }

    private func newDeck() {
        let d = Deck(title: "New deck", slides: [])
        state.library.decks.insert(d, at: 0)
        state.deckID = d.id; renaming = d.id
    }

    private func addText(_ i: Int) {
        let s = Slide(kind: .title, title: "Title", body: "")
        state.library.decks[i].slides.append(s)
        editing = s.id
    }

    private func addToPlan(_ deck: Deck) {
        var items = state.plan
        let at = items.firstIndex { $0.id == state.planItemID }.map { $0 + 1 } ?? items.endIndex
        items.insert(ServiceItem(kind: .deck, title: deck.title, refID: deck.id), at: at)
        state.plan = items
    }

    private func pick(_ then: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = SlideImport.types.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        then(panel.urls)
    }

    /// Each PDF / PowerPoint becomes its own deck named after the file; loose pictures and videos share one new deck.
    private func importDecks(_ urls: [URL]) {
        let docs = urls.filter { ["pdf", "pptx", "ppt", "key"].contains($0.pathExtension.lowercased()) }
        let loose = urls.filter { !docs.contains($0) }
        run {
            var made: [Deck] = [], failed: [String] = []
            for url in docs {
                let r = await SlideImport.slides(from: [url])
                failed += r.failed
                if !r.slides.isEmpty { made.append(Deck(title: url.deletingPathExtension().lastPathComponent, slides: r.slides)) }
            }
            if !loose.isEmpty {
                let r = await SlideImport.slides(from: loose)
                failed += r.failed
                if !r.slides.isEmpty { made.append(Deck(title: loose.count == 1 ? loose[0].deletingPathExtension().lastPathComponent : "Media", slides: r.slides)) }
            }
            state.library.decks.insert(contentsOf: made, at: 0)
            if let first = made.first { state.deckID = first.id }
            return failed
        }
    }

    private func importInto(_ i: Int, _ urls: [URL]) {
        let id = state.library.decks[i].id
        run {
            let r = await SlideImport.slides(from: urls)
            if let k = state.library.decks.firstIndex(where: { $0.id == id }) { state.library.decks[k].slides += r.slides }
            return r.failed
        }
    }

    private func run(_ work: @escaping () async -> [String]) {
        importing = true; importError = nil
        Task {
            let failed = await work()
            importing = false
            if !failed.isEmpty {
                importError = "Couldn't import " + failed.joined(separator: ", ") + ". PowerPoint files need Keynote, and permission for Anthem to control it (System Settings › Privacy › Automation)."
            }
        }
    }
}

/// Editing a text slide: name, layout, words, and how it will look.
struct SlideEditor: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let deckIndex: Int
    let slideID: UUID

    var body: some View {
        if state.library.decks.indices.contains(deckIndex), let j = state.library.decks[deckIndex].slides.firstIndex(where: { $0.id == slideID }) {
            let slide = $state.library.decks[deckIndex].slides[j]
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TextField("Title", text: slide.title).textFieldStyle(.roundedBorder).font(.title3)
                    Picker("Layout", selection: slide.kind) {
                        Text("Title").tag(Slide.Kind.title); Text("Point").tag(Slide.Kind.point); Text("Text").tag(Slide.Kind.text)
                    }
                    .frame(width: 170)
                }
                Text("Words").font(.headline)
                TextEditor(text: slide.body).font(.body).scrollContentBackground(.hidden)
                    .padding(8).background(UI.raised, in: RoundedRectangle(cornerRadius: 8)).frame(minHeight: 120)
                ScaledCanvas(content: .slide(slide.wrappedValue), translation: state.outputTranslation("main"), theme: state.outputTheme("main"), animated: false)
                    .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
                HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).controlSize(.large) }
            }
            .padding(18)
            .frame(width: 640, height: 660)
        }
    }
}

// MARK: - Songs

/// Songs the way the church uses Proclaim: paste ChordPro (or a chords-over-lyrics sheet, converted on the spot) and every
/// output takes what it needs — lyrics for the audience and the lower third, chords for the stage screen.
/// Decks and Songs lists: click picks one (true: the caller opens it), ⌘-click adds or drops one, ⇧-click picks the run from the open one.
enum LibraryPick {
    static func click(_ id: UUID, open: UUID?, order: [UUID], picked: inout Set<UUID>) -> Bool {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if picked.isEmpty, let open { picked = [open] }
            picked.formSymmetricDifference([id])
            return false
        }
        if mods.contains(.shift), let open, let a = order.firstIndex(of: open), let i = order.firstIndex(of: id) {
            picked = Set(order[min(a, i)...max(a, i)])
            return false
        }
        picked = [id]
        return true
    }

    static func deleteLabel(_ n: Int, _ noun: String) -> String { n == 1 ? "Delete \(noun)…" : "Delete \(n) \(noun)s…" }
    static func question(_ ids: Set<UUID>?, _ noun: String) -> String {
        let n = ids?.count ?? 0
        return n == 1 ? "Delete this \(noun.lowercased())?" : "Delete \(n) \(noun.lowercased())s?"
    }
}

struct SongsView: View {
    @EnvironmentObject var state: AppState
    private var songID: UUID? { state.songID }
    @State private var showUG = false
    @State private var filter = ""
    @State private var editing = false
    @State private var picked: Set<UUID> = []         // songs picked with ⌘/⇧-click
    @State private var deleting: Set<UUID>?           // songs waiting for "Delete" to be confirmed
    @FocusState private var listFocused: Bool

    private var index: Int? { state.library.songs.firstIndex { $0.id == songID } }
    private var listed: [Song] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? state.library.songs : state.library.songs.filter { ($0.title + " " + $0.author).lowercased().contains(q) }
    }

    var body: some View {
        VSplitView {
            SlideMonitors(slides: index.map { state.library.songs[$0].slides } ?? [])
                .frame(minHeight: 260).padding(.bottom, 8)
            songArea.frame(minHeight: 300).padding(.top, 8)
        }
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
                    // Most songs come from Ultimate Guitar, so it is first.
                    Button { showUG = true } label: { Label(state.isPro ? "Find on Ultimate Guitar…" : "Find on Ultimate Guitar… (Pro)", systemImage: "globe") }
                        .disabled(!state.isPro)
                    Button { newSong() } label: { Label("New Song", systemImage: "square.and.pencil") }
                    Button { importSong() } label: { Label("Import ChordPro File…", systemImage: "square.and.arrow.down") }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Add Song")
            }) {
                VStack(spacing: 0) {
                    TextField("Search songs", text: $filter).textFieldStyle(.roundedBorder).padding(8)
                    List {
                        ForEach(listed) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.body.weight(.medium)).lineLimit(1)
                                let sub = [s.author, s.key.map { "Key \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !sub.isEmpty { Text(sub).font(.subheadline).foregroundStyle(UI.dim).lineLimit(1) }
                            }
                            .padding(.vertical, 2)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            .onTapGesture(count: 2) { state.songID = s.id; state.present(slides: s.slides, at: 0) }
                            .onTapGesture {
                                listFocused = true; state.planSelection = []   // Delete now means these songs, not plan rows
                                if LibraryPick.click(s.id, open: songID, order: listed.map(\.id), picked: &picked) { state.songID = s.id }
                            }
                            .modifier(UI.SelectedRow(on: picked.count > 1 ? picked.contains(s.id) : s.id == songID))
                            .draggable("song:\(s.id.uuidString)")
                            .contextMenu {
                                Button("Edit…") { state.songID = s.id; editing = true }
                                Button("Add to Plan") { addToPlan(s) }
                                Divider()
                                let gone = picked.count > 1 && picked.contains(s.id) ? picked : [s.id]
                                Button(LibraryPick.deleteLabel(gone.count, "Song"), role: .destructive) { deleting = gone }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .focused($listFocused)
                    .onDeleteCommand { deleting = picked.isEmpty ? songID.map { [$0] } : picked }
                    .confirmationDialog(LibraryPick.question(deleting, "Song"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                        Button("Delete", role: .destructive) {
                            let gone = deleting ?? []
                            state.library.songs.removeAll { gone.contains($0.id) }
                            if let id = songID, gone.contains(id) { state.songID = state.library.songs.first?.id }
                            picked = []; deleting = nil
                        }
                    } message: { Text("This can't be undone.") }
                }
            }
            .frame(width: 250)

            if let i = index {
                songDetail(state.library.songs[i])
            } else {
                Panel("Song") {
                    ContentUnavailableView("No song selected", systemImage: "music.note.list",
                                           description: Text("Select a song or add one with +."))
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
        let slides = song.slides
        let liveIndex: Int? = SlideMonitors.presenting(slides, state) ? state.activeSlideIndex : nil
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
                        .disabled(inPlan)
                    Button { editing = true } label: { Label("Edit", systemImage: "pencil") }
                }
                .controlSize(.large)
                .padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                if slides.isEmpty {
                    ContentUnavailableView("No Lyrics", systemImage: "text.alignleft", description: Text("Click Edit to add lyrics."))
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                                ForEach(Array(slides.enumerated()), id: \.offset) { n, slide in
                                    card(slide, n, live: liveIndex == n)
                                        .id(n)
                                        .onTapGesture { state.present(slides: slides, at: n) }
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
    private func card(_ slide: Slide, _ n: Int, live: Bool) -> some View {
        SlideCard(slide: slide, number: n + 1, live: live, accent: UI.section(slide.section),
                  leading: Text(UI.sectionBadge(slide.section))
                    .font(.caption2.weight(.heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(UI.section(slide.section), in: RoundedRectangle(cornerRadius: 3)),
                  caption: slide.section ?? "")
            .help("Click to put it on Program")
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
            let meta = ChordPro.meta(ChordPro.decodeEntities(text))   // before normalize drops the details block
            let s = Song(title: meta.title ?? url.deletingPathExtension().lastPathComponent, author: meta.artist ?? "", key: meta.key,
                         ccli: meta.ccli, lyrics: ChordPro.normalize(text))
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
            let slides = song.slides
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
            .onAppear { tidy(i) }
        }
    }

    /// A song pasted from a song site before imports were cleaned: move key and CCLI into their fields and drop the details block.
    private func tidy(_ i: Int) {
        let raw = ChordPro.decodeEntities(state.library.songs[i].lyrics)
        let clean = ChordPro.dropPreamble(raw)
        guard clean != state.library.songs[i].lyrics else { return }
        let meta = ChordPro.meta(raw)
        if state.library.songs[i].key == nil { state.library.songs[i].key = meta.key }
        if state.library.songs[i].ccli == nil { state.library.songs[i].ccli = meta.ccli }
        state.library.songs[i].lyrics = clean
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
                            Button { transpose(i, -1) } label: { Image(systemName: "minus") }.help("Transpose Down")
                            Button { transpose(i, 1) } label: { Image(systemName: "plus") }.help("Transpose Up")
                        }
                        .frame(width: 80)
                        Text("Transpose").font(.subheadline).foregroundStyle(UI.dim)
                        Spacer()
                        Text("CCLI").foregroundStyle(UI.dim)
                        TextField("Number", text: optional(i, \.ccli)).textFieldStyle(.roundedBorder).frame(width: 110)
                    }
                }
                GridRow {
                    Text("Slides").foregroundStyle(UI.dim)
                    Picker("Lines per slide", selection: Binding(get: { state.library.songs[i].linesPerSlide ?? 2 },
                                                                 set: { state.library.songs[i].linesPerSlide = $0 == 2 ? nil : $0 })) {
                        Text("1 line").tag(1); Text("2 lines").tag(2); Text("3 lines").tag(3); Text("4 lines").tag(4)
                        Text("Whole Section").tag(0)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 420)
                }
                GridRow {
                    Text("")
                    Toggle("Split long lines", isOn: Binding(get: { state.library.songs[i].splitLongLines != false },
                                                                                       set: { state.library.songs[i].splitLongLines = $0 ? nil : false }))
                        .toggleStyle(.checkbox)
                }
            }
            arrangement(i)
            HStack {
                Text("Lyrics & chords").font(.headline)
                InfoButton(text: "A section name on its own line, such as Verse 1 or Chorus, starts a section. A blank line starts a new slide. [Chords] show on the stage screen only.")
                Spacer()
                if needsConvert {
                    Button { state.library.songs[i].lyrics = ChordPro.convert(text) } label: { Label("Convert to ChordPro", systemImage: "wand.and.stars") }
                        .buttonStyle(.borderedProminent)
                }
            }
            TextEditor(text: $state.library.songs[i].lyrics)
                .font(.system(.body, design: .monospaced)).scrollContentBackground(.hidden)
                .padding(8).background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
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

    /// Song order: tick to use it; tap a section to add it to the end.
    private func arrangement(_ i: Int) -> some View {
        let on = Binding(get: { state.library.songs[i].useArrangement == true }, set: { state.library.songs[i].useArrangement = $0 })
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Song order", isOn: on).toggleStyle(.checkbox).font(.headline)
                    .help("Use This Order")
                TextField("Verse 1, Chorus, Verse 2, Chorus, Bridge, Chorus", text: optional(i, \.arrangement))
                    .textFieldStyle(.roundedBorder).disabled(!on.wrappedValue)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(state.library.songs[i].sectionNames + ["Blank"], id: \.self) { name in
                        Button {
                            let cur = (state.library.songs[i].arrangement ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                            state.library.songs[i].arrangement = cur.isEmpty ? name : cur + ", " + name
                            state.library.songs[i].useArrangement = true
                        } label: {
                            HStack(spacing: 4) {
                                Text(UI.sectionBadge(name == "Blank" ? nil : name)).font(.caption2.weight(.heavy)).foregroundStyle(.white)
                                    .padding(.horizontal, 4).background(UI.section(name), in: RoundedRectangle(cornerRadius: 3))
                                Text(name)
                            }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                    if !(state.library.songs[i].arrangement ?? "").isEmpty {
                        Button("Clear") { state.library.songs[i].arrangement = nil }.controlSize(.small)
                    }
                }
            }
        }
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
                TextField("Ultimate Guitar link", text: $link).textFieldStyle(.roundedBorder).onSubmit { Task { await importLink() } }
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
            onImport(UltimateGuitar.song(sheet))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
