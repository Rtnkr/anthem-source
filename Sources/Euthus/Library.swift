import Foundation

struct Song: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = "New song"
    var author = ""
    var key: String?
    var ccli: String?
    /// Sections separated by a blank line. A first line ending in ":" (e.g. "Chorus:") labels the section.
    var lyrics = ""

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
    private var loaded = false

    init() {
        songs = load("songs.json") ?? []
        decks = load("decks.json") ?? []
        plans = load("plans.json") ?? [:]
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
