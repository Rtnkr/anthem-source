import Accelerate
import AppKit
import Foundation
import SwiftUI

// MARK: - NDI runtime (loaded dynamically; nothing from NDI is bundled)

private struct NDISendCreate {
    var name: UnsafePointer<CChar>?
    var groups: UnsafePointer<CChar>?
    var clockVideo: Bool
    var clockAudio: Bool
}

private struct NDIVideoFrame {
    var xres: Int32
    var yres: Int32
    var fourCC: UInt32
    var frameRateN: Int32
    var frameRateD: Int32
    var aspect: Float
    var formatType: Int32
    var timecode: Int64
    var data: UnsafeMutablePointer<UInt8>?
    var lineStride: Int32
    var metadata: UnsafePointer<CChar>?
    var timestamp: Int64
}

final class NDILibrary {
    typealias Initialize = @convention(c) () -> Bool
    typealias Create = @convention(c) (UnsafeRawPointer?) -> UnsafeMutableRawPointer?
    typealias SendVideo = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void
    typealias Destroy = @convention(c) (UnsafeMutableRawPointer?) -> Void

    fileprivate let create: Create
    fileprivate let send: SendVideo
    fileprivate let destroy: Destroy
    let path: String

    static let searchPaths = [
        "/usr/local/lib/libndi.dylib",
        "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
        "/Library/NDI Runtime/libndi.dylib",
        "/opt/homebrew/lib/libndi.dylib",
    ]

    private static var cached: NDILibrary?
    private(set) static var loadError = "NDI runtime not found."

    /// `custom` lets the user point at their own install; otherwise standard locations and NDI's env vars are tried.
    static func load(custom: String? = nil) -> NDILibrary? {
        if let cached { return cached }
        var candidates: [String] = []
        if let custom, !custom.isEmpty { candidates.append(custom) }
        for key in ["NDI_RUNTIME_DIR_V6", "NDI_RUNTIME_DIR_V5", "NDI_RUNTIME_DIR_V4"] {
            if let dir = ProcessInfo.processInfo.environment[key] { candidates.append(dir + "/libndi.dylib") }
        }
        candidates += searchPaths
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            guard let handle = dlopen(path, RTLD_NOW) else { continue }
            guard let i = dlsym(handle, "NDIlib_initialize"), let c = dlsym(handle, "NDIlib_send_create"),
                  let s = dlsym(handle, "NDIlib_send_send_video_v2"), let d = dlsym(handle, "NDIlib_send_destroy") else {
                loadError = "The NDI runtime at \(path) isn't supported."
                continue
            }
            guard unsafeBitCast(i, to: Initialize.self)() else {
                loadError = "NDI couldn't start on this Mac."
                continue
            }
            cached = NDILibrary(create: unsafeBitCast(c, to: Create.self), send: unsafeBitCast(s, to: SendVideo.self),
                                destroy: unsafeBitCast(d, to: Destroy.self), path: path)
            return cached
        }
        return nil
    }

    private init(create: @escaping Create, send: @escaping SendVideo, destroy: @escaping Destroy, path: String) {
        self.create = create; self.send = send; self.destroy = destroy; self.path = path
    }
}

/// One named NDI source. Frames are straight-alpha BGRA, so transparent themes work as key/fill.
/// Drawing, conversion and sending run on the sender's own queue; the buffers are only touched there.
final class NDISender: @unchecked Sendable {
    private let queue = DispatchQueue(label: "anthem.ndi.send", qos: .userInteractive)
    private let busy = NSLock()
    private var inFlight = false
    private let lib: NDILibrary
    private var handle: UnsafeMutableRawPointer?
    private let width: Int, height: Int, fps: Int32
    private var premult: [UInt8]
    private var straight: [UInt8]
    private let space = CGColorSpaceCreateDeviceRGB()

