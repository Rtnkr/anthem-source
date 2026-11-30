import AppKit
import AVFoundation
import AudioToolbox
import Speech

/// Thread-safe bridge between the audio tap and the main actor: mono mix-down, gain, level metering,
/// format conversion for each recogniser, and the audio clock that timestamps everything.
final class AudioPipe: @unchecked Sendable {
    private let lock = NSLock()
    private var converter: AVAudioConverter?            // → Apple's analyzer format
    private var target: AVAudioFormat?
    private var feed: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var pkConverter: AVAudioConverter?          // → 16 kHz mono Float32 for Parakeet
    private let pkFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var sink: (@Sendable ([Float]) -> Void)?
    private var gain: Float = 1
    private var smoothed: Float = 0
    private var secondsFed = 0.0
    private var lastSignalAt = Date()                    // last time the mic delivered any sound (even room noise)

    var onLevel: (@Sendable (Float) -> Void)?
    var onDiag: (@Sendable (String) -> Void)?
    private var inCount = 0, outCount = 0, errCount = 0, lastDiag = Date()
    private var convRMS: Float = 0

    /// Seconds of audio received since `configure` — the clock both recognisers' events are timed against.
    var clock: Double { lock.lock(); defer { lock.unlock() }; return secondsFed }

    func configure(target: AVAudioFormat?, feed: (@Sendable (AVAudioPCMBuffer) -> Void)?, gainDB: Double) {
        lock.lock()
        self.target = target
        self.feed = feed
        converter = nil
        pkConverter = nil
        gain = Float(pow(10, gainDB / 20))
        secondsFed = 0
        lastSignalAt = Date()
        lock.unlock()
    }

    /// Seconds since the mic last delivered any sound. A live mic always has room noise, so a long stretch of
    /// exact silence (or no buffers at all) means the input has stalled.
    var secondsSinceSignal: Double { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(lastSignalAt) }

    func setSink(_ f: (@Sendable ([Float]) -> Void)?) { lock.lock(); sink = f; lock.unlock() }
    func setGain(db: Double) { lock.lock(); gain = Float(pow(10, db / 20)); lock.unlock() }

