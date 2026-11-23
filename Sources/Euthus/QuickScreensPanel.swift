import SwiftUI

/// Proclaim-style quick screens: a gallery of ready-made screens (Logo, Blank and the operator's own), one click to air.
/// Pictures and videos are added from the Media panel (right-click › Add to Quick Screens) or with +.
struct QuickScreensPanel: View {
    @EnvironmentObject var state: AppState
    @AppStorage("quickScreensCollapsed") private var collapsed = false
    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 8)]

    var body: some View {
        Panel("Quick Screens", collapsed: $collapsed, trailing: {
            Menu {
                Button("New Text Screen…") { state.sheet = .quickScreen }
                Button("Picture or Video…") {
                    if let url = MediaPanel.choosePicture("Choose a picture or video.", videos: true) {
                        state.addQuickScreen(Slide(kind: .media, title: url.deletingPathExtension().lastPathComponent, media: SlideImport.adopt(url).path))
                    }
                }
            } label: { Image(systemName: "plus") }
            .menuIndicator(.hidden).fixedSize().buttonStyle(IconButtonStyle()).help("Add Quick Screen")
        }) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                tile("Logo", active: isLogo) { if isLogo { state.clear() } else { state.showLogo() } } preview: {
                    if let logo = state.settings.logoFile {
                        ZStack { Color.black; MediaThumb(url: URL(fileURLWithPath: logo), fit: true) }
                    } else {
                        ZStack { Color.black; Image(systemName: "seal").foregroundStyle(UI.dim) }
                    }
                }
                tile("Blank", active: state.blackout) { state.blackout.toggle() } preview: { Color.black }
                ForEach(state.settings.quickScreens) { q in
                    tile(name(q), active: isLive(q)) { if isLive(q) { state.clear() } else { state.showQuickScreen(q) } } preview: {
                        if q.kind == .media, let m = q.media {
                            ZStack { Color.black; MediaThumb(url: URL(fileURLWithPath: m), fit: true) }
                        } else {
                            ScaledCanvas(content: .slide(q), translation: state.outputTranslation("main"), theme: state.outputTheme("main"), animated: false)
                        }
                    }
                    .contextMenu {
                        Button("Remove", role: .destructive) { state.settings.quickScreens.removeAll { $0.id == q.id } }
                    }
                }
            }
            .padding(10)
        }
    }

    /// On air = on Program and not cleared; clicking a tile that is on air takes it off again.
    private var isLogo: Bool { if case .slide(let s)? = state.live, !state.cleared { return s.id == AppState.logoSlideID } else { return false } }
    private func isLive(_ q: Slide) -> Bool { if case .slide(let s)? = state.live, !state.cleared { return s.id == q.id } else { return false } }

    private func name(_ q: Slide) -> String {
        if !q.title.isEmpty { return q.title }
        return q.media.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "Untitled"
    }

    private func tile<P: View>(_ title: String, active: Bool, action: @escaping () -> Void, @ViewBuilder preview: () -> P) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            preview()
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? UI.live : UI.stroke, lineWidth: active ? 2 : 1))
            Text(title).font(.caption2.weight(.medium)).lineLimit(1).foregroundStyle(active ? .primary : UI.dim)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}