    init?(name: String, library: NDILibrary, width: Int = 1920, height: Int = 1080, fps: Int = 30) {
        lib = library
        self.width = width; self.height = height; self.fps = Int32(fps)
        premult = [UInt8](repeating: 0, count: width * height * 4)
        straight = premult
        var ok = false
        name.withCString { cName in
            var cfg = NDISendCreate(name: cName, groups: nil, clockVideo: false, clockAudio: false)
            handle = withUnsafePointer(to: &cfg) { lib.create(UnsafeRawPointer($0)) }
            ok = handle != nil
        }
        if !ok { return nil }
    }

    deinit { if let handle { lib.destroy(handle) } }

    /// Draws one frame via `draw` on the sender's queue, converts to straight-alpha BGRA and sends it. A frame asked for
    /// while the previous one is still being sent is dropped, so a slow receiver can't pile up work.
    func sendAsync(_ draw: @escaping @Sendable (CGContext) -> Void) {
        busy.lock(); defer { busy.unlock() }
        if inFlight { return }
        inFlight = true
        queue.async { [self] in
            send(draw)
            busy.lock(); inFlight = false; busy.unlock()
        }
    }

    private func send(_ draw: (CGContext) -> Void) {
        guard let handle else { return }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        premult.withUnsafeMutableBytes { src in
            guard let ctx = CGContext(data: src.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: info) else { return }
            ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.scaleBy(x: CGFloat(width) / OutputCanvas.size.width, y: CGFloat(height) / OutputCanvas.size.height)
            draw(ctx)
            straight.withUnsafeMutableBytes { dst in
                // Premultiplied → straight alpha, vectorised (was a per-pixel loop over 2 million pixels).
                var s = vImage_Buffer(data: src.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
                var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
                vImageUnpremultiplyData_RGBA8888(&s, &d, vImage_Flags(kvImageNoFlags))   // alpha in the 4th byte, as in BGRA
                var frame = NDIVideoFrame(
                    xres: Int32(width), yres: Int32(height),
                    fourCC: 0x41524742,                   // 'B','G','R','A'
                    frameRateN: fps * 1000, frameRateD: 1000, aspect: Float(width) / Float(height),
                    formatType: 1,                        // progressive
                    timecode: Int64.max,                  // let NDI synthesise
                    data: dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    lineStride: Int32(width * 4), metadata: nil, timestamp: 0)
                withUnsafePointer(to: &frame) { lib.send(handle, UnsafeRawPointer($0)) }
            }
        }
    }
}

// MARK: - Broadcaster

/// Renders each channel's canvas and feeds its NDI sender, compositing its own transitions.
@MainActor
final class NDIBroadcaster: ObservableObject {
    private final class Source {
        var sender: NDISender?
        var name = ""
        var current: CGImage?
        var previous: CGImage?
        var transition = Theme.Transition.cut
        var duration = 0.4
        var started = Date.distantPast
        var signature = ""
        var theme: Theme?
        var error: String?
        var format = OutputFormat.hd60
        var video: String?          // background video file, drawn under the rendered text every frame
        var videoDim = 0.0
    }

    @Published var status = "Off"
    private var sources: [String: Source] = [:]
    private var timer: Timer?
    var customLibraryPath = ""

    func configure(channel: String, enabled: Bool, name: String, format: OutputFormat = .hd60) {
        let src = sources[channel] ?? Source()
        sources[channel] = src
        if !enabled || src.name != name || src.format != format {
            src.sender = nil
            src.name = name
            src.format = format
        }
        src.error = nil
        if enabled, src.sender == nil {
            if let lib = NDILibrary.load(custom: customLibraryPath) {
                src.sender = NDISender(name: name, library: lib, width: format.width, height: format.height, fps: format.fps)
                if src.sender == nil { src.error = "Couldn't create NDI source “\(name)”." }
            } else {
                src.error = NDILibrary.loadError + " Install NDI Tools from ndi.video, then turn the output on again."
            }
        }
        let live = sources.values.filter { $0.sender != nil }.count
        if let error = sources.values.compactMap(\.error).first { status = error }
        else if live > 0 { status = "Sending \(live) source\(live == 1 ? "" : "s")" }
        else { status = "Off" }
        updateTimer()
    }