    /// Mixes any channel layout (some inputs expose 9+ channels) down to mono. AVAudioConverter can't do this
    /// reliably for unusual layouts and produces silence, so we pick the channels that carry signal and average them.
    private func downmix(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let ch = buffer.floatChannelData else { return nil }
        let n = Int(buffer.frameLength), count = Int(buffer.format.channelCount)
        if count == 1 { return buffer }
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: buffer.frameCapacity), let dst = out.floatChannelData?[0] else { return nil }
        out.frameLength = buffer.frameLength
        var energy = [Float](repeating: 0, count: count)
        for c in 0..<count { var e: Float = 0; for i in 0..<n { e += ch[c][i] * ch[c][i] }; energy[c] = e }
        let peak = energy.max() ?? 0
        let active = (0..<count).filter { peak > 0 && energy[$0] >= peak * 0.0625 }      // within ~12 dB of the loudest
        let use = active.isEmpty ? [0] : active
        let scale = 1 / Float(use.count)
        for i in 0..<n { var v: Float = 0; for c in use { v += ch[c][i] }; dst[i] = v * scale }
        return out
    }

    private func convert(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter, to target: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }

    func handle(_ input: AVAudioPCMBuffer) {
        guard let buffer = downmix(input) else { return }
        lock.lock()
        let gain = self.gain
        secondsFed += Double(input.frameLength) / input.format.sampleRate
        lock.unlock()

        // Gain + RMS level.
        if let ch = buffer.floatChannelData {
            let n = Int(buffer.frameLength)
            var sum: Float = 0
            let p = ch[0]
            for i in 0..<n {
                p[i] = max(-1, min(1, p[i] * gain))
                sum += p[i] * p[i]
            }
            let rms = n > 0 ? (sum / Float(n)).squareRoot() : 0
            if rms > 0.000_01 { lock.lock(); lastSignalAt = Date(); lock.unlock() }
            let db = 20 * log10(max(rms, 0.000_01))
            let level = max(0, min(1, (db + 60) / 60))
            smoothed = max(level, smoothed * 0.85)
            onLevel?(smoothed)
        }

        // Parakeet branch: 16 kHz mono floats.
        lock.lock()
        let sink = self.sink
        if sink != nil, pkConverter == nil || pkConverter?.inputFormat != buffer.format {
            pkConverter = AVAudioConverter(from: buffer.format, to: pkFormat)
        }
        let pkConv = self.pkConverter
        lock.unlock()
        if let sink, let pkConv, let out = convert(buffer, using: pkConv, to: pkFormat), let data = out.floatChannelData {
            sink(Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))))
        }

        // Apple branch.
        inCount += 1
        lock.lock()
        guard let target, let feed else { lock.unlock(); return }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        let appleConv = self.converter
        lock.unlock()
        guard let appleConv else { return }

        if let out = convert(buffer, using: appleConv, to: target) {
            feed(out)
            outCount += 1
            if let ch = out.floatChannelData {
                var sum: Float = 0
                let n = Int(out.frameLength)
                for i in 0..<n { sum += ch[0][i] * ch[0][i] }
                convRMS = n > 0 ? (sum / Float(n)).squareRoot() : 0
            } else if let ch = out.int16ChannelData {
                var sum: Float = 0
                let n = Int(out.frameLength)
                for i in 0..<n { let v = Float(ch[0][i]) / 32768; sum += v * v }
                convRMS = n > 0 ? (sum / Float(n)).squareRoot() : 0
            }
        } else { errCount += 1 }
        if Date().timeIntervalSince(lastDiag) > 3 {
            lastDiag = Date()
            onDiag?("audio: in \(inCount) buffers (\(Int(input.format.sampleRate)) Hz, \(input.format.channelCount) ch) → out \(outCount) (\(Int(target.sampleRate)) Hz, \(target.commonFormat.rawValue)), dropped \(errCount), converted rms \(String(format: "%.4f", convRMS))")
        }
    }
}

enum EngineMode: String, Codable, CaseIterable, Identifiable {
    case apple = "Apple", parakeet = "Parakeet", both = "Both"
    var id: String { rawValue }
}

struct SpeechSettings: Codable, Equatable {
    var deviceUID: String?
    var gainDB = 0.0
    var noiseCancellation = false
    var localeID = SpeechSettings.defaultLocale()
    /// The speaker's language is one Anthem reads through its own word lists (Telugu), not as English.
    var speaksIndian: Bool { IndicSpeech.lexicon(for: localeID) != nil }
    var engine = EngineMode.parakeet

    init() {}

    // Tolerant decoding: settings saved by older versions simply keep their defaults for new fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        deviceUID = try c.decodeIfPresent(String.self, forKey: .deviceUID)
        gainDB = try c.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0
        noiseCancellation = try c.decodeIfPresent(Bool.self, forKey: .noiseCancellation) ?? false
        localeID = try c.decodeIfPresent(String.self, forKey: .localeID) ?? SpeechSettings.defaultLocale()
        engine = try c.decodeIfPresent(EngineMode.self, forKey: .engine) ?? .parakeet
    }
    private enum Keys: String, CodingKey { case deviceUID, gainDB, noiseCancellation, localeID, engine }

    /// English variant matching the Mac's region (en-IN, en-GB, …) so accents are handled by the right model.
    static func defaultLocale() -> String {
        let l = Locale.current
        if l.language.languageCode?.identifier == "en", let region = l.region?.identifier,
           ["IN", "GB", "AU", "CA", "NZ", "ZA", "IE", "SG", "US"].contains(region) { return "en-\(region)" }
        return "en-US"
    }
}

/// Live transcription from one microphone feeding Apple's on-device recogniser, NVIDIA Parakeet, or both.
/// The mic level changes many times a second. It lives in its own object so only the meter views redraw,
/// instead of every view that watches the speech engine (and the app state that forwards it).
@MainActor
final class AudioLevel: ObservableObject {
    @Published var value: Float = 0
}

