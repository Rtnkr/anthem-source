import AVFoundation
import AppKit
import ImageIO
import SwiftUI

/// The Media folder as a gallery. Clicking a picture or video makes it the background on every audience output;
/// the first tile puts the theme's own background back. The pick is for this session only.
struct MediaPanel: View {
    @EnvironmentObject var state: AppState
    @State private var files: [URL] = []
    /// On Scriptures the Media panel folds away (the transcript matters more there); the arrow opens it.
    var collapsible = false
    @AppStorage("mediaCollapsed") private var collapsed = true

    private var folder: URL? { state.settings.mediaFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    private static let kinds: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp", "mp4", "mov", "m4v"]

    var body: some View {
        Panel("Media", trailing: {
            if collapsible {
                Button { withAnimation(.easeOut(duration: 0.15)) { collapsed.toggle() } } label: {
                    Image(systemName: collapsed ? "chevron.down" : "chevron.up").font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain).foregroundStyle(UI.dim).help(collapsed ? "Show media" : "Hide media")
            }
        }) {
            if collapsible && collapsed {
                EmptyView()
            } else if folder == nil {
                VStack(spacing: 10) {
                    Text("Pictures and videos from a folder you choose, ready to put behind the verse.").font(.callout).foregroundStyle(UI.dim)
                    Button("Choose folder…") { if let f = Self.chooseFolder() { state.settings.mediaFolder = f.path } }.buttonStyle(PillButtonStyle())
                }
                .padding(14).frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
                        tile(selected: state.backgroundOverride == nil) { state.backgroundOverride = nil } content: {
                            ZStack { UI.raised; Image(systemName: "paintpalette").font(.title3).foregroundStyle(UI.dim) }
                        }
                        .help("The theme's own background")
                        ForEach(files, id: \.self) { url in
                            tile(selected: state.backgroundOverride == url) { state.backgroundOverride = url } content: { MediaThumb(url: url) }
                                .help(url.lastPathComponent + " — click for a background, drag into the plan to show it")
                                .draggable("media:" + url.path)
                        }
                    }
                    .padding(8)
                    if files.isEmpty {
                        Text("No pictures or videos in \(folder!.lastPathComponent).").font(.caption).foregroundStyle(UI.dim).padding(.bottom, 10)
                    }
                }
            }
        }
        // Files dropped into the folder (or removed) show up on their own: a directory listing every few seconds is cheap.
        .task(id: state.settings.mediaFolder) {
            while !Task.isCancelled { reload(); try? await Task.sleep(for: .seconds(3)) }
        }
    }

    private func tile<C: View>(selected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        content()
            .frame(height: 52).frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? UI.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }

    private func reload() {
        guard let folder else { files = []; return }
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let next = found.filter { Self.kinds.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if next != files { files = next }
        // Only a file that is really gone drops the backdrop; a folder that blinks away (network drive, sync) doesn't.
        if let o = state.backgroundOverride, FileManager.default.fileExists(atPath: folder.path), !FileManager.default.fileExists(atPath: o.path) { state.backgroundOverride = nil }   // file gone: back to the theme
    }

    static func choosePicture() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false
        panel.message = "Choose the church logo for the Logo quick screen."
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.message = "Choose the folder whose pictures and videos Euthus may use as backgrounds."
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// A small thumbnail: a downsampled picture, or the first second of a video.
struct MediaThumb: View {
    let url: URL
    var fit = false
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                if fit { Image(decorative: image, scale: 1).resizable().scaledToFit() } else { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            } else { ProgressView().controlSize(.small) }
            if VideoBackgrounds.isVideo(url) {
                Image(systemName: "play.fill").font(.caption2).foregroundStyle(.white).padding(4)
                    .background(.black.opacity(0.6), in: Circle()).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(4)
            }
        }
        .task(id: url) { image = await Self.thumbnail(url) }
    }

    static func thumbnail(_ url: URL, size: Int = 240) async -> CGImage? {
        if VideoBackgrounds.isVideo(url) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: size, height: size)
            return try? await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        }
        return await Task.detached(priority: .utility) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: size,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }.value
    }
}
