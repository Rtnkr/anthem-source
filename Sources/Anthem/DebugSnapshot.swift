import AppKit
import AVFoundation
import SwiftUI

/// Developer aid: `VC_SNAP=/tmp/x.png [VC_TAB=slides] [VC_SHEET=alerts|outputs|help|lexicon|legal] [VC_LIGHT=1] [VC_DEMO=1] open -n Anthem.app`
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
        if let loc = ProcessInfo.processInfo.environment["VC_LOCALE"] { state.settings.speech.localeID = loc }   // e.g. te-IN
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

    private static func motionTest() async -> Bool {
        let html = """
        <body style="margin:0;width:1920px;height:1080px;overflow:hidden">
        <div style="width:100%;height:100%;background:linear-gradient(90deg,#000,#fff);animation:m 2s linear infinite"></div>
        <style>@keyframes m { 50% { opacity: 0.1 } }</style></body>
        """
        let t0 = Date()
        guard case .success(let job) = AIMotion.start(html: html, seconds: 2, fps: 24, then: { _ in [:] }) else { print("motiontest: didn't start"); return false }
        if case .success = AIMotion.start(html: html, seconds: 2, fps: 24, then: { _ in [:] }) { print("motiontest: a second render was not refused"); return false }
        var status: [String: Any] = [:]
        for _ in 0..<600 {
            try? await Task.sleep(for: .milliseconds(200))
            status = AIMotion.status(job)
            if status["state"] as? String != "rendering" { break }
        }
        guard status["state"] as? String == "done", let path = status["path"] as? String else { print("motiontest:", status["error"] ?? status["state"] ?? "timeout"); return false }
        defer { try? FileManager.default.removeItem(atPath: path) }
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let size = (try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)) ?? .zero
        // The virtual clock really moves the animation: the start and the middle (opacity 1 vs 0.1 over white) differ.
        func luma(_ t: Double) async -> Int {
            let gen = AVAssetImageGenerator(asset: asset); gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            guard let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image,
                  let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return -1 }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(ctx.data!.load(as: UInt8.self))
        }
        let (a, b) = (await luma(0), await luma(1))
        print("motiontest: \(String(format: "%.2f", duration)) s, \(Int(size.width))×\(Int(size.height)), brightness \(a) → \(b),",
              "preview \(status["preview"] != nil), rendered in \(Int(Date().timeIntervalSince(t0))) s")
        return FileManager.default.fileExists(atPath: path) && abs(duration - 2) < 0.1 && size == CGSize(width: 1920, height: 1080)
            && a >= 0 && b >= 0 && abs(a - b) > 40 && status["preview"] != nil
    }

    static func run(state: AppState) async {
        guard let path else { return }
        // `VC_SHARETEST=1` checks .anthem export/import and folder sync in a scratch folder.
        if ProcessInfo.processInfo.environment["VC_SHARETEST"] != nil {
            print(SharingSelfTest.run() ? "sharetest: all pass" : "sharetest: FAILURES"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        // `VC_BIBLETEST=1` checks the app's bundled Bibles against ALLOWED.txt; `VC_BIBLETEST=<repo>/Resources` checks the source tree.
        if let spec = ProcessInfo.processInfo.environment["VC_BIBLETEST"] {
            let dir = spec == "1" ? Bundle.main.resourceURL! : URL(fileURLWithPath: spec)
            print(BibleLoader.allowlistTest(resources: dir) ? "bibletest: all pass" : "bibletest: FAILURES"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        // `VC_MOTIONTEST=1` records a 2 s, 24 fps CSS gradient loop and checks the MP4 (deleted afterwards).
        if ProcessInfo.processInfo.environment["VC_MOTIONTEST"] != nil {
            print(await motionTest() ? "motiontest: all pass" : "motiontest: FAILURES"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        var waited = 0
        while state.translations.isEmpty || state.index == nil {
            try? await Task.sleep(for: .milliseconds(300))
            waited += 1
            if waited % 10 == 0 { print("waiting: translations=\(state.translations.count) loading=\(state.loading) index=\(state.index != nil) building=\(state.indexBuilding) \(Int(state.indexProgress * 100))%"); fflush(stdout) }
        }
        // `VC_RENDERTEST=<dir>`: draws a verse in a theme with the box behind the words, and the same verse and a picture
        // on a Stream / ATEM output (green key), to PNGs for a look; checks the key colour fills the frame.
        if let dir = ProcessInfo.processInfo.environment["VC_RENDERTEST"] {
            let ref = VerseRef(book: 43, chapter: 3, start: 16)
            func png(_ name: String, _ content: LiveContent, _ theme: Theme) -> NSBitmapImageRep? {
                let r = ImageRenderer(content: OutputCanvas(content: content, translation: state.translation, theme: theme, animated: false))
                r.scale = 0.5
                guard let cg = r.cgImage else { return nil }
                let rep = NSBitmapImageRep(cgImage: cg)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
                return rep
            }
            var boxed = state.themes.theme("azure"); boxed.textBox = RGBA(0, 0, 0, 0.6)
            _ = png("box", .verse(ref), boxed)
            let saved = state.outputs["out4"]
            state.setScreenKind("out4", .stream)
            let key = state.outputTheme("out4")
            state.outputs["out4"] = saved
            let corner = png("stream", .verse(ref), key)?.colorAt(x: 4, y: 4)
            print("rendertest: stream corner \(corner.map { "\($0.redComponent),\($0.greenComponent),\($0.blueComponent)" } ?? "nil") fullMedia=\(key.fullMedia == true) bg=\(key.background.rawValue)")
            if let pic = state.settings.mediaFolder.flatMap({ MediaPanel.files(in: URL(fileURLWithPath: $0)).first { !VideoBackgrounds.isVideo($0) } }) {
                _ = png("stream-picture", .slide(Slide(kind: .media, title: "p", media: pic.path)), key)
            }
            fflush(stdout); NSApp.terminate(nil); return
        }
        // `VC_REMOTE=<web port>` switches the phone remote on for this test run (never saved) and keeps the app open 60 s.
        if let port = ProcessInfo.processInfo.environment["VC_REMOTE"].flatMap(Int.init) {
            state.settings.remoteControl = false; state.settings.httpPort = port; state.settings.oscPort = port + 1
            try? await Task.sleep(for: .milliseconds(300)); state.settings.remoteControl = true
            try? await Task.sleep(for: .seconds(1))
            print("remote: \(state.remote.summary) key=\(state.settings.remoteKey)"); fflush(stdout)
            try? await Task.sleep(for: .seconds(60)); NSApp.terminate(nil); return
        }
        // `VC_TYPED="joh 3 16|ps 2"` prints where each typed string lands (the type-ahead path).
        if let lines = ProcessInfo.processInfo.environment["VC_TYPED"] {
            for q in lines.split(separator: "|") {
                let ok = state.goToTyped(String(q))
                print("typed \(q) → \(ok ? "\(Canon.name(state.browseBook)) \(state.browseChapter):\(state.selStart ?? 0)" : "no match")"); fflush(stdout)
            }
        }
        // `VC_REPLAY="John 316. Let's go to the next verse.|…"` feeds each line word by word as partials, then as a final
        // (the way the recogniser delivers speech), printing every change to what is live. Starts from Psalms 1:1 when VC_REPLAY_FROM is set.
        if let text = ProcessInfo.processInfo.environment["VC_REPLAY"] {
            state.settings.verseMode = ProcessInfo.processInfo.environment["VC_REPLAY_MODE"] == "manual" ? .manual : .auto   // VC_REPLAY_MODE=manual
            if let loc = ProcessInfo.processInfo.environment["VC_LOCALE"] { state.settings.speech.localeID = loc; state.speech.settings = state.settings.speech }   // e.g. te-IN
            // VC_REPLAY_KEEP=1: one continuous sermon — what is on screen carries over from line to line.
            let keep = ProcessInfo.processInfo.environment["VC_REPLAY_KEEP"] != nil
            for line in text.split(separator: "|").map(String.init) {
                if keep { state.endUtteranceForTest() } else {
                    state.resetForTest()
                    state.selectedID = state.settings.primaryTranslation
                    if ProcessInfo.processInfo.environment["VC_REPLAY_FROM"] != nil { state.show(VerseRef(book: 19, chapter: 1, start: 1)) }
                }
                let words = line.split(separator: " ").map(String.init)
                var last = state.live.map(\.key) ?? "nil"
                for n in 1...words.count {
                    state.process(words.prefix(n).joined(separator: " "), final: false, allowChapterOnly: false)
                    let now = state.live.map(\.key) ?? "nil"
                    if now != last { print("    \"\(words.prefix(n).joined(separator: " "))\" → \(now)"); last = now }
                }
                state.process(line, final: true)
                let card = state.detections.first.map { "\($0.title) · \($0.subtitle)" } ?? "-"
                print("replay \"\(line)\" → \(state.live.map(\.key) ?? "nil") [\(state.selectedID)] sel=\(state.browseBook):\(state.browseChapter):\(state.selStart ?? 0) card=\(card)"); fflush(stdout)
            }
            NSApp.terminate(nil); return
        }
        // `VC_TETEST=<wav>` transcribes the first 20 s with the on-device Telugu model and prints the words with times.
        if let path = ProcessInfo.processInfo.environment["VC_TETEST"] {
            do {
                let asr = try TeluguASR()
                let f = try AVAudioFile(forReading: URL(fileURLWithPath: path))
                let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
                let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(min(f.length, 20 * Int64(f.processingFormat.sampleRate))))!
                try f.read(into: buf)
                precondition(f.processingFormat.sampleRate == 16000 && f.processingFormat.channelCount == 1, "VC_TETEST wants 16 kHz mono")
                _ = fmt
                let samples = Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
                let t0 = Date()
                let words = try asr.transcribe(samples)
                print("te: \(Int(Date().timeIntervalSince(t0) * 1000)) ms for \(samples.count / 16000) s")
                print("te: " + words.map(\.text).joined(separator: " "))
                print("te: first words " + words.prefix(5).map { "\($0.text)@\(String(format: "%.2f", $0.start))" }.joined(separator: " "))
            } catch { print("te: ERROR \(error)") }
            fflush(stdout); NSApp.terminate(nil); return
        }
        // `VC_READTEST="<telugu text>"` prints the verse the Telugu reading matcher finds in it.
        if let text = ProcessInfo.processInfo.environment["VC_READTEST"] {
            for _ in 0..<150 where state.teluguIndex == nil { try? await Task.sleep(for: .milliseconds(200)) }
            if let idx = state.teluguIndex, let (b, second) = idx.best(text) {
                print("read: \(b.ref.label) \(String(format: "%.2f", b.score)) matched \(b.matched), second \(String(format: "%.2f", second)), verses \(idx.refs.count)")
            } else { print("read: nothing (index \(state.teluguIndex == nil ? "missing" : "ok"))") }
            fflush(stdout); NSApp.terminate(nil); return
        }
        // `VC_INDICMAP="text|text"` prints the English tokens IndicSpeech makes of each Telugu line, and what the parser reads in them.
        if let spec = ProcessInfo.processInfo.environment["VC_INDICMAP"] {
            for line in spec.split(separator: "|").map(String.init) {
                let tokens = IndicSpeech.map(ReferenceParser.tokenize(line), IndicSpeech.telugu)
                let found = ReferenceParser.scan(tokens, from: 0, translation: state.translation, aliases: [], custom: [], commands: false, context: nil)
                print("map \(line)\n    → \(tokens.joined(separator: " "))\n    → \(found.compactMap { if case .reference(let r) = $0.kind { r.label } else { nil } })")
            }
            fflush(stdout); NSApp.terminate(nil); return
        }
        // `VC_TRANSCRIPT=<file>` replays a timed transcript ("<seconds>\t<text>" per line, e.g. a sermon's captions) through
        // the live pipeline as ~8 s utterances, word by word, and prints "shown\t<seconds>\t<ref>" for every verse put on
        // screen. tools/asr-lab/score.py scores that against a reference list. Set VC_LOCALE=te-IN for Telugu.
        if let file = ProcessInfo.processInfo.environment["VC_TRANSCRIPT"], let text = try? String(contentsOfFile: file, encoding: .utf8) {
            state.settings.verseMode = .auto
            state.settings.meaningSuggestions = false
            if let loc = ProcessInfo.processInfo.environment["VC_LOCALE"] { state.settings.speech.localeID = loc; state.speech.settings = state.settings.speech }
            while state.translations.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            // The Telugu reading index builds in the background; give it a moment (VC_NOREADING=1 tests without it).
            for _ in 0..<150 where state.teluguIndex == nil { try? await Task.sleep(for: .milliseconds(200)) }
            if ProcessInfo.processInfo.environment["VC_NOREADING"] != nil { state.teluguIndex = nil }
            state.resetForTest()
            let lines = text.split(separator: "\n").compactMap { l -> (Double, String)? in
                let p = l.split(separator: "\t", maxSplits: 1); guard p.count == 2, let t = Double(p[0]) else { return nil }; return (t, String(p[1]))
            }
            // `VC_TRANSCRIPT_WINDOWS=1`: each line is one overlapping window of a sliding listener (time = when it ends);
            // each is read whole as its own utterance.
            if ProcessInfo.processInfo.environment["VC_TRANSCRIPT_WINDOWS"] != nil {
                var last = state.live.map(\.key)
                let base = Date(); var now = 0.0
                state.clock = { base.addingTimeInterval(now) }
                for (t, text) in lines {
                    now = t
                    state.process(text, final: true)
                    state.endUtteranceForTest()
                    if let k = state.live.map(\.key), k != last, case .verse(let r)? = state.live { print("shown\t\(Int(t))\t\(r.label)"); fflush(stdout); last = k }
                }
                print("transcript done"); fflush(stdout)
                NSApp.terminate(nil); return
            }
            // Words get times spread over their caption line. Like the live recogniser: every word updates a partial (a
            // bare chapter may show once the text has not grown for 2 s), and a pause of 1 s or 40 words ends the utterance.
            var words: [(t: Double, w: String)] = []
            for (k, line) in lines.enumerated() {
                let ws = line.1.split(separator: " ").map(String.init)
                let end = k + 1 < lines.count ? min(lines[k + 1].0, line.0 + 6) : line.0 + 3
                for (n, w) in ws.enumerated() { words.append((line.0 + (end - line.0) * Double(n) / Double(max(ws.count, 1)), w)) }
            }
            var utter: [String] = [], last = state.live.map(\.key)
            let debug = ProcessInfo.processInfo.environment["VC_TRANSCRIPT_DEBUG"] != nil
            func report(_ t: Double) {
                if let now = state.live.map(\.key), now != last, case .verse(let r)? = state.live {
                    print("shown\t\(Int(t))\t\(r.label)" + (debug ? "\t" + utter.joined(separator: " ") : "")); fflush(stdout); last = now
                }
            }
            var now = 0.0
            let base = Date()
            state.clock = { base.addingTimeInterval(now) }
            for (k, w) in words.enumerated() {
                now = w.t
                utter.append(w.w)
                let gap = k + 1 < words.count ? words[k + 1].t - w.t : 9
                state.process(utter.joined(separator: " "), final: false, allowChapterOnly: false); report(w.t)
                if gap >= 2 || utter.count >= 60 {
                    state.process(utter.joined(separator: " "), final: true); report(w.t)
                    state.endUtteranceForTest(); utter = []
                } else if gap >= 2 {
                    state.process(utter.joined(separator: " "), final: false, allowChapterOnly: true); report(w.t)
                }
            }
            print("transcript done"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        // `VC_MEDIA=<folder>` points the Media panel at a folder and puts its first file behind the verse.
        // `VC_OUTPUT=out2` previews that output in Program and makes it a confidence monitor.
        if let o = ProcessInfo.processInfo.environment["VC_OUTPUT"], o != "main" { var c = state.outputConfig(o); c.layout = .confidence; c.enabled = true; c.target = "ndi"; state.outputs[o] = c }
        if let folder = ProcessInfo.processInfo.environment["VC_MEDIA"] {
            state.settings.mediaFolder = folder
            state.backgroundOverride = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil, options: .skipsHiddenFiles))?
                .sorted { $0.lastPathComponent < $1.lastPathComponent }.first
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
        await SuiteRunner.run(state: state)
        await SuiteRunner.sermon(state: state)
        if ProcessInfo.processInfo.environment["VC_LICENCETEST"] != nil {
            print(Licence.selfTest() ? "licence: all pass" : "licence: FAILURES")
            // `VC_LICENCEKEY=<key>` also checks a key made by tools/licence/make_licence.swift against the shipped public key.
            if let k = ProcessInfo.processInfo.environment["VC_LICENCEKEY"] { print("licence: real key ->", Licence.verify(k).map { "\($0.name), expires \($0.expires?.description ?? "never")" } ?? "REJECTED") }
            fflush(stdout)
            NSApp.terminate(nil); return
        }
        if ProcessInfo.processInfo.environment["VC_PLANTEST"] != nil {
            print(ServicePlan.selfTest() ? "plan: all pass" : "plan: FAILURES"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        // `VC_PLANDEMO=1` builds a throwaway plan on 2099-01-04 (removed again on quit), opens its first song, and walks
        // → past the last slide to check the next item opens in Preview without going on air.
        if ProcessInfo.processInfo.environment["VC_OFFAIR"] != nil { state.outputsLive = false }   // snapshot Preview mode
        if ProcessInfo.processInfo.environment["VC_PLANDEMO"] != nil {
            let day = Calendar.current.date(from: DateComponents(year: 2099, month: 1, day: 4))!
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { state.library.plans[ServicePlan.key(day)] = nil }
            }
            state.planDate = day
            let songs = state.library.songs.prefix(2).map { ServiceItem(kind: .song, title: $0.title, refID: $0.id) }
            let decks = state.library.decks.prefix(1).map { ServiceItem(kind: .deck, title: $0.title, refID: $0.id, seconds: 5) }
            state.plan = [ServiceItem(kind: .section, title: "Pre-service")] + decks + [ServiceItem(kind: .section, title: "Worship")] + songs
                + [ServiceItem(kind: .section, title: "Sermon"), ServiceItem(kind: .scripture, title: "John 3:16", verses: VerseRef(book: 43, chapter: 3, start: 16)),
                   ServiceItem(kind: .sermon, title: "Sermon")]
            try? await Task.sleep(for: .seconds(1))                        // let the sidebar's date-change reset run first
            if let first = songs.first {
                state.open(first)
                try? await Task.sleep(for: .seconds(1))
                state.showPreview()                                         // Live: first slide on air
                print("plan: live after Live =", state.live?.key ?? "nil", "| slides", state.activeSlides.count)
                state.present(slides: state.activeSlides, at: state.activeSlides.count - 1)
                let liveBefore = state.live
                state.stepSlide(1)
                print("plan: after → past end: tab", state.tab, "| item", state.plan.first { $0.id == state.planItemID }?.title ?? "-",
                      "| live unchanged", state.live == liveBefore)
                state.stepSlide(1)
                print("plan: second → stays on", state.plan.first { $0.id == state.planItemID }?.title ?? "-")
                fflush(stdout)
            }
        }
        // `VC_MEDIATEST="<pdf>|<video>"` imports both, puts the video on Program (muted), reports playback, then snapshots.
        // Nothing is saved to the library; the page PNGs it made are deleted on quit.
        if let spec = ProcessInfo.processInfo.environment["VC_MEDIATEST"] {
            let urls = spec.split(separator: "|").map { URL(fileURLWithPath: String($0)) }
            let (slides, failed) = await SlideImport.slides(from: urls)
            print("media: \(slides.count) slides, failed \(failed); kinds", Set(slides.map(\.kind.rawValue)))
            let made = slides.compactMap(\.media).filter { $0.hasPrefix(AppPaths.supportDir.path) }
            print("media: copied into the library", made.count, "of", slides.count, "| originals kept", urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
                made.forEach { try? FileManager.default.removeItem(atPath: $0) }
            }
            if let v = slides.firstIndex(where: { $0.media.map { VideoBackgrounds.isVideo(URL(fileURLWithPath: $0)) } == true }) {
                var muted = slides; muted[v].muted = true
                state.present(slides: muted, at: v)
                try? await Task.sleep(for: .seconds(2))
                let m = MediaPlayer.shared
                print("media: playing \(m.playing) muted \(m.player.isMuted) time \(String(format: "%.1f", m.time)) of \(String(format: "%.1f", m.duration))")
                state.present(slides: muted, at: 0)
                print("media: after switching to a page, player file", m.file ?? "nil")
                state.present(slides: muted, at: v)
            }
            fflush(stdout)
        }
        // `VC_CHORDTEST=1` checks the ChordPro reader, converter and transpose.
        if ProcessInfo.processInfo.environment["VC_CHORDTEST"] != nil {
            print(ChordPro.selfTest() ? "chordpro: all pass" : "chordpro: FAILURES"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        // `VC_UGTEST="way maker"` searches Ultimate Guitar, imports the top result and prints its slides.
        if let q = ProcessInfo.processInfo.environment["VC_UGTEST"] {
            do {
                let results = try await UltimateGuitar.search(q)
                print("ug: \(results.count) results; top:", results.prefix(3).map { "\($0.song) – \($0.artist) (\($0.votes))" })
                if let top = results.first {
                    let sheet = try await UltimateGuitar.sheet(top.url)
                    let slides = ChordPro.slides(ChordPro.normalize(sheet.content), title: sheet.song)
                    print("ug: \(sheet.song) key \(sheet.key): \(slides.count) slides; sections:", Array(Set(slides.compactMap(\.section))).sorted())
                    print("ug: first slide audience ↓\n\(slides.first?.body ?? "-")\nug: stage ↓\n\(slides.first?.chords ?? "-")")
                }
            } catch { print("ug: error", error.localizedDescription) }
            fflush(stdout); NSApp.terminate(nil); return
        }
        // `VC_SONGSNAP=<folder>` presents a sample song and renders the audience, stage and lower-third outputs to PNGs there.
        if let dir = ProcessInfo.processInfo.environment["VC_SONGSNAP"] {
            let text = ChordPro.normalize("""
            [Verse 1]
            G              D
            Amazing grace, how sweet the sound
                   Em        C
            That saved a wretch like me
            G           D
            I once was lost
                  C       G
            But now am found
            """)
            state.present(slides: ChordPro.slides(text, title: "Amazing Grace", split: 22), at: 0)
            // `VC_DECKSLIDE=1` with it renders a designed (welcome) slide, which the stage shows as the audience sees it.
            if ProcessInfo.processInfo.environment["VC_DECKSLIDE"] != nil {
                state.present(slides: [Slide(kind: .title, title: "Welcome", body: "We're glad you're here"), Slide(kind: .text, title: "This week", body: "Prayer night Friday")], at: 0)
            }
            // `VC_COUNTDOWN=1` with it renders a countdown slide (4:59 to go) instead.
            if ProcessInfo.processInfo.environment["VC_COUNTDOWN"] != nil {
                state.present(slides: [Slide(kind: .countdown, title: "Service starts in", until: Date().addingTimeInterval(299))], at: 0)
            }
            let views: [(String, AnyView)] = [
                ("audience", AnyView(OutputCanvas(content: state.live, translation: nil, theme: Theme.presets[0], animated: false))),
                ("lowerthird", AnyView(OutputCanvas(content: state.live, translation: nil, theme: Theme.presets.first { $0.id == "greenkey" }!, animated: false))),
                ("stage", AnyView(ConfidenceView(output: "main").environmentObject(state).frame(width: 1920, height: 1080))),
                ("stageboxes", AnyView(ConfidenceView(output: "main", editBoxes: true).environmentObject(state).frame(width: 1920, height: 1080))),
            ]
            for (name, view) in views {
                let r = ImageRenderer(content: view); r.scale = 0.5
                if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
                    print("songsnap: \(name).png")
                }
            }
            fflush(stdout); NSApp.terminate(nil); return
        }
        // `VC_INDICTEST=1` checks the Telugu speech mapping on recogniser output seen on a real Mac.
        if ProcessInfo.processInfo.environment["VC_INDICTEST"] != nil {
            print(IndicSpeech.selfTest() ? "indic: all pass" : "indic: FAILURES"); fflush(stdout)
            NSApp.terminate(nil); return
        }
        // `VC_PARSE="Psalm 131|John 316"` prints what each line is read as.
        if let lines = ProcessInfo.processInfo.environment["VC_PARSE"] {
            for line in lines.split(separator: "|") {
                print("parse \"\(line)\" →", ReferenceParser.find(in: String(line), translation: state.translation).map(\.label))
            }
            NSApp.terminate(nil); return
        }
        // `VC_VIDEOTEST=<file.mp4>` checks a background video plays and hands frames to NDI.
        if let file = ProcessInfo.processInfo.environment["VC_VIDEOTEST"] {
            guard let name = state.themes.importBackground(URL(fileURLWithPath: file)) else { print("video: import failed"); NSApp.terminate(nil); return }
            for i in 1...4 {
                try? await Task.sleep(for: .milliseconds(700))
                let f = VideoBackgrounds.shared.frame(name)
                print("video frame \(i):", f.map { "\($0.width)x\($0.height)" } ?? "none", "| time", String(format: "%.2f", VideoBackgrounds.shared.clip(name)?.player.currentTime().seconds ?? -1))
            }
            // Show it the way an output window does, scaled down inside a smaller window.
            var theme = Theme.presets[0]; theme.background = .video; theme.videoFile = name; theme.imageDim = 0.2
            let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 800, height: 450), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "VideoTest"
            w.contentView = NSHostingView(rootView: ScaledCanvas(content: .verse(VerseRef(book: 43, chapter: 3, start: 16)), translation: state.translation, theme: theme))
            w.orderFrontRegardless()
            print("video window up"); fflush(stdout)
            try? await Task.sleep(for: .seconds(6))
            try? FileManager.default.removeItem(at: AppPaths.backgroundsDir.appendingPathComponent(name))
            NSApp.terminate(nil); return
        }
        // `VC_PANELTEST=<theme.json>` checks a lower third's artwork: drawn over the key when there are words, gone when there are none,
        // the plain bar when the file is missing. Then shows it in a window called PanelTest for a look.
        if let file = ProcessInfo.processInfo.environment["VC_PANELTEST"] {
            guard let data = FileManager.default.contents(atPath: file), let theme = try? JSONDecoder().decode(Theme.self, from: data),
                  let art = theme.panelFile, let bar = theme.panel else { print("paneltest: no theme with artwork"); NSApp.terminate(nil); return }
            let words = LiveContent.slide(Slide(kind: .lyric, title: "", body: "Open our eyes Lord,\nwe want to see You"))
            func at(_ x: Double, _ y: Double, _ content: LiveContent?, _ theme: Theme) -> [Int] {
                let r = ImageRenderer(content: OutputCanvas(content: content, translation: nil, theme: theme, animated: false))
                guard let cg = r.cgImage, let c = NSBitmapImageRep(cgImage: cg).colorAt(x: Int(x), y: Int(y)) else { return [] }
                return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
            }
            _ = VideoBackgrounds.shared.clip(art)
            try? await Task.sleep(for: .seconds(2))
            var missing = theme; missing.panelFile = "/nowhere.mov"
            var bare = theme; bare.panelFile = nil
            let x = bar.x + bar.w - 200, y = bar.y + bar.h - 12, key = at(x, y, nil, theme)
            let ok = at(4, 4, words, theme) == key && at(x, y, words, theme) != key && at(x, y, words, theme) != at(x, y, words, bare) && at(x, y, words, missing) == at(x, y, words, bare)
            print(ok ? "paneltest: all pass" : "paneltest: FAILURES", "key", key, "art", at(x, y, words, theme), "plain", at(x, y, words, bare)); fflush(stdout)
            let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 960, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "PanelTest"
            w.contentView = NSHostingView(rootView: ScaledCanvas(content: words, translation: nil, theme: theme))
            w.orderFrontRegardless(); print("window", w.windowNumber); fflush(stdout)
            try? await Task.sleep(for: .seconds(8))
            NSApp.terminate(nil); return
        }
        // `VC_REMOTE=<seconds>` switches remote control on and keeps running that long, to test it from outside.
        if let secs = ProcessInfo.processInfo.environment["VC_REMOTE"].flatMap(Double.init) {
            state.settings.remoteControl = true
            print("remote:", state.remote.summary); print("remote key:", state.settings.remoteKey); fflush(stdout)
            try? await Task.sleep(for: .seconds(secs))
            print("live at end:", state.live.map { $0.key } ?? "nil", "| outputsLive:", state.outputsLive, "| mode:", state.settings.verseMode.rawValue, "| theme:", state.outputTheme("main").name)
            state.settings.remoteControl = false
            NSApp.terminate(nil); return
        }
        if ProcessInfo.processInfo.environment["VC_KEYTEST"] != nil {
            try? await Task.sleep(for: .seconds(1.5))
            guard let win = NSApp.windows.first(where: { $0.title == "Anthem" }) else { print("keytest: no window"); NSApp.terminate(nil); return }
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
            state.clear()
            state.goTo(VerseRef(book: 19, chapter: 119, start: 1))
            for (name, chars, code) in [("1", "1", UInt16(18)), ("2", "2", 19), ("l", "l", 37), ("tab", "\t", 48)] {
                let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: win.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
                NSApp.sendEvent(ev)
                try? await Task.sleep(for: .milliseconds(150))
                print("key \(name): selected", state.selStart ?? 0, "| outputsLive", state.outputsLive, "| topic search", state.searchByTopic)
            }
            NSApp.terminate(nil); return
        }
        // VC_WINSIZE=1180x720 sizes the window first; VC_SUGGEST=1 fills Suggestions with three long cards (layout checks).
        if ProcessInfo.processInfo.environment["VC_SUGGEST"] != nil {
            for r in [VerseRef(book: 19, chapter: 34, start: 15), VerseRef(book: 51, chapter: 1, start: 9, end: 10), VerseRef(book: 18, chapter: 28, start: 20)] {
                state.detections.insert(Detection(kind: .paraphrase, ref: r, title: r.label, subtitle: "Paraphrase", score: 0.72), at: 0)
            }
        }
        if let sz = ProcessInfo.processInfo.environment["VC_WINSIZE"]?.split(separator: "x").compactMap({ Double($0) }), sz.count == 2 {
            try? await Task.sleep(for: .seconds(1))
            NSApp.windows.first(where: { $0.title == "Anthem" })?.setContentSize(NSSize(width: sz[0], height: sz[1]))
        }
        try? await Task.sleep(for: .seconds(2.5))
        guard let window = NSApp.windows.first(where: { $0.title == "Anthem" && $0.isVisible }) ?? NSApp.windows.first(where: { $0.isVisible }),
              let view = (window.attachedSheet?.contentView?.superview ?? window.attachedSheet?.contentView) ?? window.contentView?.superview ?? window.contentView else { print("no window"); NSApp.terminate(nil); return }
        // An open popover is its own window and closes when the app activates, so it is captured first, as <path>-popover.png.
        print("windows:", NSApp.windows.map { "\(type(of: $0)) \($0.isVisible)" }); fflush(stdout)
        if let pop = NSApp.windows.first(where: { String(describing: type(of: $0)).contains("Popover") && $0.isVisible }) {
            let p2 = Process(); p2.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p2.arguments = ["-x", "-o", "-l", String(pop.windowNumber), path.replacingOccurrences(of: ".png", with: "-popover.png")]
            try? p2.run(); p2.waitUntilExit()
        }
        // Key window, so toolbar tints and text are not drawn dimmed. VC_LIGHT=1 snapshots the light appearance.
        if ProcessInfo.processInfo.environment["VC_LIGHT"] != nil { NSApp.appearance = NSAppearance(named: .aqua) }
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(1))
        // screencapture renders the real window (vibrancy, glass, sheets); the view cache cannot.
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
        try? shot.run(); shot.waitUntilExit()

        if !FileManager.default.fileExists(atPath: path) {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }
}
