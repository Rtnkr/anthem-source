import SwiftUI
import UniformTypeIdentifiers

/// The service plan for one date, Proclaim-style: sections, songs, decks, scripture and the sermon, in order.
/// Click an item to open it under the monitors; double-click puts it straight on Program. → past the end of a live item opens the next.
struct PlanSidebar: View {
    @EnvironmentObject var state: AppState
    @State private var pickDate = false
    @State private var importing = false
    @State private var deleting: String?          // a saved service waiting for "Delete" to be confirmed
    @State private var dropTarget: UUID?          // the song/deck a picture or video is being dragged over
    @State private var renaming: UUID?            // the row whose name is being edited
    @FocusState private var renameFocus: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { pickDate.toggle() } label: {
                    Label(state.planDate.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)), systemImage: "calendar")
                        .font(.headline).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("Service Date")
                .popover(isPresented: $pickDate) { datePopover }
                Spacer()
                if importing { ProgressView().controlSize(.small) }
                addMenu
            }
            .padding(.horizontal, 12).padding(.top, 8)
            TextField("Service name", text: Binding(get: { state.library.planNames[key] ?? "" },
                                                    set: { state.library.planNames[key] = $0.isEmpty ? nil : $0 }))
                .textFieldStyle(.plain).font(.subheadline).foregroundStyle(UI.dim)
                .padding(.horizontal, 12).padding(.bottom, 8).padding(.top, 2)
                .help("Service Name")
            List {
                ForEach(state.plan) { item in
                    row(item)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        .modifier(BackgroundDrop(item: item, target: $dropTarget, setBackground: { binding(item).wrappedValue.background = $0 },
                                                 insert: { insert($0, at: (state.plan.firstIndex { $0.id == item.id } ?? state.plan.count) + 1) }))
                        .onTapGesture(count: 2) { state.goLive(item) }
                        .onTapGesture { click(item) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { click(item) }
                        .accessibilityAction(named: "Go live") { state.goLive(item) }
                        .modifier(UI.SelectedRow(on: state.planSelection.count > 1 ? state.planSelection.contains(item.id)
                                                 : item.id == state.planItemID && item.kind != .section))
                }
                .onMove { state.plan.move(fromOffsets: $0, toOffset: $1) }
                .dropDestination(for: String.self) { drops, at in insert(drops, at: at) }
            }
            .listStyle(.sidebar)
            .overlay { if state.plan.isEmpty { emptyPlan } }
        }
        .onChange(of: state.planDate) { state.planItemID = nil; state.planSelection = [] }
    }

    /// Drop a picture or video from the Media panel on a song or deck: it plays behind that item's slides.
    /// Songs and decks dropped on a row go in after it.
    private struct BackgroundDrop: ViewModifier {
        let item: ServiceItem
        @Binding var target: UUID?
        let setBackground: (String) -> Void
        let insert: ([String]) -> Void
        private var takesMedia: Bool { [.song, .deck, .scripture].contains(item.kind) }

        func body(content: Content) -> some View {
            content
                .overlay { if target == item.id { RoundedRectangle(cornerRadius: 6).stroke(UI.accent, lineWidth: 2) } }
                .dropDestination(for: String.self) { drops, _ in
                    target = nil
                    if takesMedia, let m = drops.first(where: { $0.hasPrefix("media:") }) { setBackground(String(m.dropFirst(6))); return true }
                    insert(drops); return true
                } isTargeted: { on in
                    if on, takesMedia { target = item.id } else if target == item.id { target = nil }
                }
        }
    }

    private var key: String { ServicePlan.key(state.planDate) }

    /// Click opens the item; ⌘-click adds or drops it from the selection, ⇧-click selects the run up to it. Delete removes the selection.
    private func click(_ item: ServiceItem) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if state.planSelection.isEmpty, let cur = state.planItemID { state.planSelection = [cur] }
            if state.planSelection.contains(item.id) { state.planSelection.remove(item.id) } else { state.planSelection.insert(item.id) }
            return
        }
        if mods.contains(.shift), let anchor = state.plan.firstIndex(where: { $0.id == state.planItemID }),
           let i = state.plan.firstIndex(where: { $0.id == item.id }) {
            state.planSelection = Set(state.plan[min(anchor, i)...max(anchor, i)].map(\.id))
            return
        }
        state.planSelection = [item.id]
        if item.kind != .section { state.open(item) } else { state.planItemID = item.id }
    }

    /// The calendar, plus every service already planned (newest first) to jump back to.
    private var datePopover: some View {
        let saved = state.library.plans.filter { !$0.value.isEmpty }.keys.sorted(by: >)
        let parse = DateFormatter(); parse.dateFormat = "yyyy-MM-dd"
        return HStack(alignment: .top, spacing: 0) {
            DatePicker("Service date", selection: $state.planDate, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().padding()
            if !saved.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Services").font(.headline).padding(10)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(saved, id: \.self) { k in
                                if let d = parse.date(from: k) {
                                    HStack(spacing: 0) {
                                    Button { state.planDate = d; pickDate = false } label: {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())).font(.body.weight(.medium))
                                            Text(state.library.planNames[k] ?? "\(state.library.plans[k]?.filter { $0.kind != .section }.count ?? 0) items")
                                                .font(.caption).foregroundStyle(UI.dim).lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 4)
                                        .background(k == key ? UI.accent.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    Button { deleting = k } label: { Image(systemName: "trash").font(.caption) }.accessibilityLabel("Delete service")
                                        .buttonStyle(.plain).foregroundStyle(UI.dim).padding(.horizontal, 6)
                                        .help("Delete Service")
                                    }
                                    .contextMenu { Button("Delete Service…", role: .destructive) { deleting = k } }
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                }
                .frame(width: 240, height: 300)
            }
        }
        .confirmationDialog("Delete this service?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Service", role: .destructive) {
                if let k = deleting { state.library.plans[k] = nil; state.library.planNames[k] = nil }
                deleting = nil
            }
        } message: {
            Text("Songs and decks stay in the library.")
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ item: ServiceItem) -> some View {
        if item.kind == .section {
            HStack(spacing: 6) {
                TextField("Section", text: binding(item).title)
                    .textFieldStyle(.plain).font(.caption.weight(.bold)).textCase(.uppercase).foregroundStyle(UI.dim)
                if let s = item.seconds {
                    Label("Loop \(s)s", systemImage: "repeat").font(.caption2.weight(.semibold)).foregroundStyle(UI.accent)
                        .help("Loops every \(s) seconds")
                }
            }
            .padding(.top, 6)
            .contextMenu {
                Picker("Loop pictures, videos & slides", selection: binding(item).seconds) {
                    Text("Off").tag(Int?.none)
                    ForEach([3, 5, 8, 10, 15, 20, 30, 60], id: \.self) { Text("Every \($0) s").tag(Int?.some($0)) }
                }
                Button("Start") { state.goLive(item) }
                Divider()
                remove(item)
            }
        } else {
            HStack(spacing: 8) {
                PlanThumb(item: item, icon: icon(item.kind))
                if renaming == item.id {
                    TextField("Name", text: Binding(get: { title(item) }, set: { binding(item).wrappedValue.label = $0 }))
                        .textFieldStyle(.plain).focused($renameFocus)
                        .onAppear { renameFocus = true }
                        .onSubmit { endRename(item) }
                        .onExitCommand { endRename(item) }
                        .onChange(of: renameFocus) { if !renameFocus { endRename(item) } }
                } else {
                    Text(title(item)).lineLimit(1).foregroundStyle(item.isCue ? UI.accent : .primary)
                }
                Spacer(minLength: 4)
                if item.kind == .timerStart {
                    // Any length: type the minutes (1–600).
                    HStack(spacing: 3) {
                        TextField("", value: Binding(get: { (item.seconds ?? 3600) / 60 },
                                                     set: { binding(item).wrappedValue.seconds = min(max($0, 1), 600) * 60 }),
                                  format: .number)
                            .textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 44).multilineTextAlignment(.trailing)
                        Text("min").font(.caption).foregroundStyle(UI.dim)
                    }
                    .help("Countdown Length")
                }
                if item.kind == .countdown {
                    DatePicker("Until", selection: Binding(get: { item.until ?? Date() }, set: { binding(item).wrappedValue.until = $0 }),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden().controlSize(.small).fixedSize().help("End Time")
                }
                if let bg = item.background {
                    Image(systemName: VideoBackgrounds.isVideo(URL(fileURLWithPath: bg)) ? "film" : "photo").font(.caption).foregroundStyle(UI.dim)
                        .help("Background: \((bg as NSString).lastPathComponent)")
                }
                if let s = item.seconds, !item.isCue { Label("\(s)s", systemImage: "repeat").font(.caption).foregroundStyle(UI.dim).labelStyle(.titleAndIcon) }
                if missing(item) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("No longer in the library") }
            }
            .contextMenu {
                if item.kind == .deck {
                    Picker("Advance on its own", selection: binding(item).seconds) {
                        Text("Off").tag(Int?.none)
                        ForEach([3, 5, 8, 10, 15, 20, 30], id: \.self) { Text("Every \($0) s").tag(Int?.some($0)) }
                    }
                }
                if item.background != nil {
                    Button("Remove Motion Background") { binding(item).wrappedValue.background = nil }
                }
                Button("Rename…") { renaming = item.id }
                if item.isCue { Button(item.kind == .timerStart ? "Start Now" : "Stop Now") { state.fire(item) } }
                remove(item)
            }
        }
    }

    @ViewBuilder
    private func remove(_ item: ServiceItem) -> some View {
        if state.planSelection.count > 1, state.planSelection.contains(item.id) {
            Button("Remove \(state.planSelection.count) Items from Plan", role: .destructive) { state.removeSelectedPlanItems() }
        } else {
            Button("Remove from Plan", role: .destructive) { state.plan.removeAll { $0.id == item.id }; state.planSelection.remove(item.id) }
        }
    }

    private func binding(_ item: ServiceItem) -> Binding<ServiceItem> {
        Binding(get: { state.plan.first { $0.id == item.id } ?? item },
                set: { new in if let i = state.plan.firstIndex(where: { $0.id == item.id }) { state.plan[i] = new } })
    }

    private func icon(_ k: ServiceItem.Kind) -> String {
        switch k {
        case .song: "music.note"
        case .deck: "rectangle.on.rectangle"
        case .scripture: "book"
        case .sermon: "waveform"
        case .countdown: "timer"
        case .media: "photo"
        case .timerStart, .timerStop: "timer"
        case .section: ""
        }
    }

    /// A plan-only name wins; otherwise library titles, so renaming a song renames it in every plan.
    private func title(_ item: ServiceItem) -> String {
        if let l = item.label { return l }
        return switch item.kind {
        case .song: state.library.songs.first { $0.id == item.refID }?.title ?? item.title
        case .deck: state.library.decks.first { $0.id == item.refID }?.title ?? item.title
        default: item.title
        }
    }

    /// Empty, or the library title again: back to following the library.
    private func endRename(_ item: ServiceItem) {
        guard renaming == item.id else { return }
        renaming = nil
        let name = binding(item).wrappedValue.label?.trimmingCharacters(in: .whitespaces) ?? ""
        binding(item).wrappedValue.label = nil
        if !name.isEmpty, name != title(binding(item).wrappedValue) { binding(item).wrappedValue.label = name }
    }

    private func missing(_ item: ServiceItem) -> Bool {
        switch item.kind {
        case .song: !state.library.songs.contains { $0.id == item.refID }
        case .deck: !state.library.decks.contains { $0.id == item.refID }
        default: false
        }
    }

    // MARK: Adding

    private var addMenu: some View {
        Menu {
            Button("Section") { add(ServiceItem(kind: .section, title: "Section")) }
            Menu("Song") {
                ForEach(state.library.songs) { s in Button(s.title) { add(ServiceItem(kind: .song, title: s.title, refID: s.id)) } }
            }
            .disabled(state.library.songs.isEmpty)
            Menu("Slide Deck") {
                ForEach(state.library.decks) { d in Button(d.title) { add(ServiceItem(kind: .deck, title: d.title, refID: d.id)) } }
            }
            .disabled(state.library.decks.isEmpty)
            Button(state.preview.map { "Scripture: \($0.label)" } ?? "Scripture (select verses first)") {
                if let v = state.preview { add(ServiceItem(kind: .scripture, title: v.label, verses: v)) }
            }
            .disabled(state.preview == nil)
            Button("Sermon") { add(ServiceItem(kind: .sermon, title: "Sermon")) }
            Divider()
            Button("Pictures or Videos…") { pick(SlideImport.types.filter { !["pdf", "pptx", "ppt", "key"].contains($0) }) { urls in
                for url in urls { add(mediaItem(SlideImport.adopt(url))) }
            } }
            Button("PDF or PowerPoint…") { pick(["pdf", "pptx", "ppt", "key"]) { importDeck($0) } }
            Button("Countdown") {
                add(ServiceItem(kind: .countdown, title: "Service starts in", until: ServicePlan.time(10, 0, on: state.planDate)))
            }
            Menu("Cue") {
                Button("Start Stage Timer") { add(ServiceItem(kind: .timerStart, title: "Start Stage Timer", seconds: 3600)) }
                Button("Stop Stage Timer") { add(ServiceItem(kind: .timerStop, title: "Stop Stage Timer")) }
            }
        } label: { Image(systemName: "plus") }
        .menuIndicator(.hidden).fixedSize()
        .help("Add to Service")
    }

    /// Songs and decks dragged in from the library ("song:<id>", "deck:<id>").
    private func insert(_ drops: [String], at index: Int) {
        let library = drops.compactMap { drop -> ServiceItem? in
            let parts = drop.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { return nil }
            switch parts[0] {
            case "song": return state.library.songs.first { $0.id == id }.map { ServiceItem(kind: .song, title: $0.title, refID: id) }
            case "deck": return state.library.decks.first { $0.id == id }.map { ServiceItem(kind: .deck, title: $0.title, refID: id) }
            default: return nil
            }
        }
        // Pictures and videos dragged from the Media panel ("media:<path>").
        let media = drops.filter { $0.hasPrefix("media:") }.map { mediaItem(URL(fileURLWithPath: String($0.dropFirst(6)))) }
        let items = library + media
        guard !items.isEmpty else { return }
        var plan = state.plan
        plan.insert(contentsOf: items, at: min(index, plan.count))
        state.plan = plan
    }

    /// After the selected item, else at the end.
    private func add(_ item: ServiceItem) {
        var items = state.plan
        let at = items.firstIndex { $0.id == state.planItemID }.map { $0 + 1 } ?? items.endIndex
        items.insert(item, at: at)
        state.plan = items
        state.planItemID = item.id
    }

    private func mediaItem(_ url: URL) -> ServiceItem {
        ServiceItem(kind: .media, title: url.deletingPathExtension().lastPathComponent, media: url.path)
    }

    private func pick(_ types: [String], then: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        then(panel.urls)
    }

    /// Each PDF / PowerPoint becomes a deck (named after the file) and goes into the plan.
    private func importDeck(_ urls: [URL]) {
        importing = true
        Task {
            for url in urls {
                let r = await SlideImport.slides(from: [url])
                guard !r.slides.isEmpty else { continue }
                let d = Deck(title: url.deletingPathExtension().lastPathComponent, slides: r.slides)
                state.library.decks.insert(d, at: 0)
                add(ServiceItem(kind: .deck, title: d.title, refID: d.id))
            }
            importing = false
        }
    }

    private var emptyPlan: some View {
        let copy = ServicePlan.copyLatest(before: ServicePlan.key(state.planDate), in: state.library.plans)
        return VStack(spacing: 10) {
            Text("No plan for this date").font(.headline)
            Text("Add songs, slides and scripture with +.").font(.subheadline).foregroundStyle(UI.dim)
                .multilineTextAlignment(.center)
            if !copy.isEmpty {
                Button("Copy Last Plan") { state.plan = copy }.buttonStyle(.borderedProminent)
            }
            Button("Start with Sections") {
                state.plan = ["Pre-service loop", "Worship", "Sermon", "Post-service loop"].map { ServiceItem(kind: .section, title: $0) }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { drops, _ in insert(drops, at: 0); return true }   // an empty plan takes drops too
    }
}

/// A small picture beside each plan item, as Proclaim shows: the item's picture or video, its motion background, or its
/// first slide in the main screen's look. Scripture, the sermon and cues keep their icon.
struct PlanThumb: View {
    @EnvironmentObject var state: AppState
    let item: ServiceItem
    let icon: String

    private var still: URL? {
        if let m = item.media { return URL(fileURLWithPath: m) }
        if let b = item.background { return URL(fileURLWithPath: b) }
        if item.kind == .deck, let s = state.library.decks.first(where: { $0.id == item.refID })?.slides.first, s.kind == .media, let m = s.media {
            return URL(fileURLWithPath: m)
        }
        return nil
    }
    private var firstSlide: Slide? { state.slides(for: item)?.first }
    /// The main screen's look without a playing video: a still is enough at this size, and 60 rows of video would be heavy.
    private var stillTheme: Theme {
        var t = state.outputTheme("main")
        if t.background == .video { t.background = .solid }
        return t
    }

    var body: some View {
        Group {
            if let still {
                MediaThumb(url: still)
            } else if [.song, .deck, .countdown].contains(item.kind), let slide = firstSlide {
                ScaledCanvas(content: .slide(slide), translation: nil, theme: stillTheme, animated: false)
            } else {
                Image(systemName: icon).foregroundStyle(item.isCue ? UI.accent : UI.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 36, height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
