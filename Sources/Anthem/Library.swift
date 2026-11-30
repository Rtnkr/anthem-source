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
    private func load<T: Decodable>(_ name: String) -> T? {
        let existed = FileManager.default.fileExists(atPath: url(name).path)
        let value = AppPaths.loadJSON(T.self, from: url(name))
        guard value == nil, existed else { return value }
        // There was a file and it didn't load: what's in memory is not the real library, so sync must not
        // pass its "missing" entries on as deletions.
        failedToLoad.insert(name)
        // Still there but unreadable (not set aside as damaged): never write over it from an empty library.
        if FileManager.default.fileExists(atPath: url(name).path) {
            protected.insert(name)
            Log.write("\(name) exists but couldn't be read; Anthem won't save over it")
        }
        return value
    }

    /// Library files that existed at launch but didn't load ("songs.json"…): sync sends no deletions for them.
    private(set) var failedToLoad: Set<String> = []
    /// Files Anthem won't save over (they couldn't be read): changes to them are not being kept. Shown to the operator.
    var unsaved: [String] {
        protected.sorted().map { ["songs.json": "Songs", "decks.json": "Slide decks", "plans.json": "Services", "plan-names.json": "Service names"][$0] ?? $0 }
    }

    /// Typing in the lyrics editor changes the library on every keystroke: saves wait for a short pause and the
    /// file is written off the main thread, so the projectors never stall on disk.
    private var pending: [String: DispatchWorkItem] = [:]
    private var protected: Set<String> = []
    private static let disk = DispatchQueue(label: "anthem.library.save")

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard loaded, !protected.contains(name) else { return }
        pending[name]?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.write(value, name) } }
        pending[name] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func write<T: Encodable>(_ value: T, _ name: String) {
        pending[name] = nil
        guard let data = try? JSONEncoder().encode(value) else { return }
        let url = url(name)
        Self.disk.async {
            do { try data.write(to: url, options: .atomic) } catch { Log.write("\(name) could not be saved: \(error)") }
        }
    }

    /// Writes anything still waiting, and waits for it (on quit).
    func flush() {
        for item in Array(pending.values) { item.perform() }
        Self.disk.sync {}
    }
}
