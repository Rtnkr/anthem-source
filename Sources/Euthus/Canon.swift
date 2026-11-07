import Foundation

/// The 66-book canon with spoken/typed aliases, used for reference detection.
enum Canon {

    /// A typed prefix of a book name and whatever follows it: "joh 3 16" → (43, "3 16"), "1 sa" → (9, "").
    /// Nil when no book starts that way; the first book in canon order wins ("jo" is Joshua until "joh").
    static func completeBook(in text: String) -> (book: Int, rest: String)? {
        let q = text.lowercased().trimmingCharacters(in: .whitespaces)
            .replacing(#/^([1-3])([a-z])/#) { "\($0.1) \($0.2)" }                 // "1sa" → "1 sa"
            .replacing(#/([a-z])(\d)/#) { "\($0.1) \($0.2)" }                    // "joh3" → "joh 3"
        var words = q.split(separator: " ").map(String.init)
        // Longest run of leading words that starts a book name: "song of sol 2" → Song of Solomon, "john 3 16" → John.
        var rest: [String] = []
        while !words.isEmpty {
            let prefix = words.joined(separator: " ")
            if prefix.filter(\.isLetter).count >= 2, prefix.last?.isLetter == true,
               let i = data.firstIndex(where: { b in ([b.name] + b.aliases).contains { $0.lowercased().hasPrefix(prefix) } }) {
                return (i + 1, rest.joined(separator: " "))
            }
            rest.insert(words.removeLast(), at: 0)
        }
        return nil
    }

    /// (display name, extra aliases). Index + 1 is the book number.
    static let data: [(name: String, aliases: [String])] = [
        ("Genesis", ["gen", "ge"]),
        ("Exodus", ["exod", "exo", "ex"]),
        ("Leviticus", ["lev", "le"]),
        ("Numbers", ["num", "nu"]),
        ("Deuteronomy", ["deut", "dt", "de"]),
        ("Joshua", ["josh", "jos"]),
        ("Judges", ["judg", "jdg"]),
        ("Ruth", ["ru"]),
        ("1 Samuel", ["1 sam", "1 sa"]),
        ("2 Samuel", ["2 sam", "2 sa"]),
        ("1 Kings", ["1 kgs", "1 ki"]),
        ("2 Kings", ["2 kgs", "2 ki"]),
        ("1 Chronicles", ["1 chron", "1 chr"]),
        ("2 Chronicles", ["2 chron", "2 chr"]),
        ("Ezra", ["ezr"]),
        ("Nehemiah", ["neh", "nehemia"]),
        ("Esther", ["esth", "est"]),
        ("Job", []),
        ("Psalms", ["psalm", "ps", "psa", "pslm"]),
        ("Proverbs", ["prov", "pro", "prv", "proverb", "provo", "prove"]),
        ("Ecclesiastes", ["eccles", "eccl", "ecc", "ecclesiasties"]),
        ("Song of Solomon", ["song of songs", "songs of solomon", "song of sol", "sos"]),
        ("Isaiah", ["isa"]),
        ("Jeremiah", ["jer"]),
        ("Lamentations", ["lam"]),
        ("Ezekiel", ["ezek", "eze"]),
        ("Daniel", ["dan"]),
        ("Hosea", ["hos"]),
        ("Joel", []),
        ("Amos", []),
        ("Obadiah", ["obad", "oba"]),
        ("Jonah", ["jon"]),
        ("Micah", ["mic"]),
        ("Nahum", ["nah"]),
        ("Habakkuk", ["hab", "habakuk"]),
        ("Zephaniah", ["zeph", "zep"]),
        ("Haggai", ["hag"]),
        ("Zechariah", ["zech", "zec"]),
        ("Malachi", ["mal"]),
        ("Matthew", ["matt", "mt"]),
        ("Mark", ["mk", "march"]),
        ("Luke", ["lk"]),
        ("John", ["jn", "joh"]),
        ("Acts", ["act", "acts of the apostles"]),
        ("Romans", ["rom", "ro"]),
        ("1 Corinthians", ["1 cor", "1 co", "1 corinthian"]),
        ("2 Corinthians", ["2 cor", "2 co", "2 corinthian"]),
        ("Galatians", ["gal", "galatian"]),
        ("Ephesians", ["eph", "ephesian"]),
        ("Philippians", ["phil", "php", "philippines", "phillipians", "philipians", "filipians", "philippian"]),
        ("Colossians", ["col", "colossian", "collosians", "colosians"]),
        ("1 Thessalonians", ["1 thess", "1 thes", "1 th"]),
        ("2 Thessalonians", ["2 thess", "2 thes", "2 th"]),
        ("1 Timothy", ["1 tim", "1 ti"]),
        ("2 Timothy", ["2 tim", "2 ti"]),
        ("Titus", ["tit"]),
        ("Philemon", ["philem", "phm"]),
        ("Hebrews", ["heb"]),
        ("James", ["jas", "jm"]),
        ("1 Peter", ["1 pet", "1 pe"]),
        ("2 Peter", ["2 pet", "2 pe"]),
        ("1 John", ["1 jn", "1 joh"]),
        ("2 John", ["2 jn", "2 joh"]),
        ("3 John", ["3 jn", "3 joh"]),
        ("Jude", []),
        ("Revelation", ["rev", "revelations", "revelation of john"]),
    ]

    static func name(_ book: Int) -> String {
        (1...data.count).contains(book) ? data[book - 1].name : "Book \(book)"
    }

    /// Token sequences (lowercased) -> book number, longest first so "1 john" beats "john".
    static let aliasList: [(tokens: [String], book: Int)] = {
        var out: [(tokens: [String], book: Int)] = []
        for (i, entry) in data.enumerated() {
            for alias in [entry.name] + entry.aliases {
                out.append((alias.lowercased().split(separator: " ").map(String.init), i + 1))
            }
        }
        return out.sorted { $0.tokens.count > $1.tokens.count }
    }()
}

extension Canon {
    /// Single- and two-word full names used for fuzzy matching of misheard book names.
    static let fuzzyNames: [(tokens: [String], book: Int)] = data.enumerated().compactMap { i, e in
        let t = e.name.lowercased().split(separator: " ").map(String.init)
        let core = t.last ?? ""
        // Names that are also everyday words ("job number 7", "a roman 5…") must be matched exactly.
        let commonWords: Set<Int> = [4, 7, 45]      // Numbers, Judges, Romans
        return core.count >= 6 && !commonWords.contains(i + 1) ? (t, i + 1) : nil
    }
}

extension Canon {
    /// A rough sound key: vowels alike, similar consonants alike (b/p, v/f, d/t, g/k/c/q, s/z/x, m/n), h/w/y dropped, doubles merged.
    static func soundKey(_ s: String) -> String {
        let map: [Character: Character] = ["b": "p", "v": "f", "d": "t", "g": "k", "c": "k", "q": "k", "z": "s", "x": "s", "m": "n",
                                           "e": "a", "i": "a", "o": "a", "u": "a"]
        var out = ""
        for ch in s.lowercased() where ch.isLetter && !"hwy".contains(ch) {
            let c = map[ch] ?? ch
            if out.last != c { out.append(c) }
        }
        return out
    }

    private static let soundKeys: [(key: String, book: Int)] = data.enumerated().compactMap { i, e in
        e.name.count >= 5 && !e.name.contains(" ") ? (soundKey(e.name), i + 1) : nil
    }
    private static let notBooks: Set<String> = ["whole", "entire", "previous", "following", "second", "third", "first", "verse", "verses",
                                                "chapter", "chapters", "same", "other", "another", "these", "those", "there", "where"]

    /// The one book whose name sounds closest to a misheard word, if it is close (about a quarter of the sounds differ at most) and
    /// clearly closer than any other.
    static func soundAlikeBook(_ word: String) -> Int? {
        guard word.count >= 5, word.allSatisfy(\.isLetter), !notBooks.contains(word) else { return nil }
        let k = soundKey(word)
        let ranked = soundKeys.map { (book: $0.book, d: Double(EditDistance.between(k, $0.key)) / Double(max(k.count, $0.key.count))) }
            .sorted { $0.d < $1.d }
        guard let best = ranked.first, best.d <= 0.26, ranked.count < 2 || ranked[1].d - best.d >= 0.1 else { return nil }
        return best.book
    }
}

enum EditDistance {
    static func between(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}
