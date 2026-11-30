import Accelerate
import Foundation
import OnnxRuntimeBindings

/// Telugu speech recognition on this Mac: AI4Bharat IndicConformer (600M, MIT), its encoder quantised to 8-bit
/// (650 MB), run with ONNX Runtime on the CPU (~35× real time). Writes Telugu script, numbers as words.
/// Files live in Application Support/Anthem/Models/anthem-te (tools/asr-lab/anthem_te.py is the same pipeline in Python).
final class TeluguASR: @unchecked Sendable {
    struct Word { let text: String; let start: Double; let end: Double }

    static var folder: URL { AppPaths.supportDir.appendingPathComponent("Models/anthem-te", isDirectory: true) }
    static var available: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("encoder.int8.onnx").path) }
    /// The model as one zip (tools/asr-lab/make_model_zip.sh), attached to a GitHub release of the public repo.
    static let downloadURL = URL(string: "https://github.com/Rtnkr/anthem/releases/download/telugu-model-1/anthem-te-1.zip")!
    static let downloadMB = 710

    private struct Config: Decodable {
        let vocab: [String]; let mask: [Int]; let blank: Int; let frameSeconds: Double
        let preemph: Float; let logGuard: Float; let stdGuard: Float
    }
    private let cfg: Config
    private let window: [Float]          // 400-sample Hann, centred in the 512-point FFT
    private let mel: [Float]             // 257 × 80
    private let env: ORTEnv
    private let encoder: ORTSession
    private let ctc: ORTSession
    private let fft: vDSP.FFT<DSPSplitComplex>
    private let lock = NSLock()           // one decode at a time

    init(folder: URL = TeluguASR.folder) throws {
        func floats(_ name: String) throws -> [Float] {
            let d = try Data(contentsOf: folder.appendingPathComponent(name))
            return d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        cfg = try JSONDecoder().decode(Config.self, from: Data(contentsOf: folder.appendingPathComponent("config.json")))
        window = try floats("window.f32")
        mel = try floats("mel.f32")
        guard window.count == 400, mel.count == 257 * 80, cfg.mask.count == cfg.vocab.count,
              let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self) else { throw CocoaError(.fileReadCorruptFile) }
        self.fft = fft
        env = try ORTEnv(loggingLevel: .warning)
        let opts = try ORTSessionOptions()
        try opts.setGraphOptimizationLevel(.all)
        try opts.setIntraOpNumThreads(4)
        encoder = try ORTSession(env: env, modelPath: folder.appendingPathComponent("encoder.int8.onnx").path, sessionOptions: opts)
        ctc = try ORTSession(env: env, modelPath: folder.appendingPathComponent("ctc.int8.onnx").path, sessionOptions: opts)
    }

    // MARK: Features (NeMo's log-mel: pre-emphasis, reflect pad, |STFT|², mel, log, per-feature normalisation)

    func features(_ x: [Float]) -> (data: [Float], frames: Int, valid: Int) {
        guard x.count > 512 else { return ([], 0, 0) }
        let valid = x.count / 160 + 1
        var y = [Float](repeating: 0, count: x.count)
        y[0] = x[0]
        for i in 1..<x.count { y[i] = x[i] - cfg.preemph * x[i - 1] }
        let pad = 256
        var p = [Float](repeating: 0, count: y.count + 2 * pad)
        for i in 0..<pad { p[i] = y[pad - i]; p[pad + y.count + i] = y[y.count - 2 - i] }
        for i in 0..<y.count { p[pad + i] = y[i] }
        let frames = 1 + (p.count - 512) / 160
        var win = [Float](repeating: 0, count: 512)
        for i in 0..<400 { win[56 + i] = window[i] }
        var power = [Float](repeating: 0, count: frames * 257)
        var re = [Float](repeating: 0, count: 256), im = [Float](repeating: 0, count: 256)
        var frame = [Float](repeating: 0, count: 512)
        for f in 0..<frames {
            for i in 0..<512 { frame[i] = p[f * 160 + i] * win[i] }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBufferPointer { fp in
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: 256) { vDSP_ctoz($0, 2, &split, 1, 256) }
                    }
                    fft.forward(input: split, output: &split)
                }
            }
            // vDSP's real FFT is 2× the textbook one: |X|² is 4× (a constant, undone by the normalisation below,
            // but kept exact so the log guard sits where NeMo's does).
            power[f * 257] = re[0] * re[0] / 4
            power[f * 257 + 256] = im[0] * im[0] / 4
            for k in 1..<256 { power[f * 257 + k] = (re[k] * re[k] + im[k] * im[k]) / 4 }
        }
        var m = [Float](repeating: 0, count: frames * 80)
        vDSP_mmul(power, 1, mel, 1, &m, 1, vDSP_Length(frames), 80, 257)
        var out = [Float](repeating: 0, count: 80 * frames)   // (80, frames)
        let n = min(valid, frames)
        for b in 0..<80 {
            var sum: Float = 0
            for f in 0..<frames { let v = log(m[f * 80 + b] + cfg.logGuard); out[b * frames + f] = v; if f < n { sum += v } }
            let mean = sum / Float(n)
            var sq: Float = 0
            for f in 0..<n { let d = out[b * frames + f] - mean; sq += d * d }
            let std = max(sq / Float(max(n - 1, 1)), 5.9604645e-8).squareRoot()
            for f in 0..<frames { out[b * frames + f] = f < n ? (out[b * frames + f] - mean) / (std + cfg.stdGuard) : 0 }
        }
        return (out, frames, n)
    }

    // MARK: Decode

    /// Words heard in `samples` (16 kHz mono), times in seconds from its start. Greedy CTC.
    func transcribe(_ samples: [Float]) throws -> [Word] {
        lock.lock(); defer { lock.unlock() }
        let (feat, frames, valid) = features(samples)
        guard frames > 0 else { return [] }
        let featData = NSMutableData(bytes: feat, length: feat.count * 4)
        var len = Int64(valid)
        let lenData = NSMutableData(bytes: &len, length: 8)
        let enc = try encoder.run(withInputs: [
            "audio_signal": try ORTValue(tensorData: featData, elementType: .float, shape: [1, 80, NSNumber(value: frames)]),
            "length": try ORTValue(tensorData: lenData, elementType: .int64, shape: [1]),
        ], outputNames: ["outputs", "encoded_lengths"], runOptions: nil)
        guard let encOut = enc["outputs"], let encLen = try enc["encoded_lengths"]?.tensorData() else { return [] }
        let tOut = Int(encLen.bytes.load(as: Int64.self))
        let logits = try ctc.run(withInputs: ["encoder_output": encOut], outputNames: ["logprobs"], runOptions: nil)
        guard let lp = logits["logprobs"], let data = try? lp.tensorData(), let shape = try lp.tensorTypeAndShapeInfo().shape.last?.intValue else { return [] }
        let T = min(tOut, data.length / 4 / shape)
        let all = data.bytes.bindMemory(to: Float.self, capacity: data.length / 4)
        // Per frame, the best of the Telugu tokens (the model's other 21 languages are masked off).
        var ids = [Int](repeating: cfg.blank, count: T)
        for t in 0..<T {
            var best = -Float.infinity, arg = cfg.blank
            for (i, col) in cfg.mask.enumerated() { let v = all[t * shape + col]; if v > best { best = v; arg = i } }
            ids[t] = arg
        }
        var words: [Word] = []
        var prev = -1
        for (t, id) in ids.enumerated() {
            defer { prev = id }
            guard id != prev, id != cfg.blank else { continue }
            let piece = cfg.vocab[id]
            let start = Double(t) * cfg.frameSeconds, end = Double(t + 1) * cfg.frameSeconds
            if piece.hasPrefix("▁") || words.isEmpty {
                let text = piece.replacingOccurrences(of: "▁", with: "")
                words.append(Word(text: text, start: start, end: end))
            } else if let last = words.popLast() {
                words.append(Word(text: last.text + piece, start: last.start, end: end))
            }
        }
        return words.filter { !$0.text.isEmpty }
    }
}

