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
        if buf.count > capacity { buf.removeFirst(buf.count - capacity) }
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

    nonisolated let ring = SampleRing(seconds: 15)
    private var asr: AsrManager?
    private var layers = 0
    private var loop: Task<Void, Never>?
    private let windowSeconds = 10.0
    private let stepSeconds = 0.3

    nonisolated func feed(_ samples: [Float]) { ring.append(samples) }

    /// Loads the model, downloading it (about 450 MB) the first time.
    func load() async throws {
        while loading { try await Task.sleep(for: .milliseconds(200)) }    // the launch-time preload is still running
        if asr != nil { ready = true; return }
        loading = true
        status = "Loading Parakeet — the first time this downloads about 450 MB…"
        defer { loading = false }
        let models = try await AsrModels.downloadAndLoad(version: .v2)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        layers = await manager.decoderLayerCount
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
            var state = TdtDecoderState.make(decoderLayers: layers)
            do {
                let result = try await asr.transcribe(samples, decoderState: &state)
                let windowStart = Double(tot - samples.count) / 16000
                var words: [Word] = []
                for t in result.tokenTimings ?? [] {
                    let begins = t.token.hasPrefix(" ") || t.token.hasPrefix("▁") || words.isEmpty
                    let piece = t.token.replacingOccurrences(of: "▁", with: " ").trimmingCharacters(in: .whitespaces)
                    if begins { words.append((piece, windowStart + t.startTime)) }
                    else { words[words.count - 1].text += piece }
                }
                onWindow?(words, Double(tot) / 16000)
            } catch {
                status = "Parakeet error: \(error.localizedDescription)"
            }
        }
    }
}
