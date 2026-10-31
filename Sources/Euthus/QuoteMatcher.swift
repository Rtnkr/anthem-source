import Foundation

/// Finds the verse being quoted word for word — in any of the loaded English translations — when no reference is
/// given. Every verse of every translation is cut into overlapping three-word phrases; what was just said is cut the
/// same way, and a verse whose phrases keep turning up is the one being read. Archaic forms are folded together
/// ("believeth" = "believes", "thee" = "you") so a KJV quote matches whichever translation is on screen.
final class QuoteMatcher: @unchecked Sendable {
    struct Hit {
        let ref: VerseRef
        let matched: Int        // shared three-word phrases
        let score: Double       // matched ÷ the shorter of (what was heard, the verse)
    }

    private var keys: [UInt64] = []          // phrase hash, sorted
    private var postings: [Int32] = []       // verse id for each key (one per translation+verse+phrase, deduped)
    private var phraseCount: [Int32] = []    // per verse: fewest phrases it has in any translation
    private(set) var refs: [VerseRef] = []
    private(set) var translationIDs: [String] = []

    /// Phrases found in more verses than this ("and the lord", "i say to you") carry no information.
    private static let commonLimit = 150
    /// Phrases in at most this many verses are distinctive ("the commandment of god"); everyday ones
    /// ("i did not know") are not, and a match needs a few distinctive ones.
    private static let distinctiveLimit = 25

    // MARK: Words

