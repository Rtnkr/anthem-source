import Foundation
import FoundationModels
import NaturalLanguage

@available(macOS 26, *)
@Generable
struct ChunkDigest {
    @Guide(description: "What this part of the sermon is about, as a short phrase")
    var topic: String
    @Guide(description: "2 to 4 things the preacher teaches in this part, each a complete sentence in plain English", .count(1...4))
    var points: [String]
    @Guide(description: "The single most memorable sentence the preacher says in this part, copied word for word from the transcript; empty if none stands out")
    var quote: String
}

@available(macOS 26, *)
@Generable
struct KeyPoint {
    @Guide(description: "A short heading of 2 to 6 words")
    var heading: String
    @Guide(description: "One or two sentences explaining the point as the preacher taught it")
    var explanation: String
}

@available(macOS 26, *)
@Generable
struct NotesDraft {
    @Guide(description: "The big idea of the whole sermon in one or two sentences")
    var bigIdea: String
    @Guide(description: "3 to 5 key points in the order they were preached", .count(3...5))
    var keyPoints: [KeyPoint]
    @Guide(description: "2 or 3 practical ways to live out this message this week, each one sentence starting with a verb", .count(2...3))
    var applications: [String]
    @Guide(description: "3 discussion questions for a small group, each ending with a question mark", .count(3))
    var questions: [String]
    @Guide(description: "A sermon title of 2 to 7 words naming the main theme, like a church bulletin title, without quotation marks")
    var title: String
}

enum NotesGenerator {
    /// Apple's on-device model: macOS 26 with Apple Intelligence. Older Macs get the basic summary.
    static var aiAvailable: Bool {
        if #available(macOS 26, *) { return SystemLanguageModel.default.availability == .available }
        return false
    }

