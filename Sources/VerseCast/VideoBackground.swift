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
        var lastFrame: CGImage?
        private var loop: NSObjectProtocol?

        init(url: URL) {
            let item = AVPlayerItem(url: url)
            item.add(output)
            player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            player.preventsDisplaySleepDuringVideoPlayback = false
            loop = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak player] _ in
                player?.seek(to: .zero)
            }
            player.play()
        }

        deinit { if let loop { NotificationCenter.default.removeObserver(loop) } }
    }

    private var clips: [String: Clip] = [:]
    private let ci = CIContext(options: [.cacheIntermediates: false])

    func clip(_ file: String) -> Clip? {
        if let c = clips[file] { return c }
        let url = AppPaths.backgroundsDir.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let c = Clip(url: url)
        clips[file] = c
        return c
    }

    /// The frame playing now, for NDI (which renders off-screen and can't use a player layer).
    func frame(_ file: String) -> CGImage? {
        guard let c = clip(file) else { return nil }
        let time = c.output.itemTime(forHostTime: CACurrentMediaTime())
        if c.output.hasNewPixelBuffer(forItemTime: time), let buffer = c.output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            c.lastFrame = ci.createCGImage(CIImage(cvPixelBuffer: buffer), from: CIImage(cvPixelBuffer: buffer).extent)
        }
        return c.lastFrame
    }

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