/// Live Telugu: re-reads the last 12 s every second and passes on each word once it has settled (its end more than
/// a second before the window's), with its time since listening started. A pause ends the utterance.
@MainActor
final class TeluguListener {
    typealias Word = (text: String, time: Double)
    var onWords: (([Word]) -> Void)?
    var onPause: (() -> Void)?
    /// A message after several failed decodes in a row; nil once decoding works again.
    var onHealth: ((String?) -> Void)?
    private var failures = 0
    private(set) var decodeMs = 0.0

    nonisolated let ring = SampleRing(seconds: 15)
    private var asr: TeluguASR?
    private var loop: Task<Void, Never>?
    private var committedUntil = 0.0
    private var recent: [String] = []     // the last words passed on
    private var lastWordAt = 0.0
    private var paused = true

    nonisolated func feed(_ samples: [Float]) { ring.append(samples) }

    func load() async throws {
        if asr != nil { return }
        asr = try await Task.detached(priority: .userInitiated) { try TeluguASR() }.value
    }

    func start() {
        ring.reset(); committedUntil = 0; lastWordAt = 0; paused = true; recent = []
        loop?.cancel()
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() { loop?.cancel(); loop = nil; if !paused { paused = true; onPause?() } }

    private func run() async {
        var lastDecoded = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
            let total = ring.total
            guard let asr, total - lastDecoded >= 16000, total >= 32000 else { continue }
            let (samples, tot) = ring.snapshot(last: 12 * 16000)
            lastDecoded = tot
            let windowStart = Double(tot - samples.count) / 16000, windowEnd = Double(tot) / 16000
            let began = Date()
            let decoded = try? await Task.detached(priority: .userInitiated, operation: { try asr.transcribe(samples) }).value
            // Stopped while that decode ran: its words belong to the finished session, not to the next one.
            if Task.isCancelled { return }
            guard let words = decoded else {
                failures += 1
                if failures == 3 { onHealth?("The Telugu model has stopped understanding speech. Press Listen again.") }
                continue
            }
            if failures >= 3 { onHealth?(nil) }
            failures = 0
            let ms = Date().timeIntervalSince(began) * 1000
            decodeMs = decodeMs == 0 ? ms : decodeMs * 0.8 + ms * 0.2
            // Settled: ends a second before the window does, and starts clear of the window's cut-off beginning.
            var settled = words.map { (text: $0.text, start: windowStart + $0.start, end: windowStart + $0.end) }
                .filter { $0.end <= windowEnd - 1.0 && $0.start > committedUntil - 0.04 && ($0.start >= windowStart + 1.0 || windowStart == 0) }
            // Word times shift a little between decodes, so a word can come round again ("నాలుగు | నాలుగు ఇరవై" read as
            // Romans 4:4 and 4:20 by turns): drop a leading run that repeats the end of what was already passed on.
            var overlap = min(recent.count, settled.count)
            while overlap > 0, Array(recent.suffix(overlap)) != settled.prefix(overlap).map(\.text) { overlap -= 1 }
            settled.removeFirst(overlap)
            if let last = settled.last {
                recent = Array((recent + settled.map(\.text)).suffix(12))
                committedUntil = last.end
                lastWordAt = last.end
                paused = false
                onWords?(settled.map { ($0.text, $0.start) })
            } else if !paused, windowEnd - lastWordAt > 2.0 {
                paused = true
                onPause?()
            }
        }
    }
}

