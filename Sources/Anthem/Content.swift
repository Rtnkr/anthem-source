import Foundation

struct Slide: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case title, point, verse, text, lyric, word, media, countdown }
    var id = UUID()
    var kind: Kind
    var title: String
    var body: String = ""
    var ref: VerseRef?
    /// Song slides: the ChordPro lines (chords kept) for the stage screen, and the section they belong to.
    var chords: String? = nil
    var section: String? = nil
    /// Media slides: a picture or video file (absolute path); videos play with sound unless muted.
    var media: String? = nil
    var muted: Bool? = nil
    var loop: Bool? = nil
    /// Media slides: the lower-third twin (usually a transparent PNG) that keyed outputs show instead of nothing.
    var keyMedia: String? = nil
    /// Countdown slides: the moment it counts down to.
    var until: Date? = nil
}

/// What an output is showing right now.
enum LiveContent: Equatable, Codable {
    case verse(VerseRef)
    case slide(Slide)

    var key: String {
        switch self {
        case .verse(let r): return "v-\(r.label)"
        case .slide(let s): return "s-\(s.id)"
        }
    }
}

struct SermonNotes: Codable, Equatable {
    var title = ""
    var summary = ""
    var keyPoints: [String] = []
    var applications: [String] = []
    var questions: [String] = []
    var scriptures: [String] = []
    var generatedByAI = false
    var generatedAt = Date()
}

struct SermonSession: Identifiable, Codable {
    struct Reference: Codable, Identifiable { var id = UUID(); var ref: VerseRef; var at: Date }

    var id = UUID()
    var title: String
    var started = Date()
    var transcript = ""
    var references: [Reference] = []
    var notes: SermonNotes?
    var slides: [Slide] = []
}

@MainActor
enum SessionStore {
    static var dir: URL {
        let d = AppPaths.supportDir.appendingPathComponent("Sessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func loadAll() -> [SermonSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(SermonSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.started > $1.started }
    }

    static func save(_ s: SermonSession) {
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: dir.appendingPathComponent("\(s.id).json")) }
    }

    static func delete(_ s: SermonSession) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(s.id).json"))
    }
}
