import Foundation

/// The verse a Telugu preacher is reading aloud, found by its letters. Recognisers spell everyday Telugu inconsistently
/// (word breaks, long/short vowels), so whole words rarely match; runs of three letters do. A verse is scored by how
/// much of it was heard (its letter-triples found in the speech ÷ all of its letter-triples).
/// Used to fill in the verse of a bare chapter, to correct a misheard verse number, and to catch a verse read unannounced.
final class TeluguVerseIndex: @unchecked Sendable {
    let translationIDs: [String]
    private(set) var refs: [VerseRef] = []
    private var grams: [Set<UInt32>] = []
    private var postings: [UInt32: [Int32]] = [:]
    private var byChapter: [Int: [Int32]] = [:]        // book*1000+chapter → verse ids
    private var byNumbers: [Int: [Int32]] = [:]        // chapter*1000+verse → verse ids of every book

    /// Letter-triples in more verses than this (the pieces of యెహోవా, దేవుడు) say nothing about which verse it is.
    private static let commonLimit = 2500

    /// Every Telugu Bible loaded (preachers read the BSI old version, others the ERV): each verse of each is a candidate.
    init?(_ all: [Translation]) {
        let telugu = all.filter { $0.flat.prefix(50).contains(where: { Self.isTelugu($0.text) }) }
        guard !telugu.isEmpty else { return nil }
        translationIDs = telugu.map(\.id)
        for e in telugu.flatMap(\.flat) {
            let g = Self.grams(e.text)
            guard g.count >= 8 else { continue }
            let id = Int32(refs.count)
            refs.append(e.ref); grams.append(g)
            byChapter[e.ref.book * 1000 + e.ref.chapter, default: []].append(id)
            byNumbers[e.ref.chapter * 1000 + e.ref.start, default: []].append(id)
            for x in g { postings[x, default: []].append(id) }
        }
        postings = postings.filter { $0.value.count <= Self.commonLimit }
    }

    static func isTelugu(_ s: String) -> Bool { s.unicodeScalars.contains { (0x0C00...0x0C7F).contains($0.value) } }

    /// Telugu letters only, long vowel signs folded to short (recognisers mix them up), as overlapping triples.
    static func grams(_ s: String) -> Set<UInt32> {
        let fold: [UInt32: UInt32] = [0x0C40: 0x0C3F, 0x0C42: 0x0C41, 0x0C47: 0x0C46, 0x0C4B: 0x0C4A, 0x0C48: 0x0C46, 0x0C4C: 0x0C4A,
                                      0x0C08: 0x0C07, 0x0C0A: 0x0C09, 0x0C0F: 0x0C0E, 0x0C13: 0x0C12]
        let v = s.unicodeScalars.map(\.value).filter { (0x0C00...0x0C7F).contains($0) }.map { fold[$0] ?? $0 }.map { $0 - 0x0C00 }
        guard v.count >= 3 else { return [] }
        return Set((0...(v.count - 3)).map { v[$0] << 16 | v[$0 + 1] << 8 | v[$0 + 2] })
    }

    struct Hit { let ref: VerseRef; let score: Double; let matched: Int }

    /// The best verse for what was heard among one chapter's verses, one book's, or (no book) every verse; with the
    /// runner-up's score, so a clear winner can be told from a near tie.
    func best(_ heard: String, book: Int? = nil, chapter: Int? = nil) -> (best: Hit, second: Double)? {
        let q = Self.grams(heard)
        guard q.count >= 12 else { return nil }
        var candidates: [Int32]
        if let book, let chapter { candidates = byChapter[book * 1000 + chapter] ?? [] }
        else if let book { candidates = byChapter.filter { $0.key / 1000 == book }.flatMap(\.value) }
        else {
            // Every verse sharing enough distinctive triples with the speech.
            var counts: [Int32: Int] = [:]
            for x in q { for id in postings[x] ?? [] { counts[id, default: 0] += 1 } }
            candidates = counts.filter { $0.value >= 10 }.map(\.key)
        }
        var perVerse: [VerseRef: Hit] = [:]   // the same verse in two Bibles is one candidate, at its better score
        for id in candidates {
            let g = grams[Int(id)]
            let m = g.intersection(q).count
            let hit = Hit(ref: refs[Int(id)], score: Double(m) / Double(g.count), matched: m)
            if hit.score > perVerse[hit.ref]?.score ?? -1 { perVerse[hit.ref] = hit }
        }
        let ranked = perVerse.values.sorted { $0.score > $1.score }
        guard let top = ranked.first else { return nil }
        // Neighbours of the winner are not rivals: a reading of 29-31 scores all three. They join it as a range.
        func near(_ r: VerseRef) -> Bool { r.book == top.ref.book && r.chapter == top.ref.chapter && abs(r.start - top.ref.start) <= 3 }
        let second = ranked.first { !near($0.ref) }?.score ?? 0
        let run = ranked.filter { near($0.ref) && $0.score >= max(0.5, top.score - 0.25) }.map(\.ref.start)
        var lo = top.ref.start, hi = top.ref.start
        while run.contains(lo - 1) { lo -= 1 }
        while run.contains(hi + 1) { hi += 1 }
        let ref = VerseRef(book: top.ref.book, chapter: top.ref.chapter, start: lo, end: hi)
        return (Hit(ref: ref, score: top.score, matched: top.matched), second)
    }

    /// The book is unknown (misheard) but chapter and verse were said: the best of the verses numbered so in every book.
    /// Only ~66 candidates, so a few words of the reading settle it.
    func best(_ heard: String, chapter: Int, verse: Int) -> (best: Hit, second: Double)? {
        let q = Self.grams(heard)
        guard q.count >= 8 else { return nil }
        var perVerse: [VerseRef: Hit] = [:]
        for id in byNumbers[chapter * 1000 + verse] ?? [] {
            let g = grams[Int(id)]
            let m = g.intersection(q).count
            let hit = Hit(ref: refs[Int(id)], score: Double(m) / Double(g.count), matched: m)
            if hit.score > perVerse[hit.ref]?.score ?? -1 { perVerse[hit.ref] = hit }
        }
        let ranked = perVerse.values.sorted { $0.score > $1.score }
        guard let top = ranked.first else { return nil }
        return (top, ranked.dropFirst().first?.score ?? 0)
    }

    /// How much of one particular verse was heard.
    func score(_ heard: String, _ ref: VerseRef) -> Double {
        let q = Self.grams(heard)
        return (byChapter[ref.book * 1000 + ref.chapter] ?? []).filter { refs[Int($0)].start == ref.start }
            .map { let g = grams[Int($0)]; return Double(g.intersection(q).count) / Double(g.count) }.max() ?? 0
    }
}
