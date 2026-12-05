import Foundation
import SQLite3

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
    var bookNames: [Int: String] = [:]         // the translation's own book names (e.g. Telugu), when it has them

    /// "John 3:16", or "యోహాను సువార్త 3:16" for a translation that names its books.
    func label(_ ref: VerseRef) -> String {
        guard let name = bookNames[ref.book] else { return ref.label }
        let base = "\(name) \(ref.chapter):\(ref.start)"
        return ref.end > ref.start ? "\(base)-\(ref.end)" : base
    }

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
    var bookNames: [Int: String] = [:]
    private var book = 0, chapter = 0, verse = 0, bookCount = 0
    private var buffer = ""
    private var inVerse = false
    private var skipDepth = 0                  // inside a footnote/style run whose text isn't part of the verse

    private static let bookTags: Set<String> = ["BIBLEBOOK", "book", "b"]
    private static let chapterTags: Set<String> = ["CHAPTER", "chapter", "c"]
    private static let verseTags: Set<String> = ["VERS", "verse", "v"]
    private static let skipTags: Set<String> = ["NOTE", "STYLE", "note"]

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        if Self.skipTags.contains(el) { skipDepth += 1; return }
        if el == "XMLBIBLE" { name = a["biblename"] ?? name }
        else if el == "bible" { name = a["translation"] ?? name }
        else if Self.bookTags.contains(el) {
            bookCount += 1
            book = Int(a["bnumber"] ?? a["number"] ?? "") ?? bookCount
            // English files name books in English; only keep names in another script (Telugu etc.).
            if let n = a["bname"], n.unicodeScalars.contains(where: { $0.value > 0x24F }) { bookNames[book] = n }
        } else if Self.chapterTags.contains(el) {
            chapter = Int(a["cnumber"] ?? a["number"] ?? a["n"] ?? "") ?? 0
        } else if Self.verseTags.contains(el) {
            verse = Int(a["vnumber"] ?? a["number"] ?? a["n"] ?? "") ?? 0
            buffer = ""
            inVerse = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inVerse, skipDepth == 0 { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        if Self.skipTags.contains(el) { skipDepth = max(0, skipDepth - 1); return }
        guard Self.verseTags.contains(el), inVerse else { return }
        inVerse = false
        var text = BibleLoader.clean(buffer)
        // Some files run a psalm superscription into the verse ("DAVID.The LORD…").
        text = text.replacingOccurrences(of: #"([A-Z]{2}\.)([A-Z][a-z])"#, with: "$1 $2", options: .regularExpression)
        if book > 0, chapter > 0, verse > 0, !text.isEmpty {
            verses[book, default: [:]][chapter, default: [:]][verse] = text
        }
    }
}

enum BibleLoader {
    /// Credit lines the bundled Bibles' licences ask for (NOTICE has the full list).
    static let credits: [String: String] = [
        "TEL-IRV": "© 2017, 2019 Bridge Connectivity Solutions · CC BY-SA 4.0 · ebible.org/tel2017",
    ]

    private static let shortNames: [String: String] = [
        "amp_2001": "AMP",
        "the holy bible, new international version®": "NIV",
        "telov": "TELUGU",
        "erv-te": "TEL ERV",
    ]

    /// `VC_BIBLETEST`: every file in `<resources>/Bibles` and `<resources>/Index` is on Bibles/ALLOWED.txt (no commercial
    /// text, nor an index built from one, can ship), and every listed Bible loads as a whole Bible.
    static func allowlistTest(resources: URL) -> Bool {
        let fm = FileManager.default, bibles = resources.appendingPathComponent("Bibles")
        guard let list = try? String(contentsOf: bibles.appendingPathComponent("ALLOWED.txt"), encoding: .utf8) else {
            print("bibletest: no Bibles/ALLOWED.txt in \(resources.path)"); return false
        }
        let allowed = Set(list.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { $0.split(separator: "\t").first.map(String.init) })
        var ok = true
        for dir in ["Bibles", "Index"] {
            let files = (try? fm.contentsOfDirectory(atPath: resources.appendingPathComponent(dir).path)) ?? []
            if files.isEmpty { print("bibletest: \(dir) is empty or missing"); ok = false }
            for f in files where !f.hasPrefix(".") && !allowed.contains(f) { print("bibletest: NOT ALLOWED \(dir)/\(f)"); ok = false }
        }
        for f in allowed where f.hasSuffix(".xml") {
            let n = load(bibles.appendingPathComponent(f))?.flat.count ?? 0
            if n < 30000 { print("bibletest: \(f) has \(n) verses"); ok = false }
        }
        return ok
    }

    /// Collapses whitespace and drops the "౹" verse-end mark some Telugu files carry.
    static func clean(_ raw: String) -> String {
        raw.replacingOccurrences(of: "౹", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func load(_ url: URL) -> Translation? {
        let stem = url.deletingPathExtension().lastPathComponent
        let id = shortNames[stem.lowercased()] ?? stem.uppercased()
        if ["sqlite3", "sqlite"].contains(url.pathExtension.lowercased()) { return loadMyBible(url, id: id) }

        guard let parser = XMLParser(contentsOf: url) else { return nil }
        let delegate = BibleXMLParser()
        parser.delegate = delegate
        guard parser.parse(), !delegate.verses.isEmpty else { return nil }
        var tr = make(id: id, name: delegate.name, verses: delegate.verses)
        tr.bookNames = delegate.bookNames
        return tr
    }

    private static func make(id: String, name: String, verses: [Int: [Int: [Int: String]]]) -> Translation {
        var flat: [VerseEntry] = []
        for book in verses.keys.sorted() {
            for chapter in verses[book]!.keys.sorted() {
                let chapterVerses = verses[book]![chapter]!
                for v in chapterVerses.keys.sorted() {
                    let text = chapterVerses[v]!
                    flat.append(VerseEntry(ref: VerseRef(book: book, chapter: chapter, start: v),
                                           text: text, lower: text.lowercased()))
                }
            }
        }
        return Translation(id: id, name: name.isEmpty ? id : name, verses: verses, flat: flat)
    }

    /// MyBible (.SQLite3) modules: `verses(book_number, chapter, verse, text)`, books numbered 10, 20, … in canon order.
    private static func loadMyBible(_ url: URL, id: String) -> Translation? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        func rows(_ sql: String, _ each: (OpaquePointer) -> Void) {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW { each(stmt) }
        }
        func text(_ stmt: OpaquePointer, _ col: Int32) -> String {
            sqlite3_column_text(stmt, col).map { String(cString: $0) } ?? ""
        }
        var name = ""
        rows("SELECT value FROM info WHERE name = 'description'") { name = text($0, 0) }
        var bookIndex: [Int: Int] = [:], bookNames: [Int: String] = [:]
        rows("SELECT book_number, long_name FROM books ORDER BY book_number") { stmt in
            let n = bookIndex.count + 1
            bookIndex[Int(sqlite3_column_int(stmt, 0))] = n
            let long = text(stmt, 1)
            if long.unicodeScalars.contains(where: { $0.value > 0x24F }) { bookNames[n] = long }
        }
        var verses: [Int: [Int: [Int: String]]] = [:]
        rows("SELECT book_number, chapter, verse, text FROM verses") { stmt in
            guard let book = bookIndex[Int(sqlite3_column_int(stmt, 0))] else { return }
            // Drop editorial notes ("<n>[This verse may not be…]</n>") and any other markup.
            let raw = text(stmt, 3)
                .replacingOccurrences(of: #"<(n|f|S)>.*?</\1>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            let clean = clean(raw)
            guard !clean.isEmpty else { return }
            verses[book, default: [:]][Int(sqlite3_column_int(stmt, 1)), default: [:]][Int(sqlite3_column_int(stmt, 2))] = clean
        }
        guard !verses.isEmpty else { return nil }
        var tr = make(id: id, name: name, verses: verses)
        tr.bookNames = bookNames
        return tr
    }

    /// The operator's folder first, then the public-domain Bibles shipped inside the app (so a fresh install
    /// works before any Bibles are added); a translation in the folder wins over the bundled copy.
    /// Also returns the names of Bible files in the folder that could not be read, so Settings can say so.
    static func loadAll(in folder: URL) -> (translations: [Translation], failed: [String]) {
        func files(_ dir: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["xml", "sqlite3", "sqlite"].contains($0.pathExtension.lowercased()) }
        }
        var out: [Translation] = [], failed: [String] = []
        for url in files(folder) {
            if let tr = load(url) { out.append(tr) } else { failed.append(url.lastPathComponent); Log.write("couldn't read Bible file \(url.lastPathComponent)") }
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Bibles") {
            for tr in files(bundled).compactMap(load) where !out.contains(where: { $0.id == tr.id }) { out.append(tr) }
        }
        return (out.sorted { $0.id < $1.id }, failed.sorted())
    }
}
