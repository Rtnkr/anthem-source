import AVFoundation
import AppKit
import PDFKit
import SwiftUI

/// The video on Program, with its sound. One player shared by every output window (so the sound plays once and all
/// screens show the same frame); it starts when a video slide goes live and stops when something else does.
@MainActor
final class MediaPlayer: ObservableObject {
    static let shared = MediaPlayer()

    let player = AVPlayer()
    @Published private(set) var file: String?
    @Published private(set) var playing = false
    @Published private(set) var ended = false
    @Published var muted = false { didSet { player.isMuted = muted || offAir } }
    /// Preview mode: a video still plays on the monitors here but makes no sound in the room.
    var offAir = false { didSet { player.isMuted = muted || offAir } }
    @Published var loop = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    private var endObserver: NSObjectProtocol?

    private init() {
        player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = t.seconds.isFinite ? t.seconds : 0
                if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            }
        }
    }

    var remaining: Double { max(duration - time, 0) }

    /// Called whenever Program changes.
    func follow(_ live: LiveContent?) {
        if case .slide(let s)? = live, s.kind == .media, let path = s.media, VideoBackgrounds.isVideo(URL(fileURLWithPath: path)) {
            start(path, muted: s.muted ?? false, loop: s.loop ?? false)
        } else if file != nil {
            stop()
        }
    }

    private func start(_ path: String, muted: Bool, loop: Bool) {
        guard path != file else { return }   // the same video re-taken keeps playing
        let item = AVPlayerItem(url: URL(fileURLWithPath: path))
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.loop { self.player.seek(to: .zero); self.player.play() } else { self.playing = false; self.ended = true }   // hold the last frame
            }
        }
        player.replaceCurrentItem(with: item)
        file = path; time = 0; duration = 0; ended = false
        self.muted = muted; self.loop = loop
        player.play(); playing = true
    }

    func stop() {
        player.pause(); player.replaceCurrentItem(with: nil)
        file = nil; playing = false; ended = false; time = 0; duration = 0
    }

    func togglePlay() {
        if playing { player.pause(); playing = false; return }
        if ended { player.seek(to: .zero); ended = false }
        player.play(); playing = true
    }

    func seek(_ seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        ended = false
    }
}

/// The live video, fitted inside its frame.
struct MediaVideoView: NSViewRepresentable {
    func makeNSView(context: Context) -> VideoLayerView.PlayerHost {
        let v = VideoLayerView.PlayerHost()
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = MediaPlayer.shared.player
        return v
    }
    func updateNSView(_ view: VideoLayerView.PlayerHost, context: Context) {}
}

/// Play/pause, scrub, time left, mute and loop for the video on Program.
struct VideoTransport: View {
    @ObservedObject var media = MediaPlayer.shared

    var body: some View {
        if media.file != nil {
            HStack(spacing: 10) {
                Button { media.togglePlay() } label: { Image(systemName: media.playing ? "pause.fill" : "play.fill").frame(width: 16) }
                    .buttonStyle(.borderless).help(media.playing ? "Pause" : "Play")
                Text(Self.clock(media.time)).font(.caption.monospacedDigit())
                Slider(value: Binding(get: { media.time }, set: { media.seek($0) }), in: 0...max(media.duration, 0.1))
                    .controlSize(.small)
                Text("−" + Self.clock(media.remaining)).font(.caption.monospacedDigit()).foregroundStyle(media.remaining < 10 ? UI.live : UI.dim)
                Button { media.muted.toggle() } label: { Image(systemName: media.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 18) }
                    .buttonStyle(.borderless).help(media.muted ? "Unmute" : "Mute")
                Toggle(isOn: $media.loop) { Image(systemName: "repeat") }.toggleStyle(.button).controlSize(.small).help("Loop")
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Files dropped or picked into a deck become slides: pictures and videos as they are, PDFs one slide a page,
/// PowerPoint and Keynote files through Keynote's PDF export.
enum SlideImport {
    static let types = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "webp", "mp4", "mov", "m4v", "pdf", "pptx", "ppt", "key"]

    static func slides(from urls: [URL]) async -> (slides: [Slide], failed: [String]) {
        var slides: [Slide] = [], failed: [String] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            let name = url.deletingPathExtension().lastPathComponent
            switch ext {
            case "pdf":
                let pages = pdfPages(url)
                if pages.isEmpty { failed.append(url.lastPathComponent) }
                slides += pages.enumerated().map { Slide(kind: .media, title: "\(name) \($0.offset + 1)", media: $0.element.path) }
            case "pptx", "ppt", "key":
                if let pdf = await keynoteToPDF(url) {
                    slides += pdfPages(pdf).enumerated().map { Slide(kind: .media, title: "\(name) \($0.offset + 1)", media: $0.element.path) }
                } else { failed.append(url.lastPathComponent) }
            case _ where types.contains(ext):
                slides.append(Slide(kind: .media, title: name, media: adopt(url).path))
            default:
                failed.append(url.lastPathComponent)
            }
        }
        return (slides, failed)
    }

    /// Pictures and videos are copied into Application Support/Anthem/Media, so moving or renaming the original never
    /// breaks a slide. On the same disk APFS clones the file, so even a 4K video takes no extra space.
    nonisolated static func adopt(_ url: URL) -> URL {
        let fm = FileManager.default
        let d = AppPaths.supportDir.appendingPathComponent("Media", isDirectory: true)
        if url.standardizedFileURL.path.hasPrefix(d.path) { return url }
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var out = d.appendingPathComponent(url.lastPathComponent), n = 2
        while fm.fileExists(atPath: out.path) { out = d.appendingPathComponent("\(base) \(n).\(ext)"); n += 1 }
        return (try? fm.copyItem(at: url, to: out)) != nil ? out : url   // a failed copy keeps the original path
    }

    /// Where imported pages live (Application Support/Anthem/Slides).
    static var dir: URL {
        let d = AppPaths.supportDir.appendingPathComponent("Slides", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Each page as a 1920-wide PNG.
    static func pdfPages(_ url: URL) -> [URL] {
        guard let doc = PDFDocument(url: url) else { return [] }
        let stamp = UUID().uuidString.prefix(8)
        return (0..<doc.pageCount).compactMap { i in
            guard let page = doc.page(at: i) else { return nil }
            let box = page.bounds(for: .mediaBox)
            let scale = 1920 / max(box.width, 1)
            let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
            guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
            let out = dir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)-\(stamp)-\(i + 1).png")
            return (try? png.write(to: out)) != nil ? out : nil
        }
    }

    /// Keynote opens .pptx/.ppt/.key and exports a PDF (macOS asks once for permission to control Keynote).
    static func keynoteToPDF(_ url: URL) async -> URL? {
        let out = dir.appendingPathComponent(UUID().uuidString + ".pdf")
        // The paths travel as arguments, never inside the script text, so no file name can change what the script does.
        let script = """
        on run argv
            tell application "Keynote"
                set d to open (POSIX file (item 1 of argv))
                export d to (POSIX file (item 2 of argv)) as PDF
                close d saving no
            end tell
        end run
        """
        return await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script, url.path, out.path]
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            p.waitUntilExit()
            return p.terminationStatus == 0 && FileManager.default.fileExists(atPath: out.path) ? out : nil
        }.value
    }
}
