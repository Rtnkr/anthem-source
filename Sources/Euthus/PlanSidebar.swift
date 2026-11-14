import SwiftUI

/// The service plan for one date, Proclaim-style: sections, songs, decks, scripture and the sermon, in order.
/// Click an item to open it under the monitors; double-click puts it straight on Program. → past the end of a live item opens the next.
struct PlanSidebar: View {
    @EnvironmentObject var state: AppState
    @State private var pickDate = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { pickDate.toggle() } label: {
                    Label(state.planDate.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)), systemImage: "calendar")
                        .font(.headline).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("Choose the service date")
                .popover(isPresented: $pickDate) {
                    DatePicker("Service date", selection: $state.planDate, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().padding()
                }
                Spacer()
                addMenu
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            List {
                ForEach(state.plan) { item in
                    row(item)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        .onTapGesture(count: 2) { if item.kind != .section { state.goLive(item) } }
                        .onTapGesture { if item.kind != .section { state.open(item) } }
                        .modifier(UI.SelectedRow(on: item.id == state.planItemID && item.kind != .section))
                }
                .onMove { state.plan.move(fromOffsets: $0, toOffset: $1) }
                .dropDestination(for: String.self) { drops, at in insert(drops, at: at) }
            }
            .listStyle(.sidebar)
            .overlay { if state.plan.isEmpty { emptyPlan } }
        }
        .onChange(of: state.planDate) { state.planItemID = nil }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ item: ServiceItem) -> some View {
        if item.kind == .section {
            TextField("Section", text: binding(item).title)
                .textFieldStyle(.plain).font(.caption.weight(.bold)).textCase(.uppercase).foregroundStyle(UI.dim)
                .padding(.top, 6)
                .contextMenu { remove(item) }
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

    private func remove(_ item: ServiceItem) -> some View {
        Button("Remove from plan", role: .destructive) { state.plan.removeAll { $0.id == item.id } }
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
            Button("Countdown") {
                add(ServiceItem(kind: .countdown, title: "Service starts in", until: ServicePlan.time(10, 0, on: state.planDate)))
            }
        } label: { Image(systemName: "plus") }
        .menuIndicator(.hidden).fixedSize()
        .help("Add to this service")
    }

    /// Songs and decks dragged in from the library ("song:<id>", "deck:<id>").
    private func insert(_ drops: [String], at index: Int) {
        let items = drops.compactMap { drop -> ServiceItem? in
            let parts = drop.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { return nil }
            switch parts[0] {
            case "song": return state.library.songs.first { $0.id == id }.map { ServiceItem(kind: .song, title: $0.title, refID: id) }
            case "deck": return state.library.decks.first { $0.id == id }.map { ServiceItem(kind: .deck, title: $0.title, refID: id) }
            default: return nil
            }
        }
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