    private static let archaic: [String: String] = [
        "thee": "you", "thou": "you", "ye": "you", "thy": "your", "thine": "your", "yourselves": "yourself",
        "hath": "has", "doth": "does", "saith": "says", "art": "are", "unto": "to", "shalt": "shall", "wilt": "will",
        "hast": "have", "didst": "did", "canst": "can", "wast": "were", "spake": "spoke", "whosoever": "whoever",
        "lo": "behold", "verily": "truly", "o": "oh", "upon": "on", "nigh": "near", "brethren": "brothers",
    ]
    private static let noise: Set<String> = ["um", "uh", "uhm", "hmm", "okay", "ok", "amen", "hallelujah"]

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" })
            .compactMap { raw -> String? in
                var w = raw.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
                if noise.contains(w) { return nil }
                w = archaic[w] ?? w
                return stem(w)
            }
    }

    /// Crude but consistent: "believeth", "believes", "believed", "believe" → "believ".
    private static func stem(_ w: String) -> String {
        var w = w
        for suffix in ["eth", "est", "ing", "ed", "es", "s"] where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            w.removeLast(suffix.count); break
        }
        if w.count > 3, w.hasSuffix("e") { w.removeLast() }
        return w
    }

    private static func phrases(_ w: [String]) -> [UInt64] {
        guard w.count >= 3 else { return [] }
        return (0...(w.count - 3)).map { hash(w[$0], w[$0 + 1], w[$0 + 2]) }
    }

    /// FNV-1a, so the same phrase always hashes the same (Swift's Hasher is seeded per launch).
    private static func hash(_ a: String, _ b: String, _ c: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for s in [a, b, c] {
            for byte in s.utf8 { h ^= UInt64(byte); h &*= 0x100000001b3 }
            h ^= 0x20; h &*= 0x100000001b3
        }
        return h
    }

    // MARK: Build

    /// English translations only: the recognisers write English, so Telugu text can't be matched against them.
    static func build(from translations: [Translation]) -> QuoteMatcher {
        let english = translations.filter { tr in
            let sample = tr.flat.prefix(200).map(\.text).joined()
            return !sample.isEmpty && sample.unicodeScalars.filter { $0.value > 0x24F }.count < sample.count / 50
        }
        let m = QuoteMatcher()
        m.translationIDs = english.map(\.id)
        let cache = cacheURL(english)
        if m.loadCache(cache, english: english) { return m }
        var idOf: [VerseRef: Int32] = [:]
        var pairs: [(UInt64, Int32)] = []
        pairs.reserveCapacity(english.count * 31_000 * 22)
        var counts: [Int32] = []
        for tr in english {
            for e in tr.flat {
                let id: Int32
                if let known = idOf[e.ref] { id = known } else {
                    id = Int32(m.refs.count); idOf[e.ref] = id; m.refs.append(e.ref); counts.append(Int32.max)
                }
                let p = Set(phrases(words(e.text)))
                counts[Int(id)] = min(counts[Int(id)], Int32(max(p.count, 1)))
                for h in p { pairs.append((h, id)) }
            }
        }
        pairs.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        m.keys.reserveCapacity(pairs.count / 2)
        m.postings.reserveCapacity(pairs.count / 2)
        var last: (UInt64, Int32)?
        for (h, id) in pairs where last.map({ $0 != (h, id) }) ?? true {
            m.keys.append(h); m.postings.append(id); last = (h, id)
        }
        m.phraseCount = counts
        m.saveCache(cache)
        return m
    }

    // MARK: Cache

    /// Hashing and sorting every phrase of every translation takes seconds, so the result is kept between launches.
    /// The name carries the translations and a fingerprint of their text, so edited Bible files rebuild it.
    private static func cacheURL(_ english: [Translation]) -> URL {
        var h: UInt64 = 0xcbf29ce484222325
        for tr in english {
            for b in tr.id.utf8 { h ^= UInt64(b); h &*= 0x100000001b3 }
            for e in tr.flat { h ^= UInt64(e.text.utf8.count); h &*= 0x100000001b3 }
        }
        return AppPaths.supportDir.appendingPathComponent("quotes-v1-\(String(h, radix: 16)).bin")
    }

    /// Layout: three Int64 counts (keys, postings, verses), then the three arrays. The verse list is rebuilt from the
    /// translations in the same order the index was built in, so it needs no storage.
    private func loadCache(_ url: URL, english: [Translation]) -> Bool {
        guard let data = try? Data(contentsOf: url), data.count >= 24 else { return false }
        let head = (0..<3).map { i in Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 8, as: Int64.self) }) }
        let (nKeys, nPost, nVerses) = (head[0], head[1], head[2])
        guard nKeys >= 0, nPost == nKeys, nVerses >= 0, data.count == 24 + nKeys * 8 + nPost * 4 + nVerses * 4 else { return false }
        var seen = Set<VerseRef>()
        var verses: [VerseRef] = []
        for tr in english { for e in tr.flat where seen.insert(e.ref).inserted { verses.append(e.ref) } }
        guard verses.count == nVerses else { return false }
        data.withUnsafeBytes { raw in
            keys = Array(UnsafeBufferPointer(start: raw.baseAddress!.advanced(by: 24).assumingMemoryBound(to: UInt64.self), count: nKeys))
            postings = Array(UnsafeBufferPointer(start: raw.baseAddress!.advanced(by: 24 + nKeys * 8).assumingMemoryBound(to: Int32.self), count: nPost))
            phraseCount = Array(UnsafeBufferPointer(start: raw.baseAddress!.advanced(by: 24 + nKeys * 8 + nPost * 4).assumingMemoryBound(to: Int32.self), count: nVerses))
        }
        refs = verses
        return true
    }

    private func saveCache(_ url: URL) {
        var data = Data()
        for n in [keys.count, postings.count, phraseCount.count] { withUnsafeBytes(of: Int64(n)) { data.append(contentsOf: $0) } }
        keys.withUnsafeBytes { data.append(contentsOf: $0) }
        postings.withUnsafeBytes { data.append(contentsOf: $0) }
        phraseCount.withUnsafeBytes { data.append(contentsOf: $0) }
        try? data.write(to: url, options: .atomic)
    }

    var isReady: Bool { !keys.isEmpty }

    // MARK: Query

    private func range(of key: UInt64) -> Range<Int> {
        var lo = 0, hi = keys.count
        while lo < hi { let mid = (lo + hi) / 2; if keys[mid] < key { lo = mid + 1 } else { hi = mid } }
        var end = lo
        while end < keys.count, keys[end] == key { end += 1 }
        return lo..<end
    }

    /// Verses quoted in `text` (best first). Consecutive verses quoted together come back as one range.
    /// `context` (the chapter on screen) wins ties, e.g. Luke 16:13 over its parallel Matthew 6:24.
    func search(_ text: String, minMatched: Int = 4, context: VerseContext? = nil) -> [Hit] {
        let heard = Array(Set(Self.phrases(Self.words(text))))
        guard heard.count >= minMatched else { return [] }
        var tally: [Int32: (all: Int, rare: Int)] = [:]
        for h in heard {
            let r = range(of: h)
            guard !r.isEmpty, r.count <= Self.commonLimit else { continue }
            let rare = r.count <= Self.distinctiveLimit ? 1 : 0
            for i in r { let t = tally[postings[i]] ?? (0, 0); tally[postings[i]] = (t.all + 1, t.rare + rare) }
        }
        var hits: [(id: Int32, matched: Int, score: Double, rank: Double)] = tally.compactMap { id, t in
            let n = t.all
            guard n >= minMatched, t.rare >= 3 else { return nil }
            let base = min(Int(phraseCount[Int(id)]), heard.count)
            let score = min(1, Double(n) / Double(max(base, 1)))
            let r = refs[Int(id)]
            let here = context.map { $0.book == r.book && $0.chapter == r.chapter } ?? false
            return (id, n, score, score + (here ? 0.3 : 0))
        }
        hits.sort { $0.rank != $1.rank ? $0.rank > $1.rank : $0.matched > $1.matched }

        // Fold neighbours of the best hit (same chapter, consecutive verses, also well matched) into one range.
        var out: [Hit] = []
        var used = Set<Int32>()
        for h in hits where !used.contains(h.id) {
            var ref = refs[Int(h.id)]
            var matched = h.matched
            used.insert(h.id)
            for other in hits where !used.contains(other.id) && other.score >= 0.5 {
                let r = refs[Int(other.id)]
                guard r.book == ref.book, r.chapter == ref.chapter else { continue }
                if r.start == ref.end + 1 { ref.end = r.start; matched += other.matched; used.insert(other.id) }
                else if r.start == ref.start - 1 { ref.start = r.start; matched += other.matched; used.insert(other.id) }
            }
            out.append(Hit(ref: ref, matched: matched, score: h.score))
            if out.count >= 5 { break }
        }
        return out
    }
}