    var isRunning: Bool { sources.values.contains { $0.sender != nil } }

    /// Call whenever a channel's content, translation or theme changes.
    func update(channel: String, content: LiveContent?, translation: Translation?, theme: Theme, alert: String? = nil, blackout: Bool = false) {
        guard let src = sources[channel], src.sender != nil else { return }
        let sig = "\(content?.key ?? "none")|\(translation?.id ?? "")|\(alert ?? "")|\(blackout)"
        guard sig != src.signature || theme != src.theme || src.current == nil else { return }
        src.theme = theme
        let changedContent = !src.signature.hasPrefix("\(content?.key ?? "none")|")
        src.signature = sig

        // A video background is drawn frame by frame in `pump`; the text is rendered over a clear background.
        var drawn = theme
        let video = theme.background == .video ? theme.videoFile : nil
        if video != nil { drawn.background = .transparent }
        src.video = video
        src.videoDim = theme.imageDim
        let renderer = ImageRenderer(content: OutputCanvas(content: content, translation: translation, theme: drawn, animated: false, alert: alert, blackout: blackout))
        renderer.scale = 1
        renderer.isOpaque = false
        guard let image = renderer.cgImage else { return }
        src.previous = changedContent ? src.current : nil
        src.current = image
        src.transition = theme.transition
        src.duration = theme.transitionDuration
        src.started = Date()
        pump(src)
    }

    private func updateTimer() {
        if isRunning, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } else if !isRunning {
            timer?.invalidate(); timer = nil
        }
    }

    private var idleTicks = 0
    private func tick() {
        idleTicks += 1
        for src in sources.values where src.sender != nil {
            let animating = src.previous != nil && Date().timeIntervalSince(src.started) < src.duration + 0.05
            // 30 fps while a transition or video runs, ~4 fps otherwise so receivers keep the source alive.
            if animating || src.video != nil || idleTicks % 8 == 0 { pump(src) }
        }
    }

    private func pump(_ src: Source) {
        guard let sender = src.sender, let cur = src.current else { return }
        let t = src.duration > 0 ? min(Date().timeIntervalSince(src.started) / src.duration, 1) : 1
        let prev = t < 1 ? src.previous : nil
        if t >= 1 { src.previous = nil }
        let kind = src.transition
        let rect = CGRect(origin: .zero, size: OutputCanvas.size)
        let e = CGFloat(t * t * (3 - 2 * t))        // smoothstep
        let videoBuffer = src.video.flatMap { VideoBackgrounds.shared.pixelBuffer($0) }
        let dim = src.videoDim
        nonisolated(unsafe) let buffer = videoBuffer   // read-only on the sender's queue
        sender.sendAsync { ctx in
            if let buffer, let videoFrame = VideoBackgrounds.image(from: buffer) {
                ctx.drawFilling(videoFrame, in: rect)
                ctx.setFillColor(CGColor(gray: 0, alpha: dim)); ctx.fill(rect)
            }
            guard let prev, kind != .cut else { ctx.draw(cur, in: rect); return }
            ctx.saveGState(); ctx.setAlpha(1 - e); ctx.draw(prev, in: rect); ctx.restoreGState()
            ctx.saveGState(); ctx.setAlpha(e)
            switch kind {
            case .slide: ctx.draw(cur, in: rect.offsetBy(dx: 0, dy: -(1 - e) * 90))
            case .zoom:
                let s = 0.92 + 0.08 * e
                ctx.translateBy(x: rect.midX, y: rect.midY); ctx.scaleBy(x: s, y: s); ctx.translateBy(x: -rect.midX, y: -rect.midY)
                ctx.draw(cur, in: rect)
            default: ctx.draw(cur, in: rect)
            }
            ctx.restoreGState()
        }
    }
}