@MainActor
final class SpeechEngine: ObservableObject {
    let meter = AudioLevel()
    var level: Float { meter.value }
    @Published var isListening = false
    @Published var status = "Idle"
    @Published var problem: String?
    @Published var committed = ""         // Apple: finished phrases
    @Published var volatile = ""          // Apple: phrase still being recognised
    @Published var pkCommitted = ""       // Parakeet: settled words
    @Published var pkTail = ""            // Parakeet: words still subject to change
    @Published var meterRunning = false
    /// Listen was clicked and the recogniser is still getting ready / is shutting down. Clicks in between never start a second session.
    @Published var isStarting = false
    @Published var isStopping = false
    private var cancelStart = false
    private var watchdog: Task<Void, Never>?
    private var recoveries: [Date] = []

    /// Fires when a listening session (or a recovery restart) begins, with the audio clock back at 0.
    var onSessionStart: (() -> Void)?
    /// Apple: fires on every recognition update with the current phrase (volatile or final).
    var onUpdate: ((_ text: String, _ isFinal: Bool) -> Void)?
    /// Parakeet: fires after every decode with the words in the rolling window (times in audio-clock seconds).
    var onParakeetWindow: ((_ words: [ParakeetEngine.Word], _ windowEnd: Double) -> Void)?
    var settings = SpeechSettings()
    /// Words the recogniser should favour: book and translation names it otherwise mangles ("Proverbs" → "Proms").
    var vocabulary: [String] = []
    let pk = ParakeetEngine()
    /// Telugu on this Mac (IndicConformer), when Telugu is the language and the model is installed.
    let te = TeluguListener()
    var onTelugu: (([TeluguListener.Word]) -> Void)?
    var onTeluguPause: (() -> Void)?
    var teluguOn: Bool { settings.speaksIndian && TeluguASR.available }
    /// The Telugu model is listening now (Parakeet then reads only English).
    var teluguListening: Bool { sinkTE }

    private var engine = AVAudioEngine()
    private let pipe = AudioPipe()
    private var resultsTask: Task<Void, Never>?
    /// Ends Apple's recogniser (SpeechAnalyzer or the older SFSpeechRecognizer) after its last audio.
    private var appleFinish: (() async -> Void)?
    private var meterTimer: Task<Void, Never>?
    private var pkCommittedUntil = -1.0
    private var activeMode = EngineMode.apple
    private var pkObserver: Any?
    private var lastPKLog = Date.distantPast

