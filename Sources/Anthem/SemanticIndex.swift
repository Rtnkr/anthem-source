import Accelerate
import Foundation
import NaturalLanguage

struct VerseHit: Identifiable {
    enum Kind { case quote, meaning }
    var id: VerseRef { ref }
    let ref: VerseRef
    let score: Double           // 0...1 blended confidence
    let semantic: Double        // raw cosine
    let keyword: Double         // 0...1 BM25 coverage
    let kind: Kind
}

/// Hybrid verse search: on-device sentence embeddings (paraphrase) + BM25 (near-verbatim quotes).
/// Built over one base translation; hits are references, so they work for every translation.
final class SemanticIndex: @unchecked Sendable {
    static let dim = 512

    let translationID: String
    let refs: [VerseRef]
    private var vectors: [Float]              // refs.count * dim, unit length
    private var postings: [String: [(doc: Int32, tf: Float)]] = [:]
    private var idf: [String: Float] = [:]
    private var docLen: [Float] = []
    private var avgLen: Float = 1
    private let embedder = NLEmbedding.sentenceEmbedding(for: .english)
    private let lock = NSLock()               // NLEmbedding instance isn't documented thread-safe

    // MARK: Text processing

    static let stop: Set<String> = [
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "at", "for", "with", "by", "from", "as", "is", "are",
        "was", "were", "be", "been", "it", "its", "this", "that", "these", "those", "he", "she", "they", "them", "his",
        "her", "their", "you", "your", "i", "my", "me", "we", "our", "us", "not", "but", "so", "if", "then", "do",
        "does", "did", "will", "shall", "have", "has", "had", "who", "whom", "which", "what", "there", "also", "just",
        "very", "all", "can", "could", "would", "should", "may", "into", "up", "out", "no", "yes", "um", "uh", "like",
        "about", "when", "than", "now", "here", "one", "let", "us", "am",
    ]

