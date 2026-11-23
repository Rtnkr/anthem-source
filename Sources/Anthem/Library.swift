import Foundation

struct Song: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = "New song"
    var author = ""
    var key: String?
    var ccli: String?
    /// Sections separated by a blank line. A first line ending in ":" (e.g. "Chorus:") labels the section.
    var lyrics = ""
    /// Song order, Proclaim's "arrangement": "Verse 1, Chorus, Verse 2, Chorus, Blank". Used when `useArrangement` is on.
    var arrangement: String?
    var useArrangement: Bool?
    /// Lyric lines per slide: nil = 2, 0 = each blank-line block as one slide.
    var linesPerSlide: Int?
    /// Long lyric lines are split in two so the words can be big (nil = on).
    var splitLongLines: Bool?

    /// The slides as they go on screen: in song order when one is set and ticked, else as written.
    var slides: [Slide] {
        let written = ChordPro.slides(lyrics, title: title, lines: linesPerSlide ?? 2, split: splitLongLines == false ? 0 : 32)
        let order = (arrangement ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard useArrangement == true, !order.isEmpty else { return written }
        // Each section is its first run of slides, so a chorus written out twice is not doubled.
        var runs: [String: [Slide]] = [:], closed = Set<String>(), previous: String?
        for slide in written {
            let key = (slide.section ?? "").lowercased()
            if let p = previous, p != key { closed.insert(p) }
            if !closed.contains(key) { runs[key, default: []].append(slide) }
            previous = key
        }
        return order.flatMap { name -> [Slide] in
            if name.lowercased() == "blank" { return [Slide(kind: .lyric, title: title, body: "", section: "Blank")] }
            return (runs[name.lowercased()] ?? []).map { var c = $0; c.id = UUID(); return c }
        }
    }

    /// Section names in the order written, for the song-order chips.
    var sectionNames: [String] {
        var seen = Set<String>()
        return ChordPro.slides(lyrics, title: title).compactMap(\.section).filter { seen.insert($0.lowercased()).inserted }
    }

    struct Section: Identifiable { let id = UUID(); let label: String; let text: String }

    var sections: [Section] {
        lyrics.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .enumerated().map { i, block in
                var lines = block.components(separatedBy: "\n")
                var label = "Section \(i + 1)"
                if let first = lines.first, first.hasSuffix(":"), lines.count > 1 {
                    label = String(first.dropLast()); lines.removeFirst()
                }
                return Section(label: label, text: lines.joined(separator: "\n"))
            }
    }
}

struct Deck: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var slides: [Slide] = []
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published var songs: [Song] = [] { didSet { save(songs, "songs.json") } }
    @Published var decks: [Deck] = [] { didSet { save(decks, "decks.json") } }
    @Published var plans: [String: [ServiceItem]] = [:] { didSet { save(plans, "plans.json") } }
    /// The operator's name for a service ("Guided prayer and worship"), keyed like `plans`.
    @Published var planNames: [String: String] = [:] { didSet { save(planNames, "plan-names.json") } }
    private var loaded = false

    init() {
        songs = load("songs.json") ?? []
        decks = load("decks.json") ?? []
        plans = load("plans.json") ?? [:]
        planNames = load("plan-names.json") ?? [:]
        loaded = true
        if decks.isEmpty {
            decks = [Deck(title: "Announcements", slides: [
                Slide(kind: .title, title: "Welcome", body: "We're glad you're here"),
                Slide(kind: .text, title: "This week", body: "Add your announcements here"),
            ])]
        }
    }

    private func url(_ name: String) -> URL { AppPaths.supportDir.appendingPathComponent(name) }
    private func load<T: Decodable>(_ name: String) -> T? { AppPaths.loadJSON(T.self, from: url(name)) }
    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard loaded, let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(name), options: .atomic)
    }
}
