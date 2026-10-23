import Foundation

struct VerseRef: Hashable, Codable {
    var book: Int
    var chapter: Int
    var start: Int
    var end: Int

    init(book: Int, chapter: Int, start: Int, end: Int? = nil) {
        self.book = book
        self.chapter = chapter
        self.start = start
        self.end = max(end ?? start, start)
    }

    var label: String {
        let base = "\(Canon.name(book)) \(chapter):\(start)"
        return end > start ? "\(base)-\(end)" : base
    }
}

struct VerseEntry {
    let ref: VerseRef
    let text: String
    let lower: String
}

struct Translation: Identifiable {
    let id: String          // short label, e.g. "ESV"
    let name: String        // full name from the file
    let verses: [Int: [Int: [Int: String]]]   // book -> chapter -> verse -> text
    let flat: [VerseEntry]

    func hasChapter(_ book: Int, _ chapter: Int) -> Bool {
        verses[book]?[chapter] != nil
    }

    func hasVerse(_ book: Int, _ chapter: Int, _ verse: Int) -> Bool {
        verses[book]?[chapter]?[verse] != nil
    }

    func lastVerse(_ book: Int, _ chapter: Int) -> Int {
        verses[book]?[chapter]?.keys.max() ?? 0
    }

    func lastChapter(_ book: Int) -> Int {
        verses[book]?.keys.max() ?? 0
    }

    func verses(for ref: VerseRef) -> [(number: Int, text: String)] {
        guard let chapter = verses[ref.book]?[ref.chapter] else { return [] }
        return (ref.start...ref.end).compactMap { n in chapter[n].map { (n, $0) } }
    }

    func text(for ref: VerseRef) -> String {
        guard let chapter = verses[ref.book]?[ref.chapter] else { return "" }
        let parts = (ref.start...ref.end).compactMap { chapter[$0] }
        return parts.joined(separator: " ")
    }

    /// Verse before/after, rolling across chapter and book boundaries.
    func step(_ ref: VerseRef, by delta: Int) -> VerseRef? {
        var book = ref.book, chapter = ref.chapter
        var verse = delta > 0 ? ref.end + 1 : ref.start - 1
        if delta > 0, verse > lastVerse(book, chapter) {
            if hasChapter(book, chapter + 1) { chapter += 1 }
            else if hasChapter(book + 1, 1) { book += 1; chapter = 1 }
            else { return nil }
            verse = 1
        } else if delta < 0, verse < 1 {
            if hasChapter(book, chapter - 1) { chapter -= 1 }
            else if lastChapter(book - 1) > 0 { book -= 1; chapter = lastChapter(book) }
            else { return nil }
            verse = lastVerse(book, chapter)
        }
        guard hasVerse(book, chapter, verse) else { return nil }
        return VerseRef(book: book, chapter: chapter, start: verse)
    }

    func search(_ query: String, limit: Int = 60) -> [VerseEntry] {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return [] }
        var hits: [VerseEntry] = []
        for entry in flat where words.allSatisfy({ entry.lower.contains($0) }) {
            hits.append(entry)
            if hits.count >= limit { break }
        }
        return hits
    }
}

// MARK: - XML loading

/// Handles the three layouts found in the folder:
///  - `<XMLBIBLE biblename=…><BIBLEBOOK bnumber><CHAPTER cnumber><VERS vnumber>`
///  - `<bible translation=…><testament><book number><chapter number><verse number>`
///  - `<bible><b n="Name"><c n><v n>` (books identified by order)
private final class BibleXMLParser: NSObject, XMLParserDelegate {
    var name = ""
    var verses: [Int: [Int: [Int: String]]] = [:]
    private var book = 0, chapter = 0, verse = 0, bookCount = 0
    private var buffer = ""
    private var inVerse = false

    private static let bookTags: Set<String> = ["BIBLEBOOK", "book", "b"]
    private static let chapterTags: Set<String> = ["CHAPTER", "chapter", "c"]
    private static let verseTags: Set<String> = ["VERS", "verse", "v"]

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        if el == "XMLBIBLE" { name = a["biblename"] ?? name }
        else if el == "bible" { name = a["translation"] ?? name }
        else if Self.bookTags.contains(el) {
            bookCount += 1
            book = Int(a["bnumber"] ?? a["number"] ?? "") ?? bookCount
        } else if Self.chapterTags.contains(el) {
            chapter = Int(a["cnumber"] ?? a["number"] ?? a["n"] ?? "") ?? 0
        } else if Self.verseTags.contains(el) {
            verse = Int(a["vnumber"] ?? a["number"] ?? a["n"] ?? "") ?? 0
            buffer = ""
            inVerse = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inVerse { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        guard Self.verseTags.contains(el), inVerse else { return }
        inVerse = false
        var text = buffer.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Some files run a psalm superscription into the verse ("DAVID.The LORD…").
        text = text.replacingOccurrences(of: #"([A-Z]{2}\.)([A-Z][a-z])"#, with: "$1 $2", options: .regularExpression)
        if book > 0, chapter > 0, verse > 0, !text.isEmpty {
            verses[book, default: [:]][chapter, default: [:]][verse] = text
        }
    }
}

enum BibleLoader {
    private static let shortNames: [String: String] = [
        "amp_2001": "AMP",
        "the holy bible, new international version®": "NIV",
    ]

    static func load(_ url: URL) -> Translation? {
        guard let parser = XMLParser(contentsOf: url) else { return nil }
        let delegate = BibleXMLParser()
        parser.delegate = delegate
        guard parser.parse(), !delegate.verses.isEmpty else { return nil }

        let stem = url.deletingPathExtension().lastPathComponent
        let id = shortNames[stem.lowercased()] ?? stem.uppercased()

        var flat: [VerseEntry] = []
        for book in delegate.verses.keys.sorted() {
            for chapter in delegate.verses[book]!.keys.sorted() {
                let verses = delegate.verses[book]![chapter]!
                for v in verses.keys.sorted() {
                    let text = verses[v]!
                    flat.append(VerseEntry(ref: VerseRef(book: book, chapter: chapter, start: v),
                                           text: text, lower: text.lowercased()))
                }
            }
        }
        return Translation(id: id, name: delegate.name.isEmpty ? id : delegate.name,
                           verses: delegate.verses, flat: flat)
    }

    static func loadAll(in folder: URL) -> [Translation] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "xml" }
            .compactMap(load)
            .sorted { $0.id < $1.id }
    }
}