    /// Builds sermon notes from the transcript: on-device AI when available, extractive fallback otherwise.
    /// `progress` reports a short status line.
    static func generate(transcript: String, references: [VerseRef], progress: @escaping @Sendable (String) -> Void) async -> SermonNotes {
        var notes = SermonNotes()
        // Most-shown passages first (the title slide uses the first three); ties keep sermon order.
        let passages = passages(references.isEmpty ? ReferenceParser.find(in: transcript, translation: nil) : references)
            .enumerated().sorted { ($0.element.hits, -$0.offset) > ($1.element.hits, -$1.offset) }.map(\.element)
        notes.scriptures = passages.map(\.label)
        let main = passages.first?.chapterLabel
        let sentences = cleanSentences(transcript)
        let clearWords = sentences.reduce(0) { $0 + $1.split(separator: " ").count }
        let totalWords = transcript.split(separator: " ").count
        // Under half recognisable English = the recogniser was set to the wrong language (e.g. a Telugu sermon heard as English).
        guard clearWords >= 120, Double(clearWords) / Double(totalWords) >= 0.5 else {
            notes.title = main.map { "Message from \($0)" } ?? "Untitled message"
            notes.summary = totalWords > 40
                ? "Most of the transcript couldn't be understood, so only the scriptures are listed. Set the sermon's language in Settings › Language."
                : "Not enough transcript yet to summarise."
            return notes
        }
        if #available(macOS 26, *), aiAvailable {
            do {
                try await aiDraft(sentences, transcript: transcript, passages: passages, into: &notes, progress: progress)
                notes.generatedByAI = true
                return notes
            } catch {
                progress("On-device AI is unavailable. Using a basic summary.")
            }
        }
        extractive(sentences, main: main, into: &notes)
        return notes
    }

    // MARK: Transcript cleaning (speech transcripts carry filler, repeats, media-team asides and other-language stretches)

    private static let english = NLEmbedding.wordEmbedding(for: .english)
    private static let filler = try! Regex(#"(?i)\b(um+|uh+|erm|okay|ok|you know|i mean)\b[,.]?\s*"#)
    private static let repeats = try! Regex(#"(?i)\b(\w+(?:\s+\w+){0,2})(?:[,\s]+\1\b)+"#)
    private static let aside = try! Regex(#"(?i)\b(next verse|previous verse|next slide|put (it|this|that) (in|on)|go back|can you (put|go|show|read)|amplified|NIV|NKJV|NLT|NASB|KJV|ESV|turn to your neighbou?r|everybody say|praise the lord|hallelujah|amen)\b"#)
    private static let navigation = try! Regex(#"(?i)\b(chapter|verse)\b"#)

    /// Sentences worth reading: mostly recognisable English, not reading/projection instructions, filler and repeats removed.
    static func cleanSentences(_ transcript: String) -> [String] {
        var out: [String] = []
        for raw in transcript.split(whereSeparator: { ".!?\n".contains($0) }) {
            var s = String(raw).replacing(filler, with: "")
            s = s.replacing(repeats) { String($0.output[1].substring ?? "") }
            let words = s.split(separator: " ")
            // Unpunctuated transcripts arrive as one long run: read them in 30-word pieces.
            for start in stride(from: 0, to: words.count, by: 30) {
                let piece = words[start..<min(start + 30, words.count)]
                guard piece.count >= 5 else { continue }
                let text = piece.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if text.contains(aside) || (piece.count < 12 && text.contains(navigation)) { continue }
                let known = piece.filter { w in
                    let t = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
                    return t.allSatisfy(\.isNumber) || english?.contains(t) == true
                }.count
                if Double(known) / Double(piece.count) >= 0.8 { out.append(text.prefix(1).uppercased() + text.dropFirst()) }
            }
        }
        return out
    }

    // MARK: AI (map-reduce: the on-device model reads ~4k tokens per session, a sermon is 5–60k characters)

    @available(macOS 26, *)
    private static func aiDraft(_ sentences: [String], transcript: String, passages: [Passage], into notes: inout SermonNotes,
                                progress: @escaping @Sendable (String) -> Void) async throws {
        let chunks = chunk(sentences, maxChars: 3500)
        var parts: [ChunkDigest] = [], quotes: [String] = [], lastError: Error?
        let lower = transcript.lowercased()
        for (i, part) in chunks.enumerated() {
            progress("Reading part \(i + 1) of \(chunks.count)…")
            // A stretch the safety filter trips on (Bible stories have battles and blood) is retried as two halves,
            // so one sensitive passage doesn't drop the whole part.
            let mid = part.count / 2
            for piece in [part] + (part.count > 3 ? [Array(part[..<mid]), Array(part[mid...])] : []) {
                do {
                    let d = try await digest(piece.joined(separator: ". "))
                    parts.append(d)
                    // Only quotes that really are in the transcript.
                    let q = d.quote.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ").union(.punctuationCharacters))
                    if q.split(separator: " ").count >= 6, !q.contains(navigation), lower.contains(q.lowercased()) { quotes.append(q) }
                    if piece.count == part.count { break }      // whole part read: no halves needed
                } catch {
                    if Task.isCancelled { throw error }
                    lastError = error       // the error type differs between macOS versions, so catch all
                }
            }
        }
        guard !parts.isEmpty else { throw lastError ?? CocoaError(.featureUnsupported) }
        progress("Writing notes…")
        if let q = quotes.filter({ $0.count < 200 }).max(by: { $0.count < $1.count }) { notes.summary = "\n\n“\(q)”" }
        var combined = parts.map { "\($0.topic):\n" + $0.points.map { "- \($0)" }.joined(separator: "\n") }.joined(separator: "\n\n")
        if combined.count > 6000 {      // very long sermons: condense the digests once more so the final step fits
            let session = LanguageModelSession(instructions: "You condense notes taken on a sermon without adding anything new.")
            let d = try await session.respond(to: "Condense these notes into the sermon's main teaching:\n\n\(combined)", generating: ChunkDigest.self, options: GenerationOptions(sampling: .greedy)).content
            combined = d.points.map { "- \($0)" }.joined(separator: "\n")
        }
        let main = passages.prefix(4).map(\.label)
        let instructions = """
            You write clear sermon notes for a church congregation from notes taken while listening. \
            Use only what is in the notes; do not add Bible verses, stories or ideas that are not there.
            """
        let prompt = "Notes taken on one sermon, in order:\n\n\(combined)\n\n"
            + (main.isEmpty ? "" : "Scripture shown during the sermon: \(main.joined(separator: "; ")).\n\n")
            + "Write the sermon notes."
        // The small model occasionally refuses a harmless request: try again greedily, then fall back to the part digests.
        for options in [GenerationOptions(temperature: 0.3), GenerationOptions(sampling: .greedy)] {
            do {
                let draft = try await LanguageModelSession(instructions: instructions).respond(to: prompt, generating: NotesDraft.self, options: options).content
                notes.title = draft.title.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ."))
                notes.summary = draft.bigIdea + notes.summary
                notes.keyPoints = draft.keyPoints.map { "\($0.heading.trimmingCharacters(in: .punctuationCharacters)): \($0.explanation)" }
                notes.applications = draft.applications
                notes.questions = draft.questions
                return
            } catch {
                if Task.isCancelled { throw error }
            }
        }
        notes.title = parts[0].topic.prefix(1).uppercased() + parts[0].topic.dropFirst()
        notes.summary = parts.map(\.topic).joined(separator: "; ") + "." + notes.summary
        notes.keyPoints = parts.map { "\($0.topic): \($0.points.joined(separator: " "))" }
    }

    @available(macOS 26, *)
    private static func digest(_ text: String) async throws -> ChunkDigest {
        let session = LanguageModelSession(instructions: """
            You help a church write notes on a sermon. The text is an automatic speech transcript with recognition \
            errors and the preacher's asides (jokes, announcements, instructions to the media team) — ignore those. \
            Report only what the preacher teaches; never add ideas, stories or Bible verses that are not in the text.
            """)
        return try await session.respond(to: "Transcript excerpt:\n\n\(text)", generating: ChunkDigest.self, options: GenerationOptions(sampling: .greedy)).content
    }

    private static func chunk(_ sentences: [String], maxChars: Int) -> [[String]] {
        var chunks: [[String]] = [], current: [String] = [], size = 0
        for s in sentences {
            if size + s.count > maxChars, !current.isEmpty { chunks.append(current); current = []; size = 0 }
            current.append(s); size += s.count + 2
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    // MARK: Fallback (no Apple Intelligence): the most representative sentences and theme words

    private static let generic: Set<String> = ["god", "lord", "jesus", "christ", "people", "thing", "know", "going", "say", "said",
        "today", "really", "want", "come", "came", "give", "right", "good", "make", "way", "time", "see", "tell", "get", "got",
        "go", "because", "how", "why", "where", "some", "something", "many", "much", "even", "only", "every", "everybody",
        "everyone", "look", "take", "well", "think", "need", "actually", "says", "chapter", "verse", "bible", "read", "unto",
        "dont", "cant", "didnt", "doesnt", "thats", "youre", "theyre", "were", "yeah", "gonna", "thank", "father", "lets", "okay",
        "things", "other", "first", "never", "always", "still", "there", "being", "said", "shall", "thou", "thee", "thy", "into",
        "person", "year", "point", "week", "kind", "part", "number", "place", "life", "word", "name", "everything", "anything", "nothing"]

    /// Content words, unstemmed so they can go in a title.
    private static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter { $0.count > 3 && !generic.contains($0) && !SemanticIndex.stop.contains($0) })
    }

    private static func extractive(_ sentences: [String], main: String?, into notes: inout SermonNotes) {
        let pool = sentences.filter { (8...35).contains($0.split(separator: " ").count) }
        var freq: [String: Double] = [:]
        for s in pool { for w in words(s) { freq[w, default: 0] += 1 } }
        // Theme words: the sermon's most frequent nouns (by lemma, so "promises" counts as "promise").
        var nouns: [String: Int] = [:]
        let joined = pool.joined(separator: ". ")
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma]); tagger.string = joined
        tagger.enumerateTags(in: joined.startIndex..<joined.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            let lemma = (tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? String(joined[range])).lowercased()
            if tag == .noun, !words(lemma).isEmpty { nouns[lemma, default: 0] += 1 }
            return true
        }
        let themes = nouns.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.prefix(3).map(\.key)
        // Sentence score: how much of the sermon's vocabulary it carries; skip near-repeats of ones already picked.
        let ranked = pool.indices.sorted { a, b in score(pool[a], freq) > score(pool[b], freq) }
        var picked: [Int] = [], seen: [Set<String>] = []
        for i in ranked where picked.count < 5 {
            let t = words(pool[i])
            if seen.contains(where: { Double($0.intersection(t).count) / Double(max(1, t.count)) > 0.5 }) { continue }
            picked.append(i); seen.append(t)
        }
        let top = picked.sorted().map { pool[$0] }
        let themeTitle = themes.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        notes.title = themeTitle.isEmpty ? (main.map { "Message from \($0)" } ?? "Sermon notes")
            : themeTitle.count > 1 ? themeTitle.dropLast().joined(separator: ", ") + " & " + themeTitle.last! : themeTitle[0]
        notes.summary = "Main themes: \(themes.joined(separator: ", "))"
            + (main.map { "; main passage \($0)" } ?? "") + "."
        notes.keyPoints = top
    }

    private static func score(_ s: String, _ freq: [String: Double]) -> Double {
        let t = words(s)
        return t.reduce(0) { $0 + freq[$1, default: 0] } / Double(max(8, t.count))
    }

    // MARK: Scripture — the passages actually put on screen, merged into ranges

    struct Passage { var book: Int, chapter: Int, verses: Set<Int>, hits: Int
        var chapterLabel: String { "\(Canon.name(book)) \(chapter)" }
        var label: String {
            let v = verses.sorted()
            var runs: [String] = [], start = v[0], prev = v[0]
            for x in v.dropFirst() + [Int.max] {
                if x == prev + 1 { prev = x; continue }
                runs.append(start == prev ? "\(start)" : "\(start)-\(prev)")
                start = x; prev = x
            }
            return "\(chapterLabel):\(runs.joined(separator: ", "))"
        }
    }

    static func passages(_ refs: [VerseRef]) -> [Passage] {
        var out: [Passage] = []
        for r in refs {
            let vs = Set(r.start...max(r.start, r.end))
            if let i = out.firstIndex(where: { $0.book == r.book && $0.chapter == r.chapter }) { out[i].verses.formUnion(vs); out[i].hits += 1 }
            else { out.append(Passage(book: r.book, chapter: r.chapter, verses: vs, hits: 1)) }
        }
        // "Turn to Mark 4" shows 4:1 before the reading starts further down: drop a lone verse 1.
        for i in out.indices where out[i].verses.count > 1 && out[i].verses.contains(1) && !out[i].verses.contains(2) { out[i].verses.remove(1) }
        return out
    }
}
