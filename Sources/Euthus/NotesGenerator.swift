import Foundation
import FoundationModels

@available(macOS 26, *)
@Generable
struct ChunkDigest {
    @Guide(description: "3 to 6 short bullet points capturing the main ideas of this part of the sermon")
    var points: [String]
}

@available(macOS 26, *)
@Generable
struct NotesDraft {
    @Guide(description: "A short, engaging sermon title, under 10 words")
    var title: String
    @Guide(description: "A 2 to 3 sentence summary of the message")
    var summary: String
    @Guide(description: "4 to 7 key points of the sermon, each one clear sentence")
    var keyPoints: [String]
    @Guide(description: "2 to 4 practical applications for daily life")
    var applications: [String]
    @Guide(description: "3 discussion questions for a small group")
    var questions: [String]
}

enum NotesGenerator {
    static var aiAvailable: Bool {
        if #available(macOS 26, *) { return SystemLanguageModel.default.availability == .available }
        return false  // before macOS 26 there is no on-device model; notes use the basic summary below
    }

    /// Builds sermon notes from the transcript: on-device AI when available, extractive fallback otherwise.
    /// `progress` reports a short status line.
    static func generate(transcript: String, references: [VerseRef], progress: @escaping @Sendable (String) -> Void) async -> SermonNotes {
        var notes = SermonNotes()
        notes.scriptures = scriptureLabels(transcript: transcript, references: references)
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.split(separator: " ").count > 40 else {
            notes.title = "Untitled message"
            notes.summary = "Not enough transcript yet to summarise."
            return notes
        }
        if #available(macOS 26, *), aiAvailable {
            do {
                let draft = try await aiDraft(text, progress: progress)
                notes.title = draft.title
                notes.summary = draft.summary
                notes.keyPoints = draft.keyPoints
                notes.applications = draft.applications
                notes.questions = draft.questions
                notes.generatedByAI = true
                return notes
            } catch {
                progress("AI unavailable (\(error.localizedDescription)); using a basic summary.")
            }
        }
        extractive(text, into: &notes)
        return notes
    }

    // MARK: AI (map-reduce over the transcript; the on-device model has a small context window)

    @available(macOS 26, *)
    private static func aiDraft(_ text: String, progress: @escaping @Sendable (String) -> Void) async throws -> NotesDraft {
        let chunks = split(text, maxChars: 5000)
        var digests: [String] = []
        for (i, chunk) in chunks.enumerated() {
            progress("Reading part \(i + 1) of \(chunks.count)…")
            let session = LanguageModelSession(instructions: "You summarise sermon transcripts faithfully. Do not invent content.")
            let r = try await session.respond(to: "Summarise this part of a sermon transcript:\n\n\(chunk)", generating: ChunkDigest.self)
            digests.append(r.content.points.map { "- \($0)" }.joined(separator: "\n"))
        }
        progress("Writing notes…")
        var combined = digests.joined(separator: "\n")
        // If the digests themselves are too long, condense once more.
        if combined.count > 6000 {
            let session = LanguageModelSession(instructions: "You condense sermon bullet points.")
            let r = try await session.respond(to: "Condense these sermon points:\n\(combined)", generating: ChunkDigest.self)
            combined = r.content.points.map { "- \($0)" }.joined(separator: "\n")
        }
        let session = LanguageModelSession(instructions: """
            You write clear, faithful sermon notes for a church congregation from bullet points taken from the sermon. \
            Use only ideas present in the points.
            """)
        let r = try await session.respond(to: "Sermon points:\n\(combined)\n\nWrite the sermon notes.", generating: NotesDraft.self)
        return r.content
    }

    private static func split(_ text: String, maxChars: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for sentence in text.split(separator: ".", omittingEmptySubsequences: true) {
            if current.count + sentence.count > maxChars, !current.isEmpty { chunks.append(current); current = "" }
            current += sentence + "."
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    // MARK: Fallback

    private static func extractive(_ text: String, into notes: inout SermonNotes) {
        let sentences = text.split(whereSeparator: { ".!?".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.split(separator: " ").count >= 6 }
        var freq: [String: Double] = [:]
        for s in sentences { for w in SemanticIndex.terms(s) { freq[w, default: 0] += 1 } }
        let scored = sentences.enumerated().map { i, s -> (Int, Double) in
            let t = SemanticIndex.terms(s)
            return (i, t.isEmpty ? 0 : t.reduce(0) { $0 + freq[$1, default: 0] } / Double(t.count))
        }
        let top = scored.sorted { $0.1 > $1.1 }.prefix(7).sorted { $0.0 < $1.0 }.map { sentences[$0.0] }
        notes.title = "Sermon notes"
        notes.summary = top.prefix(2).joined(separator: ". ") + "."
        notes.keyPoints = Array(top)
    }

    private static func scriptureLabels(transcript: String, references: [VerseRef]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for ref in references + ReferenceParser.find(in: transcript, translation: nil) {
            if seen.insert(ref.label).inserted { out.append(ref.label) }
        }
        return out
    }
}
