import FluidAudio
import Foundation

/// Thread-safe ring holding the most recent 16 kHz mono samples.
final class SampleRing: @unchecked Sendable {
    private let lock = NSLock()
    private var buf: [Float] = []
    private var received = 0
    private let capacity: Int

    init(seconds: Double) { capacity = Int(seconds * 16000) }

    func reset() { lock.lock(); buf = []; received = 0; lock.unlock() }

    func append(_ samples: [Float]) {
        lock.lock()
        buf.append(contentsOf: samples)
        received += samples.count
        // Trimmed only once it's twice the size: removing from the front shifts the whole buffer (this is the audio thread).
        if buf.count > 2 * capacity { buf.removeFirst(buf.count - capacity) }
        lock.unlock()
    }

    var total: Int { lock.lock(); defer { lock.unlock() }; return received }

    func snapshot(last n: Int) -> (samples: [Float], total: Int) {
        lock.lock(); defer { lock.unlock() }
        return (Array(buf.suffix(n)), received)
    }
}

/// NVIDIA Parakeet TDT (English) via Core ML. It isn't a streaming model, so we re-read the last ~10 seconds of audio
/// every ~0.3 s (a decode takes ~50 ms on the Neural Engine) and report the words with audio-clock times.
@MainActor
final class ParakeetEngine: ObservableObject {
    typealias Word = (text: String, time: Double)

    @Published var status = "Not loaded"
    @Published var ready = false
    @Published var loading = false

    /// Called after every decode with the words in the window (times are seconds since listening started).
    var onWindow: ((_ words: [Word], _ windowEnd: Double) -> Void)?
    /// Called with a message after several decodes in a row fail, and with nil once decoding works again, so the
    /// operator never sees a calm "Listening" while nothing is being heard.
    var onHealth: ((String?) -> Void)?
    private var failures = 0

    nonisolated let ring = SampleRing(seconds: 15)
    private var asr: AsrManager?
    private var layers = 0
    private var loop: Task<Void, Never>?
    /// How long a decode takes (smoothed) and how long the launch warm-up took, for the log: a slow Mac shows here.
    private(set) var decodeMs = 0.0
    private(set) var warmupMs = 0.0
    private let windowSeconds = 10.0
    private let stepSeconds = 0.3

    nonisolated func feed(_ samples: [Float]) { ring.append(samples) }

    /// Loads the model, downloading it (about 450 MB) the first time.
    func load() async throws {
        while loading { try await Task.sleep(for: .milliseconds(200)) }    // the launch-time preload is still running
        if asr != nil { ready = true; return }
        loading = true
        status = "Loading Parakeet…"
        defer { loading = false }
        let models = try await AsrModels.downloadAndLoad(version: .v2)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        layers = await manager.decoderLayerCount
        // The first decode after launch is many times slower than the rest (Core ML prepares the model), so pay for it
        // here, at preload, rather than on the first verse of the service.
        let began = ContinuousClock.now
        var warm = TdtDecoderState.make(decoderLayers: layers)
        _ = try? await manager.transcribe((0..<32000).map { Float(sin(Double($0) * 0.05)) * 0.05 }, decoderState: &warm)
        let took = ContinuousClock.now - began
        warmupMs = Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15
        asr = manager
        ready = true
        status = "Parakeet ready"
    }

    func start() {
        ring.reset()
        loop?.cancel()
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() { loop?.cancel(); loop = nil }

    private func tailLevel(_ samples: [Float], seconds: Double) -> Float {
        let n = min(samples.count, Int(seconds * 16000))
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in (samples.count - n)..<samples.count { sum += samples[i] * samples[i] }
        return (sum / Float(n)).squareRoot()
    }

    /// tools/asr-lab/te_server.py: Whisper fine-tuned for Telugu, writing Telugu script. Set for Telugu only.
    var remoteURL: URL?
    private struct Remote: Decodable { struct W: Decodable { let w: String; let t: Double }; let words: [W]; let ms: Int }

    private func remoteWords(_ samples: [Float], total: Int, url: URL) async -> [Word]? {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.httpBody = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let r = try? JSONDecoder().decode(Remote.self, from: data) else { return nil }
        decodeMs = decodeMs == 0 ? Double(r.ms) : decodeMs * 0.8 + Double(r.ms) * 0.2
        let start = Double(total - samples.count) / 16000
        return r.words.map { ($0.w, start + $0.t) }
    }

    private func run() async {
        var lastDecoded = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(120))
            let total = ring.total
            guard total - lastDecoded >= Int(stepSeconds * 16000), total >= 16000, let asr else { continue }
            let (samples, tot) = ring.snapshot(last: Int(windowSeconds * 16000))
            lastDecoded = tot
            // Nothing but silence for the last few seconds: skip the work (words that just ended still get decoded).
            if tailLevel(samples, seconds: 2.5) < 0.0015 { continue }
            // Telugu: Parakeet only hears English, so the window goes to the local Whisper-Telugu helper instead; if it
            // isn't answering, fall through to Parakeet as before.
            if let url = remoteURL, let words = await remoteWords(samples, total: tot, url: url) {
                onWindow?(words, Double(tot) / 16000); continue
            }
            var state = TdtDecoderState.make(decoderLayers: layers)
            do {
                let began = ContinuousClock.now
                let result = try await asr.transcribe(samples, decoderState: &state)
                let took = ContinuousClock.now - began
                let ms = Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15
                decodeMs = decodeMs == 0 ? ms : decodeMs * 0.8 + ms * 0.2      // smoothed, shown in the log
                // A slow Mac (Intel: no Neural Engine) would otherwise decode back to back and starve the projector windows
                // of CPU: rest as long as the decode took. Apple silicon (~50-100 ms) never gets here.
                if decodeMs > 250 { try? await Task.sleep(for: .milliseconds(Int(decodeMs))) }
                let windowStart = Double(tot - samples.count) / 16000
                var words: [Word] = []
                for t in result.tokenTimings ?? [] {
                    let begins = t.token.hasPrefix(" ") || t.token.hasPrefix("▁") || words.isEmpty
                    let piece = t.token.replacingOccurrences(of: "▁", with: " ").trimmingCharacters(in: .whitespaces)
                    if begins { words.append((piece, windowStart + t.startTime)) }
                    else { words[words.count - 1].text += piece }
                }
                if failures >= 3 { onHealth?(nil) }
                failures = 0
                onWindow?(words, Double(tot) / 16000)
            } catch {
                status = "Parakeet couldn't load. \(error.localizedDescription)"
                failures += 1
                if failures == 3 { onHealth?("Parakeet has stopped understanding speech. \(error.localizedDescription) Press Listen again, or switch engine in Settings → Speech.") }
            }
        }
    }
}
