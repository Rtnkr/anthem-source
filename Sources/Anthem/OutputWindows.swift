import AppKit
import SwiftUI

/// A projector output: scaled canvas on black.
struct ProjectorView: View {
    @EnvironmentObject var state: AppState
    let output: String

    var body: some View {
        ZStack {
            Color.black
            if state.outputConfig(output).layout == .confidence {
                ConfidenceView(output: output)
            } else {
                ScaledCanvas(content: state.displayed, translation: state.outputTranslation(output),
                             theme: state.outputTheme(output), alert: state.alert(for: output), blackout: state.blackout)
            }
        }
        .ignoresSafeArea()
    }
}

struct DisplayInfo: Identifiable, Hashable {
    let id: UInt32
    let name: String
    let isMain: Bool
}

/// Creates and positions the real output windows (floating window or full-screen on a display).
@MainActor
final class OutputWindows {
    private var windows: [String: NSWindow] = [:]
    private var targets: [String: String] = [:]
    /// Outputs aimed at a display that isn't connected (or at the operator's own screen): nothing is shown until another display is there.
    private var waiting: Set<String> = []

    static func displays() -> [DisplayInfo] {
        NSScreen.screens.enumerated().compactMap { i, s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return DisplayInfo(id: n.uint32Value, name: s.localizedName + (i == 0 ? " (this screen)" : ""), isMain: i == 0)
        }
    }

    /// Outputs waiting for a display that isn't there, with the reason, for the operator's warning.
    var onWaiting: (([String]) -> Void)?

    private static func number(_ s: NSScreen) -> UInt32? { (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }

    /// A display's lasting identity. Its number can change after it's unplugged or the Mac sleeps; this doesn't.
    static func uuid(_ id: UInt32) -> String? {
        guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String?
    }

    /// Display numbers seen before, with their lasting identity, so a projector that comes back under a new number is found.
    private var known: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "displayUUIDs") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "displayUUIDs") }
    }

    private func screen(_ id: UInt32) -> NSScreen? {
        if let s = NSScreen.screens.first(where: { Self.number($0) == id }) {
            if let u = Self.uuid(id), known[String(id)] != u { known[String(id)] = u }
            return s
        }
        // Not under that number any more: the same projector under its new number.
        guard let want = known[String(id)] else { return nil }
        return NSScreen.screens.first { s in Self.number(s).flatMap(Self.uuid) == want }
    }

    func sync(outputs: [(id: String, title: String, config: OutputConfig)], state: AppState) {
        // The operator's screen: where the Anthem window is, or the main screen while that window is off-screen or closed.
        let operatorScreen = (NSApp.windows.first { $0.title == "Anthem" }?.screen ?? NSScreen.main ?? NSScreen.screens.first)
            .flatMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber }?.uint32Value
        for (id, title, cfg) in outputs {
            let wantsWindow = cfg.enabled && (cfg.target == "window" || cfg.target.hasPrefix("display:"))
            guard wantsWindow else { close(id); continue }
            let displayID = cfg.target.hasPrefix("display:") ? UInt32(cfg.target.dropFirst(8)) : nil
            var screen = displayID.flatMap { self.screen($0) }       // nil for a floating window, or a display that isn't connected
            // An output never covers the screen the operator is working on; it waits for the projector to be plugged in.
            if let sc = screen, let n = Self.number(sc), n == operatorScreen { screen = nil }
            if displayID != nil, screen == nil {
                windows[id]?.orderOut(nil); windows[id] = nil; targets[id] = nil
                if !waiting.contains(id) {
                    waiting.insert(id)
                    Log.write("output \(id): display \(displayID!) is not connected or is the operator's screen; nothing is shown until another display is there")
                }
                continue
            }
            waiting.remove(id)
            if let w = windows[id], targets[id] == cfg.target, w.isVisible {
                if displayID == nil { continue }                     // a plain floating window has nothing to track
                if let screen {
                    if w.frame != screen.frame { w.setFrame(screen.frame, display: true) }   // resolution or arrangement changed
                    continue
                }
            }
            close(id)
            let window: NSWindow
            if let screen {
                window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
                window.level = .screenSaver
                window.setFrame(screen.frame, display: true)
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            } else {
                window = NSWindow(contentRect: NSRect(x: 80, y: 120, width: 640, height: 360),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
                window.title = title
                window.contentAspectRatio = NSSize(width: 16, height: 9)
            }
            window.isReleasedWhenClosed = false
            window.backgroundColor = .black
            window.contentView = NSHostingView(rootView: ProjectorView(output: id).environmentObject(state))
            window.orderFront(nil)
            windows[id] = window
            targets[id] = cfg.target
        }
        onWaiting?(outputs.filter { waiting.contains($0.id) }.map(\.title))
    }

    private func close(_ id: String) {
        windows[id]?.orderOut(nil)
        windows[id] = nil
        targets[id] = nil
        waiting.remove(id)
    }

    func bringToFront(_ id: String) { windows[id]?.orderFront(nil) }
}
