import AppKit
import Foundation

/// Accuracy + latency check for the recognisers, run without a microphone.
///
/// `VC_SUITE=<dir>/suite.txt VC_SUITE_MODE=apple|parakeet|both [VC_SUITE_SPEED=1]`
/// Each line of the file: `file.wav|expected|speech seconds|phrase`, where expected is a verse label
/// ("Proverbs 29:13"), `tr:<id>` for a translation switch, or `none`.
/// Every file is played through the live audio path at real time; the run reports whether the expected
/// result reached the screen, how long after the speech ended, and what (if anything) was shown wrongly first.
@MainActor
enum SuiteRunner {
    struct Case { let file: URL; let expected: String; let speech: Double; let phrase: String }

    /// `VC_SERMON=<wav> [VC_SUITE_MODE=apple|parakeet|both] [VC_SUITE_LOCALE=te-IN] [VC_SUITE_SPEED=4]`: plays a whole
    /// sermon through the live path and prints "shown\t<audio seconds>\t<ref>" for each verse put on screen (score with
    /// tools/asr-lab/score.py), then "heard\t<text>" with what the recogniser wrote. The app's clock runs on audio time.
    static func sermon(state: AppState) async {
        guard let path = ProcessInfo.processInfo.environment["VC_SERMON"] else { return }
        let env = ProcessInfo.processInfo.environment
        let mode = EngineMode.allCases.first { $0.rawValue.lowercased() == env["VC_SUITE_MODE"]?.lowercased() } ?? .apple
        let speed = Double(env["VC_SUITE_SPEED"] ?? "") ?? 4
        while state.translations.isEmpty || state.index == nil { try? await Task.sleep(for: .milliseconds(200)) }
        state.settings.verseMode = .auto
        state.settings.meaningSuggestions = false
        state.settings.speech.engine = mode
        if let loc = env["VC_SUITE_LOCALE"] { state.settings.speech.localeID = loc }
        state.speech.settings = state.settings.speech
        await state.speech.prepareModel()
        for _ in 0..<150 where state.teluguIndex == nil { try? await Task.sleep(for: .milliseconds(200)) }
        state.resetForTest()
        let start = Date()
        // Audio time = how much of the file has gone through the pipe (wall time × speed drifts when decoding lags).
        func audio() -> Double { state.speech.audioClock }
        state.clock = { start.addingTimeInterval(audio()) }
        print("sermon: \(path) mode \(mode.rawValue) speed \(speed)x"); fflush(stdout)
        var last: String?
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                if let now = state.live.map(\.key), now != last, case .verse(let r)? = state.live {
                    print("shown\t\(Int(audio()))\t\(r.label)"); fflush(stdout); last = now
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        do { try await state.speech.transcribeThroughPipe(file: URL(fileURLWithPath: path), mode: mode, speed: speed) }
        catch { print("sermon ERROR: \(error)") }
        try? await Task.sleep(for: .seconds(3))
        watcher.cancel()
        print("heard\t" + state.speech.committed.replacingOccurrences(of: "\n", with: " "))
        print("sermon done in \(Int(Date().timeIntervalSince(start)))s"); fflush(stdout)
        NSApp.terminate(nil)
    }

    static func run(state: AppState) async {
        guard let path = ProcessInfo.processInfo.environment["VC_SUITE"] else { return }
        let mode = EngineMode.allCases.first { $0.rawValue.lowercased() == ProcessInfo.processInfo.environment["VC_SUITE_MODE"]?.lowercased() } ?? .apple
        let speed = Double(ProcessInfo.processInfo.environment["VC_SUITE_SPEED"] ?? "") ?? 1
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { print("suite: cannot read \(path)"); NSApp.terminate(nil); return }
        let cases: [Case] = text.split(separator: "\n").compactMap { line in
            let p = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 4, let s = Double(p[2]) else { return nil }
            return Case(file: dir.appendingPathComponent(p[0]), expected: p[1], speech: s, phrase: p[3])
        }

        while state.translations.isEmpty || state.index == nil || state.quotes == nil { try? await Task.sleep(for: .milliseconds(200)) }
        state.settings.verseMode = .auto
        state.settings.meaningSuggestions = true
        state.settings.autoQuotes = true
        state.settings.speech.engine = mode
        if let loc = ProcessInfo.processInfo.environment["VC_SUITE_LOCALE"] { state.settings.speech.localeID = loc }   // e.g. en-IN
        state.speech.settings = state.settings.speech
        await state.speech.prepareModel()      // the app does this at launch; without it case 1 measures model loading

        print("suite: \(cases.count) cases, mode \(mode.rawValue), speed \(speed)x")
        var hits = 0, wrongFirst = 0, wrongAfter = 0, latencies: [Double] = []
        for c in cases {
            state.resetForTest()
            state.selectedID = "NKJV"
            let want = c.expected.hasPrefix("tr:") ? String(c.expected.dropFirst(3)) : "v-" + c.expected
            let start = Date()
            let speechEnds = start.addingTimeInterval(c.speech / speed)
            var firstCorrect: Date?
            var shownBefore: [String] = []
            var shownAfter: [String] = []      // what replaced the right verse: a flicker the audience saw
            let watcher = Task { @MainActor in
                while !Task.isCancelled {
                    let now: String? = c.expected.hasPrefix("tr:")
                        ? (state.selectedID == "NKJV" ? nil : state.selectedID)
                        : state.live.map(\.key)
                    if let now {
                        if now == want { if firstCorrect == nil { firstCorrect = Date() } }
                        else if firstCorrect == nil { if shownBefore.last != now { shownBefore.append(now) } }
                        else if shownAfter.last != now { shownAfter.append(now) }
                    }
                    try? await Task.sleep(for: .milliseconds(15))
                }
            }
            do { try await state.speech.transcribeThroughPipe(file: c.file, mode: mode, speed: speed) }
            catch { print("  ERROR \(c.file.lastPathComponent): \(error)") }
            try? await Task.sleep(for: .milliseconds(1500))
            watcher.cancel()
            let heard = state.speech.committed.isEmpty ? state.speech.volatile : state.speech.committed
            let pk = (state.speech.pkCommitted + " " + state.speech.pkTail).trimmingCharacters(in: .whitespaces)
            let got = c.expected.hasPrefix("tr:") ? state.selectedID : (state.live.map(\.key) ?? "nothing")
            // "none": a sentence that must not put anything on screen.
            let hit = c.expected == "none" ? shownBefore.isEmpty && state.live == nil : firstCorrect != nil
            if hit { hits += 1; if let f = firstCorrect { latencies.append(f.timeIntervalSince(speechEnds)) } }
            if !shownBefore.isEmpty, c.expected != "none" { wrongFirst += 1 }
            if !shownAfter.isEmpty { wrongAfter += 1 }
            let lat = firstCorrect.map { String(format: "%+5.2fs", $0.timeIntervalSince(speechEnds)) } ?? "   -  "
            print("\(hit ? "✓" : "✗") \(lat)  \(c.expected.padding(toLength: 18, withPad: " ", startingAt: 0)) got: \(got)" +
                  (shownBefore.isEmpty ? "" : "  wrong first: \(shownBefore.joined(separator: " → "))") +
                  (shownAfter.isEmpty ? "" : "  then replaced by: \(shownAfter.joined(separator: " → "))") +
                  "\n      heard: \"\(heard)\"" + (mode == .apple ? "" : "  parakeet: \"\(pk)\""))
            fflush(stdout)
        }
        latencies.sort()
        let med = latencies.isEmpty ? 0 : latencies[latencies.count / 2]
        let p90 = latencies.isEmpty ? 0 : latencies[min(latencies.count - 1, Int(Double(latencies.count) * 0.9))]
        print(String(format: "SUMMARY mode=%@: %d/%d correct, %d showed something wrong first, %d replaced the right verse, latency after speech ended: median %.2fs p90 %.2fs",
                     mode.rawValue, hits, cases.count, wrongFirst, wrongAfter, med, p90))
        NSApp.terminate(nil)
    }
}
