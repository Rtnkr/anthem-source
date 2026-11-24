import AVFoundation
import AppKit
import CoreImage
import SwiftUI

/// Looping, muted background videos. One player per file, shared by every window that shows it,
/// so all outputs stay on the same frame; NDI pulls frames from the same player.
@MainActor
final class VideoBackgrounds {
    static let shared = VideoBackgrounds()

    final class Clip {
        let player: AVPlayer
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        var lastFrame: CVPixelBuffer?
        /// Set when the file can't be decoded or playback broke; the theme's colour shows instead.
        private(set) var failed = false
        private let file: String
        private var observers: [NSObjectProtocol] = []
        private var status: NSKeyValueObservation?

        init(url: URL) {
            file = url.lastPathComponent
            let item = AVPlayerItem(url: url)
            item.add(output)
            player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            player.preventsDisplaySleepDuringVideoPlayback = false
            let nc = NotificationCenter.default
            // Loop: seek back and keep playing (a player paused by the system must not stay paused at the loop point).
            observers.append(nc.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            })
            observers.append(nc.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main) { [weak player] _ in
                player?.play()
            })
            observers.append(nc.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self?.fail(error?.localizedDescription ?? "playback stopped")
            })
            status = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                let reason = item.error?.localizedDescription ?? "unknown error"
                DispatchQueue.main.async { self?.fail(reason) }
            }
            player.play()
        }

        private func fail(_ reason: String) {
            guard !failed else { return }
            failed = true
            player.pause()
            lastFrame = nil
            Log.write("video background \(file) can't be played (\(reason)); showing the theme colour instead")
        }

        deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
    }

    private var clips: [String: Clip] = [:]
    private var checked: [String: Date] = [:]
    /// Thread-safe: NDI converts frames on its own queue.
    nonisolated private static let ci = CIContext(options: [.cacheIntermediates: false])

    /// The playing clip for a file, or nil when there's nothing to show (missing or undecodable), so callers fall back to the colour.
    func clip(_ file: String) -> Clip? {
        let url = AppPaths.backgroundURL(file)
        // A deleted file must not keep a player decoding in the background. Checked once a second, not every NDI frame.
        if Date().timeIntervalSince(checked[file] ?? .distantPast) > 1 {
            checked[file] = Date()
            guard FileManager.default.fileExists(atPath: url.path) else { clips[file] = nil; return nil }
        }
        if let c = clips[file] {
            if c.failed { return nil }
            if c.player.timeControlStatus == .paused { c.player.play() }    // e.g. after a system interruption
            return c
        }
        let c = Clip(url: url)
        clips[file] = c
        return c
    }

    /// Stops and drops a clip nothing shows any more (a Media video the operator moved away from).
    func release(_ file: String) { clips[file]?.player.pause(); clips[file] = nil }

    /// The frame playing now, for NDI (which renders off-screen and can't use a player layer). Cheap: the pixel buffer
    /// is only handed over; `image(from:)` does the GPU-to-CPU copy, off the main thread.
    func pixelBuffer(_ file: String) -> CVPixelBuffer? {
        guard let c = clip(file) else { return nil }
        let time = c.output.itemTime(forHostTime: CACurrentMediaTime())
        if c.output.hasNewPixelBuffer(forItemTime: time), let buffer = c.output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            c.lastFrame = buffer
        }
        return c.lastFrame
    }

    nonisolated static func image(from buffer: CVPixelBuffer) -> CGImage? {
        let ciImage = CIImage(cvPixelBuffer: buffer)
        return ci.createCGImage(ciImage, from: ciImage.extent)
    }

    func frame(_ file: String) -> CGImage? { pixelBuffer(file).flatMap(Self.image(from:)) }

    static func isVideo(_ url: URL) -> Bool { ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) }
}

/// A theme's background video, filling its frame.
struct VideoLayerView: NSViewRepresentable {
    let file: String

    func makeNSView(context: Context) -> PlayerHost { PlayerHost() }

    func updateNSView(_ view: PlayerHost, context: Context) {
        view.playerLayer.player = VideoBackgrounds.shared.clip(file)?.player
    }

    final class PlayerHost: NSView {
        let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }
}

extension CGContext {
    /// Draws `image` to cover `rect`, cropping whichever side overflows (like `scaledToFill`).
    func drawFilling(_ image: CGImage, in rect: CGRect) {
        let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        saveGState()
        clip(to: rect)
        draw(image, in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
        restoreGState()
    }
}