    init() {
        pipe.onLevel = { [weak self] level in Task { @MainActor in self?.meter.value = level } }
        pipe.onDiag = { [weak self] line in Task { @MainActor in self?.log(line) } }
        pkObserver = pk.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        // The mic changed under us (device switched, Bluetooth, sample rate) or the Mac woke from sleep: rebuild it.
        let nc = NotificationCenter.default
        configObserver = nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recoverMic("audio configuration changed") }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recoverMic("Mac woke from sleep") }
        }
    }
    private var configObserver: Any?
    private var wakeObserver: Any?

    /// Rebuilds the microphone while keeping the recognisers and the transcript running. Used by the watchdog and by
    /// system notifications. Gives up (with a visible message) if it keeps failing, so it can never loop forever.
    private func recoverMic(_ why: String) {
        guard isListening || meterRunning else { return }
        recoveries = recoveries.filter { Date().timeIntervalSince($0) < 60 }
        guard recoveries.count < 4 else {
            problem = "The microphone keeps stopping. Check the input in Settings → Audio, then press Listen again."
            return
        }
        recoveries.append(Date())
        log("mic recovery: \(why)")
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        do { try startEngine() } catch { problem = "The microphone couldn't restart. \(error.localizedDescription)"; log("mic recovery failed: \(error)") }
    }

    /// While listening, a mic that goes quiet for good (no sound at all for 4 s) is rebuilt; if it still delivers
    /// nothing, say so instead of showing a calm "Listening".
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            var warned = false, quiet = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.isListening else { return }
                if self.pipe.secondsSinceSignal > 4 {
                    // Already warned: try the microphone again every 20 s or so, in case it was plugged back in.
                    if warned { quiet += 1; if quiet % 10 != 0 { continue } }
                    self.recoverMic("no sound for 4 s")
                    try? await Task.sleep(for: .seconds(2.5))
                    if self.isListening, self.pipe.secondsSinceSignal > 2.5 {
                        self.problem = "Anthem can't hear the microphone. Check the input device in Settings → Audio."
                        warned = true
                    }
                } else if warned || self.problem?.hasPrefix("Anthem can't hear") == true {
                    warned = false
                    if self.problem?.hasPrefix("Anthem can't hear") == true { self.problem = nil }
                }
            }
        }
    }

    /// Seconds of audio heard since listening started. Both engines time their events against this clock.
    var audioClock: Double { testClock?() ?? pipe.clock }
    /// Lets tests that replay text (no audio) supply a clock.
    var testClock: (() -> Double)?

    /// The live transcript as shown on screen.
    var displayText: String {
        // The screen shows the latest few thousand characters; the full transcript is kept for the saved sermon.
        if activeMode == .parakeet && !sinkTE { return String((pkCommitted + " " + pkTail).trimmingCharacters(in: .whitespaces).suffix(6000)) }
        return String((committed + " " + volatile).trimmingCharacters(in: .whitespaces).suffix(6000))
    }

    /// The most accurate transcript available (Parakeet's when it is running) — used for saved sermons and notes.
    var bestTranscript: String {
        // Telugu sermons: the Telugu model's words, not Parakeet's English spelling of them.
        if sinkTE, !committed.isEmpty { return (committed + " " + volatile).trimmingCharacters(in: .whitespaces) }
        let pkText = (pkCommitted + " " + pkTail).trimmingCharacters(in: .whitespaces)
        if activeMode != .apple, !pkText.isEmpty { return pkText }
        return (committed + " " + volatile).trimmingCharacters(in: .whitespaces)
    }

    func reset(with text: String) {
        committed = text; volatile = ""
        pkCommitted = text; pkTail = ""; pkCommittedUntil = -1
    }

    func log(_ s: String) { Log.write(s) }

    // MARK: Permission

    private func ensureMicAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return true }
            problem = "Microphone access was declined. Turn it on in System Settings → Privacy & Security → Microphone."
            return false
        default:
            problem = "Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone."
            return false
        }
    }

    // MARK: Input plumbing

    /// Starts the microphone. A fresh AVAudioEngine is built for every attempt (a reused engine can fail to
    /// re-initialise after its input configuration changes), and if the chosen combination of microphone and noise
    /// cancellation won't start, we fall back step by step and say what was dropped.
    private func startEngine() throws {
        let wantDevice = settings.deviceUID.flatMap { uid in AudioDevices.inputs().first { $0.uid == uid } }
        // Voice processing ("noise cancellation") is never used: macOS lowers every other app's volume while it runs
        // and it can hand back a stalled or silent input. The setting is kept only so old saved settings still decode.
        var plans: [(voiceProcessing: Bool, device: AudioInput?, note: String)] = [(false, wantDevice, "")]
        if wantDevice != nil { plans.append((false, nil, "with the default microphone")) }
        var lastError: Error?
        for (n, plan) in plans.enumerated() {
            engine.stop()
            engine = AVAudioEngine()
            do {
                if plan.voiceProcessing { try engine.inputNode.setVoiceProcessingEnabled(true) }
                if let device = plan.device, let unit = engine.inputNode.audioUnit {
                    var id = device.id
                    AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
                }
                let format = engine.inputNode.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    throw NSError(domain: "Anthem", code: 1, userInfo: [NSLocalizedDescriptionKey: "The selected microphone isn't providing audio."])
                }
                let pipe = self.pipe
                engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in pipe.handle(buffer) }
                engine.prepare()
                try engine.start()
                if n > 0 {
                    problem = "Your microphone settings couldn't start. Running \(plan.note)."
                    log("audio fallback: \(plan.note) (first error: \(String(describing: lastError)))")
                }
                log("audio engine started: vp=\(plan.voiceProcessing) device=\(plan.device?.name ?? "default") format=\(format)")
                return
            } catch {
                lastError = error
                log("audio start attempt \(n + 1) failed (vp=\(plan.voiceProcessing), device=\(plan.device?.name ?? "default")): \(error)")
            }
        }
        throw lastError ?? NSError(domain: "Anthem", code: 2, userInfo: [NSLocalizedDescriptionKey: "The microphone could not be started."])
    }

    private func stopEngine() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        pipe.configure(target: nil, feed: nil, gainDB: settings.gainDB)
        pipe.setSink(nil)
        meter.value = 0
    }

    func setGain(_ db: Double) { settings.gainDB = db; pipe.setGain(db: db) }

    // MARK: Microphone test

    func startMeter() async {
        guard !isListening, !isStarting, !meterRunning, await ensureMicAccess() else { return }
        problem = nil
        pipe.configure(target: nil, feed: nil, gainDB: settings.gainDB)
        do { try startEngine(); meterRunning = true } catch { problem = error.localizedDescription; return }
        meterTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.stopMeter()
        }
    }

    func stopMeter() {
        meterTimer?.cancel()
        guard meterRunning else { return }
        meterRunning = false
        stopEngine()
    }

    // MARK: Apple transcription

    /// Fetches the speech model at launch, so the first Listen (often mid-service, on a new Mac) doesn't wait for a download.
    func prepareModel() async {
        if #available(macOS 26, *) {
            do { _ = try await makeTranscriber(); if status == "Downloading speech model…" { status = "Idle" } }
        catch { log("speech model download failed: \(error.localizedDescription)"); if !isListening { status = "Speech model download failed. Check your internet connection." } }
        }
        // Parakeet (~450 MB the first time) too, so the first Listen of a service starts at once.
        guard settings.engine != .apple else { return }
        do { try await pk.load(); log(String(format: "parakeet ready (warm-up decode %.0f ms)", pk.warmupMs)) }
        catch { log("parakeet preload failed: \(error)") }
    }

    @available(macOS 26, *)
    private func makeTranscriber() async throws -> SpeechTranscriber {
        let locale = Locale(identifier: settings.localeID)
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            status = "Downloading speech model…"
            try await request.downloadAndInstall()
        }
        return transcriber
    }

    @available(macOS 26, *)
    private func makeContext() -> AnalysisContext {
        let c = AnalysisContext()
        c.contextualStrings[.general] = vocabulary
        return c
    }

    /// Book names (with "First/Second/Third" as they are spoken), translation names, and the words around a reference.
    static func vocabulary(translationIDs: [String]) -> [String] {
        var words: [String] = []
        for e in Canon.data {
            if let first = e.name.first, first.isNumber {
                let rest = e.name.dropFirst(2)
                let spoken = ["First", "Second", "Third"][Int(String(first))! - 1]
                words.append("\(spoken) \(rest)"); words.append(e.name)
            } else { words.append(e.name) }
        }
        words += ["Psalm", "chapter", "verse", "verses"]
        // Voice commands: without these the recogniser hears "next verse" as everyday English ("next to us", "next was").
        words += ["next verse", "previous verse", "last verse", "next chapter", "previous chapter", "clear screen", "black screen",
                  "next slide", "previous slide", "put this in", "read it in", "switch to", "show it in"]
        let full: [String: String] = [
            "KJV": "King James Version", "NKJV": "New King James Version", "NIV": "New International Version",
            "NIRV": "New International Reader's Version", "ESV": "English Standard Version", "NASB": "New American Standard Bible",
            "NLT": "New Living Translation", "AMP": "Amplified Bible", "MSG": "The Message", "TELUGU": "Telugu", "TEL ERV": "Telugu",
        ]
        for id in translationIDs {
            words.append(id); if let f = full[id] { words.append(f) }
            // Acronyms are spoken letter by letter: "N L T".
            if id.count <= 5, id.allSatisfy(\.isLetter) { words.append(id.map(String.init).joined(separator: " ")) }
        }
        return Array(Set(words)).sorted()
    }

    /// Starts Apple's recogniser: SpeechAnalyzer on macOS 26, the older SFSpeechRecognizer before that.
    /// Returns the audio format it wants, where converted audio goes, and how to finish it.
    private func startApple() async throws -> (format: AVAudioFormat?, feed: @Sendable (AVAudioPCMBuffer) -> Void, finish: () async -> Void) {
        // VC_LEGACY=1 tries the pre-macOS 26 path on a newer Mac.
        if #available(macOS 26, *), ProcessInfo.processInfo.environment["VC_LEGACY"] == nil {
            let transcriber = try await makeTranscriber()
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw NSError(domain: "Anthem", code: 3, userInfo: [NSLocalizedDescriptionKey: "Apple's recogniser has no audio format for this language."])
            }
            let (stream, c) = AsyncStream.makeStream(of: AnalyzerInput.self)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            try await analyzer.setContext(makeContext())
            consume(transcriber)
            try await analyzer.start(inputSequence: stream)
            return (format, { c.yield(AnalyzerInput(buffer: $0)) }, { c.finish(); try? await analyzer.finalizeAndFinishThroughEndOfInput() })
        }
        let legacy = try await LegacyAppleSpeech(localeID: settings.localeID, vocabulary: vocabulary)
        legacy.onPhrase = { [weak self] text, isFinal in self?.appleResult(text, isFinal) }
        legacy.onProblem = { [weak self] p in self?.problem = p; self?.log(p) }
        legacy.start()
        return (LegacyAppleSpeech.format, legacy.feed, { await legacy.stop() })
    }

    private func appleResult(_ text: String, _ isFinal: Bool) {
        if isFinal {
            if !text.isEmpty { committed += (committed.isEmpty ? "" : " ") + text }
            volatile = ""
        } else {
            volatile = text
        }
        log((isFinal ? "final: " : "partial: ") + text)
        onUpdate?(text, isFinal)
    }

    @available(macOS 26, *)
    private func consume(_ transcriber: SpeechTranscriber) {
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    self.appleResult(String(result.text.characters).trimmingCharacters(in: .whitespaces), result.isFinal)
                }
            } catch {
                self?.log("results error: \(error)")
                self?.recoverApple(error)
            }
        }
    }

    /// Apple's analyzer ended with an error: restart the whole listen session once or twice rather than carrying on deaf.
    private func recoverApple(_ error: Error) {
        guard isListening, !isStarting, !isStopping else { return }
        recoveries = recoveries.filter { Date().timeIntervalSince($0) < 60 }
        guard recoveries.count < 4 else {
            problem = "Transcription stopped. \(error.localizedDescription) Press Listen to try again."
            // Apple was the only recogniser: say so plainly instead of showing "Listening" while deaf.
            if activeMode == .apple { Task { await stop(byUser: false) } }
            return
        }
        recoveries.append(Date())
        let stops = userStops
        Task {
            await stop(byUser: false)
            guard userStops == stops else { return }     // the operator pressed Stop meanwhile
            await start()
        }
    }

    /// A recogniser reports it has stopped (or started again) understanding speech.
    private func health(_ message: String?) {
        if let message { problem = message; log(message) }
        else if problem?.contains("stopped understanding speech") == true { problem = nil }
    }

    // MARK: Parakeet transcription

    private func startParakeet() {
        pk.onWindow = { [weak self] words, end in self?.handleParakeet(words, end) }
        pk.onHealth = { [weak self] message in self?.health(message) }
        pk.remoteURL = nil
        pk.start()
        connectSink()
    }

    /// Telugu speech goes to the on-device Telugu model; Parakeet keeps listening for references given in English.
    private func startTelugu() {
        te.onWords = { [weak self] words in
            guard let self else { return }
            let text = words.map(\.text).joined(separator: " ")
            committed += (committed.isEmpty ? "" : " ") + text
            volatile = ""
            log(String(format: "telugu (decode %.0f ms): ", te.decodeMs) + text)
            onTelugu?(words)
        }
        te.onPause = { [weak self] in self?.onTeluguPause?() }
        te.onHealth = { [weak self] message in self?.health(message) }
        te.start()
        connectSink()
    }

    private var sinkPK = false, sinkTE = false
    private func connectSink() {
        let pkOn = sinkPK, teOn = sinkTE
        pipe.setSink { [pk, te] samples in
            if pkOn { pk.feed(samples) }
            if teOn { te.feed(samples) }
        }
    }

    private func handleParakeet(_ words: [ParakeetEngine.Word], _ windowEnd: Double) {
        // Words older than ~3.5 s are settled enough to move into the transcript.
        let cut = windowEnd - 3.5
        var settled = words.filter { $0.time > pkCommittedUntil + 0.1 && $0.time < cut }
        // Word times shift a little between decodes, so also drop any run that repeats the end of what's already committed.
        let recent = pkCommitted.suffix(400).split(separator: " ").suffix(12).map(String.init)     // only the end: the transcript grows all sermon
        var overlap = min(recent.count, settled.count)
        while overlap > 0 {
            if Array(recent.suffix(overlap)) == settled.prefix(overlap).map(\.text) { break }
            overlap -= 1
        }
        settled.removeFirst(overlap)
        if let last = settled.last {
            pkCommitted += (pkCommitted.isEmpty ? "" : " ") + settled.map(\.text).joined(separator: " ")
            pkCommittedUntil = max(pkCommittedUntil, last.time)
        }
        pkTail = words.filter { $0.time > pkCommittedUntil + 0.1 }.map(\.text).joined(separator: " ")
        if Date().timeIntervalSince(lastPKLog) > 3, !pkTail.isEmpty { lastPKLog = Date(); log(String(format: "parakeet (decode %.0f ms): ", pk.decodeMs) + pkTail) }
        onParakeetWindow?(words, windowEnd)
    }

    // MARK: Start / stop

    func start() async {
        guard !isListening, !isStarting, !isStopping else { return }
        isStarting = true; cancelStart = false
        defer { isStarting = false; cancelStart = false }
        stopMeter()
        problem = nil
        guard await ensureMicAccess() else { return }

        // In an Indian language Apple's recogniser always runs (it hears Telugu; Parakeet hears only English), with
        // Parakeet beside it unless switched off, for the references preachers give in English.
        // Telugu with the on-device model: Apple's Telugu (about 10% of references on real sermons) stays off.
        var useTE = teluguOn
        if useTE {
            status = "Loading the Telugu model…"
            do { try await te.load() }
            catch { problem = "The Telugu model couldn't load. \(error.localizedDescription)"; log("telugu load failed: \(error)"); useTE = false }
        }
        // The Telugu model replaces Apple for Telugu; both feeding the reference reader at once made them interfere.
        var useApple = useTE ? false : (settings.engine != .parakeet || settings.speaksIndian)
        var usePK = settings.engine != .apple
        if usePK {
            status = "Loading Parakeet…"
            do { try await pk.load() }
            catch {
                problem = "Parakeet is unavailable. Using Apple instead. \(error.localizedDescription)"
                log("parakeet load failed: \(error)")
                usePK = false; useApple = true
            }
        }
        activeMode = usePK ? (useApple ? .both : .parakeet) : .apple
        if cancelStart { status = "Idle"; return }

        do {
            status = "Preparing…"
            var apple: (format: AVAudioFormat?, feed: @Sendable (AVAudioPCMBuffer) -> Void, finish: () async -> Void)?
            if useApple {
                do { apple = try await startApple() }
                catch where usePK {
                    // e.g. a language Apple can't do on-device before macOS 26: Parakeet still hears references in English.
                    problem = "Apple's recogniser isn't available (\(error.localizedDescription)) — listening with Parakeet only."
                    log("apple start failed: \(error)")
                    activeMode = .parakeet
                }
                appleFinish = apple?.finish
            }
            pipe.configure(target: apple?.format, feed: apple?.feed, gainDB: settings.gainDB)
            // The audio clock starts again at 0, so Parakeet's "settled up to" mark must too, or every word of a restarted
            // session (after a recovery) would be taken as already settled and the transcript would freeze.
            pkCommittedUntil = -1
            onSessionStart?()
            if cancelStart { await teardown(); status = "Idle"; return }
            sinkPK = usePK; sinkTE = useTE
            if usePK { startParakeet() }
            if useTE { startTelugu() }
            try startEngine()
            // Listening must never be slowed by App Nap (Anthem behind other windows, or launched without one).
            napGuard = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Listening for scripture")
            isListening = true
            startWatchdog()
            status = "Listening (\(activeMode == .both ? "Apple + Parakeet" : activeMode.rawValue))"
            log("listening started (\(settings.localeID)) mode=\(activeMode.rawValue) device=\(settings.deviceUID ?? "default") input=\(engine.inputNode.outputFormat(forBus: 0))")
        } catch {
            problem = "Couldn't start listening. \(error.localizedDescription)"
            log("start error: \(error)")
            await teardown()
        }
    }

    /// Counts the operator's Stop clicks, so a recovery restart that was already under way never starts listening again
    /// after the operator asked it to stop.
    private var userStops = 0

    func stop(byUser: Bool = true) async {
        if byUser { userStops += 1 }
        // Stop while still starting: ask the start to give up at its next checkpoint instead of racing it.
        if isStarting { cancelStart = true; status = "Cancelling…"; return }
        guard isListening, !isStopping else { return }
        isStopping = true
        defer { isStopping = false }
        isListening = false
        status = "Finishing…"
        await teardown()
        status = "Idle"
    }

    private var napGuard: NSObjectProtocol?

    private func teardown() async {
        watchdog?.cancel(); watchdog = nil
        if let g = napGuard { ProcessInfo.processInfo.endActivity(g); napGuard = nil }
        pk.stop()
        te.stop()
        stopEngine()
        await appleFinish?()
        appleFinish = nil
        resultsTask?.cancel()
        resultsTask = nil
        isListening = false
    }

    // MARK: Testing without a microphone

    /// Feeds a file through the live path (tap-style buffers → converters → recognisers) at `speed`× real time.
    func transcribeThroughPipe(file url: URL, mode: EngineMode = .apple, speed: Double = 8) async throws {
        var useTE = teluguOn
        if useTE { useTE = (try? await te.load()) != nil }
        let useApple = useTE ? false : (mode != .parakeet || settings.speaksIndian), usePK = mode != .apple
        activeMode = usePK ? (useApple ? .both : .parakeet) : .apple
        let apple = useApple ? try await startApple() : nil
        pipe.configure(target: apple?.format, feed: apple?.feed, gainDB: settings.gainDB)
        sinkPK = usePK; sinkTE = useTE
        if usePK { try await pk.load(); startParakeet() }
        if useTE { startTelugu() }
        let guardNap = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Test run")
        defer { ProcessInfo.processInfo.endActivity(guardNap) }
        let file = try AVAudioFile(forReading: url)
        let proc = file.processingFormat
        let frames: AVAudioFrameCount = 4096
        while file.framePosition < file.length {
            guard let buf = AVAudioPCMBuffer(pcmFormat: proc, frameCapacity: frames) else { break }
            try file.read(into: buf, frameCount: frames)
            if buf.frameLength == 0 { break }
            pipe.handle(buf)
            try? await Task.sleep(for: .milliseconds(Int(Double(buf.frameLength) / proc.sampleRate * 1000 / speed)))
        }
        if usePK || useTE { try? await Task.sleep(for: .seconds(3)); pk.stop(); te.stop() }
        await apple?.finish()
        await resultsTask?.value
        pipe.configure(target: nil, feed: nil, gainDB: settings.gainDB)
        pipe.setSink(nil)
    }
}

/// ~/Library/Logs/Anthem.log — what was heard, what was shown, and what the link did.
enum Log {
    static func write(_ s: String) {
        let line = "\(Date().formatted(date: .omitted, time: .standard)) \(s)\n"
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Anthem.log")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
}