    static func terms(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && $0 != "'" })
            .map { String($0).replacingOccurrences(of: "'", with: "") }
            .filter { $0.count > 1 && !stop.contains($0) }
            .map(stem)
    }

    static func stem(_ w: String) -> String {
        guard w.count > 4 else { return w }
        for suffix in ["ing", "ed", "es", "s"] where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            return String(w.dropLast(suffix.count))
        }
        return w
    }

    // MARK: Build

    private static func cacheURL(_ id: String, count: Int) -> URL {
        // The embedding model's revision is in the name: vectors from an older model must not be compared with new queries.
        let rev = NLEmbedding.currentSentenceEmbeddingRevision(for: .english)
        return AppPaths.supportDir.appendingPathComponent("semantic-\(id)-\(count)-r\(rev).f32")
    }

    /// A prebuilt index in the app bundle, only valid for the embedding model revision it was made with.
    static func bundledURL(_ id: String, count: Int) -> URL? {
        let rev = NLEmbedding.currentSentenceEmbeddingRevision(for: .english)
        return Bundle.main.url(forResource: "semantic-\(id)-\(count)-r\(rev)", withExtension: "f16", subdirectory: "Index")
    }

    /// True when this translation's index can be loaded instead of built.
    static func isAvailable(for translation: Translation) -> Bool {
        let n = translation.flat.count
        return FileManager.default.fileExists(atPath: cacheURL(translation.id, count: n).path) || bundledURL(translation.id, count: n) != nil
    }

    /// Half-precision floats to Float. vImage, because Swift's Float16 doesn't exist on Intel Macs.
    static func halfToFloat(_ data: Data) -> [Float] {
        var out = [Float](repeating: 0, count: data.count / 2)
        data.withUnsafeBytes { src in
            out.withUnsafeMutableBytes { dst in
                var s = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: src.baseAddress), height: 1, width: vImagePixelCount(src.count / 2), rowBytes: src.count)
                var d = vImage_Buffer(data: dst.baseAddress, height: 1, width: vImagePixelCount(src.count / 2), rowBytes: dst.count)
                _ = vImageConvert_Planar16FtoPlanarF(&s, &d, 0)
            }
        }
        return out
    }

    /// `progress` is called with 0...1 from background threads while embedding runs.
    static func build(from translation: Translation, progress: @escaping @Sendable (Double) -> Void) -> SemanticIndex {
        let entries = translation.flat
        let n = entries.count
        let index = SemanticIndex(translationID: translation.id, refs: entries.map(\.ref), vectors: [])
        index.buildKeywordIndex(entries.map(\.text))

        let cache = cacheURL(translation.id, count: n)
        if let data = try? Data(contentsOf: cache), data.count == n * dim * 4 {
            index.vectors = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            progress(1)
            return index
        }
        // Shipped inside the app (KJV), so a new Mac has meaning search at once instead of minutes of embedding.
        if let url = bundledURL(translation.id, count: n), let data = try? Data(contentsOf: url), data.count == n * dim * 2 {
            index.vectors = halfToFloat(data)
            progress(1)
            return index
        }

        var vectors = [Float](repeating: 0, count: n * dim)
        let chunks = max(ProcessInfo.processInfo.activeProcessorCount * 4, 1)
        let per = (n + chunks - 1) / chunks
        let done = ManagedAtomicCounter()
        vectors.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                guard let emb = NLEmbedding.sentenceEmbedding(for: .english) else { return }
                let lo = c * per, hi = min(n, lo + per)
                guard lo < hi else { return }
                for i in lo..<hi {
                    if let v = emb.vector(for: entries[i].text), v.count == dim {
                        var norm: Double = 0
                        for x in v { norm += x * x }
                        let inv = norm > 0 ? 1 / norm.squareRoot() : 0
                        for k in 0..<dim { base[i * dim + k] = Float(v[k] * inv) }
                    }
                    if i % 500 == 0 { progress(Double(done.add(500)) / Double(n)) }
                }
            }
        }
        index.vectors = vectors
        let missing = stride(from: 0, to: n, by: 1).filter { vectors[$0 * dim] == 0 && vectors[$0 * dim + 1] == 0 }.count
        if missing <= n / 100 { vectors.withUnsafeBytes { try? Data($0).write(to: cache, options: .atomic) } }
        else { Log.write("meaning index for \(translation.id): \(missing) of \(n) verses had no vector; not cached") }
        progress(1)
        return index
    }

    private init(translationID: String, refs: [VerseRef], vectors: [Float]) {
        self.translationID = translationID
        self.refs = refs
        self.vectors = vectors
    }

    private func buildKeywordIndex(_ texts: [String]) {
        var df: [String: Int] = [:]
        docLen = []
        docLen.reserveCapacity(texts.count)
        for (i, text) in texts.enumerated() {
            let t = Self.terms(text)
            docLen.append(Float(t.count))
            var tf: [String: Float] = [:]
            for w in t { tf[w, default: 0] += 1 }
            for (w, c) in tf { postings[w, default: []].append((Int32(i), c)); df[w, default: 0] += 1 }
        }
        avgLen = max(docLen.reduce(0, +) / Float(max(texts.count, 1)), 1)
        let n = Float(texts.count)
        for (w, d) in df { idf[w] = log(1 + (n - Float(d) + 0.5) / (Float(d) + 0.5)) }
    }

    // MARK: Query

    var isReady: Bool { vectors.count == refs.count * Self.dim && !refs.isEmpty }

    private func semanticScores(_ query: String) -> [Float]? {
        lock.lock()
        let raw = embedder?.vector(for: query)
        lock.unlock()
        guard isReady, let raw, raw.count == Self.dim else { return nil }
        var q = raw.map { Float($0) }
        var norm: Float = 0
        vDSP_svesq(q, 1, &norm, vDSP_Length(Self.dim))
        guard norm > 0 else { return nil }
        var inv = 1 / norm.squareRoot()
        vDSP_vsmul(q, 1, &inv, &q, 1, vDSP_Length(Self.dim))
        var out = [Float](repeating: 0, count: refs.count)
        // out = vectors (n x dim) * q
        cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(refs.count), Int32(Self.dim), 1, vectors, Int32(Self.dim), q, 1, 0, &out, 1)
        return out
    }

    /// BM25 per verse, normalised by the best score any verse could reach for this query (0...1).
    private func keywordScores(_ query: String) -> [Int32: Float] {
        let q = Array(Set(Self.terms(query)))
        let k1: Float = 1.4, b: Float = 0.6
        var scores: [Int32: Float] = [:]
        var maxPossible: Float = 0
        for w in q {
            guard let list = postings[w], let idf = idf[w] else { continue }
            maxPossible += idf * (k1 + 1)
            for (doc, tf) in list {
                let norm = tf + k1 * (1 - b + b * docLen[Int(doc)] / avgLen)
                scores[doc, default: 0] += idf * tf * (k1 + 1) / norm
            }
        }
        guard maxPossible > 0 else { return [:] }
        return scores.mapValues { $0 / maxPossible }
    }

    /// The `k` largest entries, found in one pass (a full sort of every verse would throw most of the work away).
    private static func topIndices(_ scores: [Float], _ k: Int) -> [Int] {
        var best: [(i: Int, s: Float)] = []      // ascending by score; best[0] is the weakest kept
        best.reserveCapacity(k + 1)
        for (i, s) in scores.enumerated() {
            if best.count == k, s <= best[0].s { continue }
            let at = best.firstIndex { $0.s > s } ?? best.count
            best.insert((i, s), at: at)
            if best.count > k { best.removeFirst() }
        }
        return best.map(\.i)
    }

    func search(_ query: String, limit: Int = 12) -> [VerseHit] {
        let kw = keywordScores(query)
        let sem = semanticScores(query)

        var candidates = Set<Int>()
        if let sem {
            candidates.formUnion(Self.topIndices(sem, 60))
        }
        candidates.formUnion(kw.sorted { $0.value > $1.value }.prefix(60).map { Int($0.key) })

        var hits: [VerseHit] = candidates.map { i in
            let s = Double(sem?[i] ?? 0)
            let k = Double(kw[Int32(i)] ?? 0)
            let semNorm = min(max((s - 0.30) / 0.35, 0), 1)
            let score = sem == nil ? k : 0.6 * semNorm + 0.4 * k
            return VerseHit(ref: refs[i], score: score, semantic: s, keyword: k, kind: k >= 0.55 ? .quote : .meaning)
        }
        hits.sort { $0.score > $1.score }
        return Array(hits.prefix(limit))
    }
}

final class ManagedAtomicCounter: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()
    func add(_ n: Int) -> Int { lock.lock(); defer { lock.unlock() }; value += n; return value }
}
