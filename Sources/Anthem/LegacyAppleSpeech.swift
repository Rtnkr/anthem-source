import AVFoundation
import Speech

/// Apple's older on-device recogniser (SFSpeechRecognizer) for macOS 14–25, where SpeechAnalyzer doesn't exist.
/// One request gives one growing transcript, so after a pause (or 40 s) the phrase is committed and a fresh request
/// starts. Reports phrases the same way SpeechAnalyzer does: partial updates, then the finished phrase.
@MainActor
final class LegacyAppleSpeech {
    var onPhrase: ((_ text: String, _ isFinal: Bool) -> Void)?
    var onProblem: ((String) -> Void)?

    private let recognizer: SFSpeechRecognizer
    private let vocabulary: [String]
    private let box = RequestBox()
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var phrase = "", lastChange = Date(), started = Date()
    private var ticker: Task<Void, Never>?
    private var stopping = false

    init(localeID: String, vocabulary: [String]) async throws {
        func fail(_ s: String) -> NSError { NSError(domain: "Anthem", code: 3, userInfo: [NSLocalizedDescriptionKey: s]) }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: localeID)) else { throw fail("Apple's recogniser doesn't support \(localeID).") }
        // Nothing leaves the room: no server fallback.
        guard r.supportsOnDeviceRecognition else { throw fail("Apple's on-device recogniser for \(localeID) needs macOS 26; use Parakeet.") }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { _ in c.resume() } }
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw fail("Speech Recognition is off for Anthem. Open System Settings → Privacy & Security → Speech Recognition and switch it on.")
        }
        recognizer = r
        self.vocabulary = vocabulary
    }

    /// Where the audio pipe sends converted buffers (called on the audio thread).
    nonisolated var feed: @Sendable (AVAudioPCMBuffer) -> Void { { [box] in box.append($0) } }
    /// Any PCM format works; 16 kHz mono is what the recogniser uses internally.
    nonisolated static let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)

    func start() {
        begin()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self else { return }
                if !self.phrase.isEmpty, Date().timeIntervalSince(self.lastChange) > 1.2 || Date().timeIntervalSince(self.started) > 40 { self.rotate() }
            }
        }
    }

    func stop() async {
        ticker?.cancel(); ticker = nil
        stopping = true
        box.swap(nil)?.endAudio()
        // Let the recogniser finish the words it has already heard (at most 2 s).
        for _ in 0..<20 where task != nil { try? await Task.sleep(for: .milliseconds(100)) }
        finish()
    }

    private func finish() {
        generation += 1                 // ignore anything the cancelled task still reports
        commit()
        task?.cancel(); task = nil
    }

    private func begin() {
        generation += 1
        let gen = generation
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        req.contextualStrings = vocabulary
        req.addsPunctuation = true
        phrase = ""; started = Date(); lastChange = Date()
        box.swap(req)
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString, isFinal = result?.isFinal ?? false
            let problem = error?.localizedDescription
            // 1110 is "no speech detected": normal during a pause, never a fault.
            let silence = (error as NSError?).map { $0.code == 1110 } ?? false
            Task { @MainActor in self?.handle(gen, text, isFinal, silence ? nil : problem, quiet: silence) }
        }
    }

    /// Requests in a row that ended in an error without hearing anything. A few mean the recogniser itself is broken.
    private var failures = 0

    private func handle(_ gen: Int, _ text: String?, _ isFinal: Bool, _ problem: String?, quiet: Bool = false) {
        guard gen == generation else { return }
        if let text, text != phrase { phrase = text; lastChange = Date(); onPhrase?(text, false); failures = 0 }
        guard isFinal || problem != nil || quiet else { return }
        // A request that fails at once will fail again: report it instead of restarting in a loop.
        if stopping { finish(); return }
        if let problem, phrase.isEmpty, Date().timeIntervalSince(started) < 1 {
            ticker?.cancel(); box.swap(nil); finish(); onProblem?("Transcription stopped: \(problem)"); return
        }
        // Failing later, again and again, is no better than failing at once: say so instead of rotating forever.
        if let problem, phrase.isEmpty {
            failures += 1
            if failures == 5 { onProblem?("Apple's recogniser keeps failing (\(problem)). Press Listen again, or switch to Parakeet in Settings → Speech.") }
        }
        rotate()
    }

    /// Commits the current phrase and carries on listening with a fresh request.
    private func rotate() {
        commit()
        let old = task
        box.swap(nil)?.endAudio()
        old?.cancel()
        begin()
    }

    private func commit() {
        guard !phrase.isEmpty else { return }
        let p = phrase
        phrase = ""
        onPhrase?(p, true)
    }
}

/// The request currently being fed, swapped between the main actor and the audio thread.
private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    @discardableResult func swap(_ r: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock(); defer { lock.unlock() }
        let old = request; request = r; return old
    }
    func append(_ b: AVAudioPCMBuffer) { lock.lock(); request?.append(b); lock.unlock() }
}
