import SwiftUI
import UniformTypeIdentifiers

/// The service plan for one date, Proclaim-style: sections, songs, decks, scripture and the sermon, in order.
/// Click an item to open it under the monitors; double-click puts it straight on Program. → past the end of a live item opens the next.
struct PlanSidebar: View {
    @EnvironmentObject var state: AppState
    @State private var pickDate = false
    @State private var importing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { pickDate.toggle() } label: {
                    Label(state.planDate.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)), systemImage: "calendar")
                        .font(.headline).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("Choose the service date")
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
                .help("Name this service, e.g. Guided prayer and worship")
            List {
                ForEach(state.plan) { item in
                    row(item)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        .onTapGesture(count: 2) { state.goLive(item) }
                        .onTapGesture { click(item) }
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
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                }
                .frame(width: 220, height: 300)
            }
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
                        .help("Its pictures, videos and slides play \(s) seconds each, then start again. Double-click the section to start.")
                }
            }
            .padding(.top, 6)
            .contextMenu {
                Picker("Loop pictures, videos & slides", selection: binding(item).seconds) {
                    Text("Off").tag(Int?.none)
                    ForEach([5, 8, 10, 15, 20, 30, 60], id: \.self) { Text("Every \($0) s").tag(Int?.some($0)) }
                }
                Button("Start") { state.goLive(item) }
                Divider()
                remove(item)
            }
        } else {
            HStack(spacing: 8) {
                Image(systemName: icon(item.kind)).foregroundStyle(UI.dim).frame(width: 18)
                Text(title(item)).lineLimit(1)
                Spacer(minLength: 4)
                if item.kind == .countdown {
                    DatePicker("Until", selection: Binding(get: { item.until ?? Date() }, set: { binding(item).wrappedValue.until = $0 }),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden().controlSize(.small).fixedSize().help("The time it counts down to")
                }
                if let s = item.seconds { Label("\(s)s", systemImage: "repeat").font(.caption).foregroundStyle(UI.dim).labelStyle(.titleAndIcon) }
                if missing(item) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("No longer in the library") }
            }
            .contextMenu {
                if item.kind == .deck {
                    Picker("Advance on its own", selection: binding(item).seconds) {
                        Text("Off").tag(Int?.none)
                        ForEach([5, 8, 10, 15, 20, 30], id: \.self) { Text("Every \($0) s").tag(Int?.some($0)) }
                    }
                }
                remove(item)
            }
        }
    }

    @ViewBuilder
    private func remove(_ item: ServiceItem) -> some View {
        if state.planSelection.count > 1, state.planSelection.contains(item.id) {
            Button("Remove \(state.planSelection.count) items from plan", role: .destructive) { state.removeSelectedPlanItems() }
        } else {
            Button("Remove from plan", role: .destructive) { state.plan.removeAll { $0.id == item.id }; state.planSelection.remove(item.id) }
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
        case .section: ""
        }
    }

    /// Library titles win, so renaming a song renames it in every plan.
    private func title(_ item: ServiceItem) -> String {
        switch item.kind {
        case .song: state.library.songs.first { $0.id == item.refID }?.title ?? item.title
        case .deck: state.library.decks.first { $0.id == item.refID }?.title ?? item.title
        default: item.title
        }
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
            Menu("Slide deck") {
                ForEach(state.library.decks) { d in Button(d.title) { add(ServiceItem(kind: .deck, title: d.title, refID: d.id)) } }
            }
            .disabled(state.library.decks.isEmpty)
            Button(state.preview.map { "Scripture: \($0.label)" } ?? "Scripture (select verses first)") {
                if let v = state.preview { add(ServiceItem(kind: .scripture, title: v.label, verses: v)) }
            }
            .disabled(state.preview == nil)
            Button("Sermon (voice)") { add(ServiceItem(kind: .sermon, title: "Sermon")) }
            Divider()
            Button("Pictures or Videos…") { pick(SlideImport.types.filter { !["pdf", "pptx", "ppt", "key"].contains($0) }) { urls in
                for url in urls { add(mediaItem(SlideImport.adopt(url))) }
            } }
            Button("PDF or PowerPoint…") { pick(["pdf", "pptx", "ppt", "key"]) { importDeck($0) } }
            Button("Countdown") {
                add(ServiceItem(kind: .countdown, title: "Service starts in", until: ServicePlan.time(10, 0, on: state.planDate)))
            }
        } label: { Image(systemName: "plus") }
        .menuIndicator(.hidden).fixedSize()
        .help("Add to this service")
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
            Text("Add songs, slides and scripture with +, in the order of the service.").font(.subheadline).foregroundStyle(UI.dim)
                .multilineTextAlignment(.center)
            if !copy.isEmpty {
                Button("Copy last plan") { state.plan = copy }.buttonStyle(.borderedProminent)
            }
            Button("Start with sections") {
                state.plan = ["Pre-service loop", "Worship", "Sermon", "Post-service loop"].map { ServiceItem(kind: .section, title: $0) }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { drops, _ in insert(drops, at: 0); return true }   // an empty plan takes drops too
    }
}
