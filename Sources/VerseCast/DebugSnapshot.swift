import AppKit
import SwiftUI

/// Developer aid: `VC_SNAP=/tmp/x.png [VC_TAB=slides] [VC_SHEET=settings] [VC_DEMO=1] open -n VerseCast.app`
/// makes the app render its own window to a PNG and quit. No effect unless VC_SNAP is set.
@MainActor
enum DebugSnapshot {
    static var path: String? { ProcessInfo.processInfo.environment["VC_SNAP"] }
    static var tab: String? { ProcessInfo.processInfo.environment["VC_TAB"] }
    static var sheet: String? { ProcessInfo.processInfo.environment["VC_SHEET"] }

    /// `VC_ENGINETEST="<wav>|<apple|parakeet|both>|<speed>"` plays a file through the live pipeline and prints what is detected.
    static func engineTest(state: AppState) async {
        guard let spec = ProcessInfo.processInfo.environment["VC_ENGINETEST"] else { return }
        let parts = spec.split(separator: "|").map(String.init)
        let mode = EngineMode.allCases.first { $0.rawValue.lowercased() == parts[1] } ?? .both
        while state.translations.isEmpty || state.index == nil { try? await Task.sleep(for: .milliseconds(300)) }
        state.settings.verseMode = .auto
        state.settings.meaningSuggestions = false
        state.settings.speech.engine = mode
        state.speech.settings = state.settings.speech
        state.selectedID = "NKJV"
        var seen = 0
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                if state.detections.count != seen || seen == 0 {
                    for d in state.detections.prefix(max(0, state.detections.count - seen)).reversed() {
                        print(String(format: "  t=%6.1fs  [%@] %@ — %@   → live: %@ (%@)", state.speech.audioClock, d.subtitle, d.title, d.kind == .command ? "command" : "ref",
                                     state.live.map { $0.key } ?? "nil", state.selectedID)); fflush(stdout)
                    }
                    seen = state.detections.count
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        let t0 = Date()
        do { try await state.speech.transcribeThroughPipe(file: URL(fileURLWithPath: parts[0]), mode: mode, speed: Double(parts[2]) ?? 3) }
        catch { print("ERROR:", error) }
        try? await Task.sleep(for: .seconds(2))
        watcher.cancel()
        print("mode \(mode.rawValue): done in \(Int(Date().timeIntervalSince(t0))) s; detections: \(state.detections.count)")
        print("APPLE TEXT :", state.speech.committed.prefix(300))
        print("PARAKEET TEXT:", (state.speech.pkCommitted + " " + state.speech.pkTail).prefix(300))
        NSApp.terminate(nil)
    }

    static func run(state: AppState) async {
        guard let path else { return }
        var waited = 0
        while state.translations.isEmpty || state.index == nil {
            try? await Task.sleep(for: .milliseconds(300))
            waited += 1
            if waited % 10 == 0 { print("waiting: translations=\(state.translations.count) loading=\(state.loading) index=\(state.index != nil) building=\(state.indexBuilding) \(Int(state.indexProgress * 100))%"); fflush(stdout) }
        }
        if ProcessInfo.processInfo.environment["VC_DEMO"] != nil {
            state.settings.verseMode = .auto
            state.process("good morning church please turn with me to John chapter 3 verse 16", final: true)
            state.process("for God so loved the world that he gave his only son", final: true)
            state.process("the grace of God has appeared bringing salvation to all people", final: true)
            state.process("next verse", final: true)
            state.queue = [QueueItem(content: .verse(VerseRef(book: 45, chapter: 8, start: 28)), title: "Romans 8:28"),
                           QueueItem(content: .verse(VerseRef(book: 19, chapter: 23, start: 1)), title: "Psalms 23:1")]
            state.speech.committed = "Good morning church. Please turn with me to John chapter 3, verse 16. For God so loved the world, that he gave his only son."
        }
        if ProcessInfo.processInfo.environment["VC_KEYTEST"] != nil {
            try? await Task.sleep(for: .seconds(1.5))
            guard let win = NSApp.windows.first(where: { $0.title == "VerseCast" }) else { print("keytest: no window"); NSApp.terminate(nil); return }
            win.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(0.5))
            print("keyWindow:", NSApp.keyWindow?.title ?? "nil", "| firstResponder:", String(describing: type(of: win.firstResponder as Any)))
            state.show(VerseRef(book: 1, chapter: 1, start: 1))
            for (name, code) in [("right", UInt16(124)), ("down", 125), ("right", 124), ("left", 123), ("up", 126)] {
                let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: win.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
                NSApp.sendEvent(ev)
                try? await Task.sleep(for: .milliseconds(200))
                print("key \(name):", state.live.map { $0.key } ?? "nil")
            }
            NSApp.terminate(nil); return
        }
        try? await Task.sleep(for: .seconds(2.5))
        guard let window = NSApp.windows.first(where: { $0.title == "VerseCast" && $0.isVisible }) ?? NSApp.windows.first(where: { $0.isVisible }),
              let view = (window.attachedSheet?.contentView?.superview ?? window.attachedSheet?.contentView) ?? window.contentView?.superview ?? window.contentView else { print("no window"); NSApp.terminate(nil); return }
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        NSApp.terminate(nil)
    }
}