/// Fetches and unpacks the Telugu model into Application Support (once per Mac).
@MainActor
final class TeluguModelDownload: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = TeluguModelDownload()
    @Published private(set) var progress: Double?      // 0…1 while downloading
    @Published private(set) var problem: String?
    @Published private(set) var installed = TeluguASR.available

    func start() {
        guard progress == nil else { return }
        problem = nil; progress = 0
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        session.downloadTask(with: TeluguASR.downloadURL).resume()
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let p = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        MainActor.assumeIsolated { progress = p }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temp file vanishes when this returns: move it first, unpack after.
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("anthem-te.zip")
        try? FileManager.default.removeItem(at: zip)
        let moved = (try? FileManager.default.moveItem(at: location, to: zip)) != nil
        let ok = (downloadTask.response as? HTTPURLResponse)?.statusCode == 200
        MainActor.assumeIsolated {
            guard moved, ok else { progress = nil; problem = "The download failed. Check the internet connection and try again."; return }
            let dest = TeluguASR.folder.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", zip.path, dest.path]
            p.terminationHandler = { proc in
                Task { @MainActor in
                    try? FileManager.default.removeItem(at: zip)
                    self.progress = nil
                    self.installed = TeluguASR.available
                    if proc.terminationStatus != 0 || !self.installed { self.problem = "The model downloaded but couldn't be unpacked." }
                }
            }
            do { try p.run() } catch { progress = nil; problem = "Couldn't unpack the model: \(error.localizedDescription)" }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated { progress = nil; problem = "The download failed: \(error.localizedDescription)" }
    }
}
