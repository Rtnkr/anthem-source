import AVFoundation
import AppKit
import ImageIO
import SwiftUI

/// The Media folder as a gallery. Clicking a picture or video makes it the background on every audience output;
/// the first tile puts the theme's own background back. The pick is for this session only.
struct MediaPanel: View {
    @EnvironmentObject var state: AppState
    @State private var files: [URL] = []
    @State private var folders: [URL] = []
    @State private var counts: [URL: Int] = [:]
    /// Where we are inside the Media folder ("" is the top; "recaps/2024" is two levels in).
    @AppStorage("mediaSubfolder") private var sub = ""
    /// On Scriptures the Media panel folds away (the transcript matters more there); the arrow opens it.
    var collapsible = false
    @AppStorage("mediaCollapsed") private var collapsed = true

    private var folder: URL? { state.settings.mediaFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    /// The folder being shown: the chosen subfolder while it exists, otherwise the Media folder itself.
    private var current: URL? {
        guard let folder else { return nil }
        guard !sub.isEmpty else { return folder }
        let c = folder.appendingPathComponent(sub, isDirectory: true).standardizedFileURL
        var isDir: ObjCBool = false
        return c.path.hasPrefix(folder.standardizedFileURL.path + "/") && FileManager.default.fileExists(atPath: c.path, isDirectory: &isDir) && isDir.boolValue ? c : folder
    }
    private static let kinds: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp", "mp4", "mov", "m4v"]

    var body: some View {
        Panel("Media", collapsed: collapsible ? $collapsed : nil) {
            if folder == nil {
                VStack(spacing: 10) {
                    Text("Choose a folder of pictures and videos.").font(.callout).foregroundStyle(UI.dim)
                    Button("Choose Folder…") { if let f = Self.chooseFolder() { state.settings.mediaFolder = f.path } }.buttonStyle(PillButtonStyle())
                }
                .padding(14).frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    if !sub.isEmpty { breadcrumb }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
                        tile(selected: state.backgroundOverride == nil) { state.backgroundOverride = nil } content: {
                            ZStack { UI.raised; Image(systemName: "paintpalette").font(.title3).foregroundStyle(UI.dim) }
                        }
                        .help("Theme Background")
                        ForEach(folders, id: \.self) { f in
                            tile(selected: false) { sub = relative(f) } content: {
                                ZStack {
                                    UI.raised
                                    VStack(spacing: 2) {
                                        Image(systemName: "folder.fill").font(.title3).foregroundStyle(UI.accent)
                                        Text(f.lastPathComponent).font(.caption2).lineLimit(1).truncationMode(.middle)
                                    }
                                    .padding(.horizontal, 4)
                                    Text("\(counts[f] ?? 0)").font(.caption2.monospacedDigit()).foregroundStyle(UI.dim)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(4)
                                }
                            }
                            .help(f.lastPathComponent)
                        }
                        ForEach(files, id: \.self) { url in
                            tile(selected: state.backgroundOverride == url) { state.backgroundOverride = url } content: { MediaThumb(url: url) }
                                .onHover { if $0 { BackgroundImages.prefetch(url.path) } }
                                .help(url.lastPathComponent)
                                .draggable("media:" + url.path)
                                .contextMenu {
                                    // Media-folder files are referenced in place, as the plan does with them.
                                    Button("Show Now") { state.showQuickScreen(Self.slide(url)) }
                                    Button("Add to Quick Screens") { state.addQuickScreen(Self.slide(url)) }
                                }
                        }
                    }
                    .padding(8)
                    if files.isEmpty && folders.isEmpty {
                        Text("No pictures or videos.").font(.caption).foregroundStyle(UI.dim).padding(.bottom, 10)
                    }
                }
            }
        }
        // Files dropped into the folder (or removed) show up on their own: a directory listing every few seconds is cheap.
        .task(id: "\(state.settings.mediaFolder ?? "")|\(sub)") {
            while !Task.isCancelled { reload(); try? await Task.sleep(for: .seconds(3)) }
        }
    }

    /// Media folder › sub › sub, each part a step back up.
    private var breadcrumb: some View {
        let parts = sub.split(separator: "/").map(String.init)
        return HStack(spacing: 4) {
            Button { sub = parts.dropLast().joined(separator: "/") } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless).help("Up one folder")
            Button(folder?.lastPathComponent ?? "Media") { sub = "" }.buttonStyle(.borderless)
            ForEach(parts.indices, id: \.self) { i in
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(UI.dim)
                Button(parts[i]) { sub = parts[...i].joined(separator: "/") }.buttonStyle(.borderless).disabled(i == parts.count - 1)
            }
            Spacer(minLength: 0)
        }
        .font(.caption).lineLimit(1).foregroundStyle(UI.dim)
        .padding(.horizontal, 10).padding(.top, 8)
    }

    private func relative(_ f: URL) -> String {
        guard let root = folder?.standardizedFileURL.path else { return "" }
        return String(f.standardizedFileURL.path.dropFirst(root.count + 1))
    }

    static func slide(_ url: URL) -> Slide { Slide(kind: .media, title: url.deletingPathExtension().lastPathComponent, media: url.path) }

    private func tile<C: View>(selected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        content()
            .frame(height: 52).frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? UI.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }

    /// Pictures and videos in the Media folder, by name.
    static func files(in folder: URL?) -> [URL] {
        guard let folder else { return [] }
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return found.filter { kinds.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Folders directly inside `folder`, by name (no deeper walk).
    static func subfolders(in folder: URL?) -> [URL] {
        guard let folder else { return [] }
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])) ?? []
        return found.filter { let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]); return v?.isDirectory == true && v?.isPackage != true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func reload() {
        guard let folder, let current else { files = []; folders = []; return }
        // The remembered subfolder is gone (renamed, deleted): back to the top, but not while the whole drive blinks away.
        if !sub.isEmpty, current == folder, FileManager.default.fileExists(atPath: folder.path) { sub = ""; return }
        let next = Self.files(in: current)
        if next != files { files = next }
        let dirs = Self.subfolders(in: current)
        if dirs != folders { folders = dirs }
        // One listing per subfolder shown, never the whole tree.
        let c = Dictionary(uniqueKeysWithValues: dirs.map { ($0, Self.files(in: $0).count + Self.subfolders(in: $0).count) })
        if c != counts { counts = c }
        // Only a file that is really gone drops the backdrop; a folder that blinks away (network drive, sync) doesn't.
        if let o = state.backgroundOverride, FileManager.default.fileExists(atPath: folder.path), !FileManager.default.fileExists(atPath: o.path) { state.backgroundOverride = nil }   // file gone: back to the theme
    }

    static func choosePicture(_ message: String = "Choose a logo.", videos: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = videos ? [.image, .movie] : [.image]; panel.allowsMultipleSelection = false
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.message = "Choose a folder of pictures and videos."
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// A small thumbnail: a downsampled picture, or the first second of a video.
struct MediaThumb: View {
    let url: URL
    var fit = false
    @State private var image: CGImage?

    /// `synchronous`: decode now, for off-screen renders (NDI, PDF export, phone remote) where `.task` never runs.
    init(url: URL, fit: Bool = false, synchronous: Bool = false) {
        self.url = url; self.fit = fit
        _image = State(initialValue: Self.cache.object(forKey: url as NSURL)?.image ?? (synchronous ? Self.thumbnailNow(url) : nil))
    }

    private final class Box { let image: CGImage; init(_ i: CGImage) { image = i } }
    /// Thumbnails survive the view being recreated (scrolling, tab switches) instead of being decoded again.
    private static let cache: NSCache<NSURL, Box> = { let c = NSCache<NSURL, Box>(); c.countLimit = 400; return c }()
    private static func remember(_ url: URL, _ image: CGImage?) -> CGImage? { if let image { cache.setObject(Box(image), forKey: url as NSURL) }; return image }

    private static func thumbnailNow(_ url: URL) -> CGImage? {
        if VideoBackgrounds.isVideo(url) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 1280, height: 1280)
            return remember(url, try? gen.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil))
        }
        return remember(url, imageThumb(url, size: 1280))
    }

    nonisolated private static func imageThumb(_ url: URL, size: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: size,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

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
        .task(id: url) { if image == nil { image = Self.remember(url, await Self.thumbnail(url)) } }
    }

    static func thumbnail(_ url: URL, size: Int = 240) async -> CGImage? {
        if VideoBackgrounds.isVideo(url) {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: size, height: size)
            return try? await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        }
        return await Task.detached(priority: .utility) { imageThumb(url, size: size) }.value
    }
}
