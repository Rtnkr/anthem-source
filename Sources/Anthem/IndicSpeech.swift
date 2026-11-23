import Foundation

/// Speech in an Indian language arrives romanized and spelt differently each time: Apple's te-IN recogniser writes
/// "yohaan suvaartha moodava adhyaayamu padahaarava vachanamu" for యోహాను సువార్త మూడవ అధ్యాయము పదహారవ వచనము.
/// `map` turns those words into the English tokens the reference parser already reads ("john chapter 3 verse 16"),
/// so every rule there (follow-ups, ranges, chapter-only, commands) works for them unchanged.
enum IndicSpeech {
    struct Lexicon {
        var books: [(key: String, tokens: [String])] = []     // first word of the book's name → English name tokens
        var numbers: [(stem: String, value: Int, kind: Kind)] = []
        var chapter: [String] = [], verse: [String] = []       // key prefixes
        var from: [String] = [], until: [String] = []
        var next: [String] = [], previous: [String] = []
        var fillers: Set<String> = []                          // dropped ("suvartha": gospel)
        var teenEndings: [(stem: String, value: Int)] = []
        var ordinalOnly: [(key: String, value: Int)] = []     // whole-word ordinals whose stem would be ambiguous     // second half of a split teen ("haru" in pada-haru, 16)
    }
    enum Kind { case unit, ten, hundred }

    /// The lexicon for a recogniser locale, or nil for languages read as English.
    static func lexicon(for localeID: String) -> Lexicon? {
        localeID.hasPrefix("te") ? telugu : nil
    }

    // MARK: Sound keys

    /// Spelling-insensitive form of a word: Telugu script and romanized spellings of it meet in one key.
    static func key(_ word: String) -> String {
        var out = norm(word)
        // Words end in a vowel the recogniser often drops ("yohanu" / "yohaan").
        while out.count > 3, let l = out.last, "aeiou".contains(l) { out.removeLast() }
        return out
    }

    /// `key` without dropping the final vowels (for prefixes like "adhyaay…").
    static func norm(_ word: String) -> String {
        var w = word.lowercased()
        if w.unicodeScalars.contains(where: { (0x0900...0x0DFF).contains($0.value) }) {
            w = w.applyingTransform(StringTransform("Any-Latin"), reverse: false) ?? w
        }
        w = (w.applyingTransform(.stripDiacritics, reverse: false) ?? w).filter { $0.isLetter || $0.isNumber }
        // Sounds romanized either way: ఊ "oo"/"u", ద/త "d"/"t", వ heard as "b" ("bachanam"), ఫ "ph"/"f".
        for (a, b) in [("oo", "u"), ("ee", "i"), ("ph", "f"), ("w", "v"), ("z", "j"), ("q", "k"), ("d", "t"), ("b", "v")] {
            w = w.replacingOccurrences(of: a, with: b)
        }
        let chars = Array(w)
        var out = ""
        for (i, c) in chars.enumerated() {
            let prevVowel = out.last.map { "aeiou".contains($0) } ?? false
            let nextVowel = i + 1 < chars.count && "aeiou".contains(chars[i + 1])
            if c == "h", out.last != nil, !prevVowel { continue }      // th/dh/ch/bh: aspiration, written or dropped at will
            if c == "h" || c == "y", prevVowel, nextVowel { continue }  // "yohaan"/"yoan", "mattayi"/"mattai"
            if c == out.last { continue }                               // kk, tt, aa
            out.append(c)
        }
        return out
    }

    /// Consonants only: long names keep their shape when vowels are misheard ("karantieevulaku" ≈ "korinthiyulaku").
    private static func skeleton(_ k: String) -> String { k.filter { !"aeiouy".contains($0) } }

    /// A number word's core: ordinal "-va" and trailing vowels gone ("moodava", "mudu" → "mud").
    private static func stems(_ k: String) -> [String] {
        func bare(_ s: String) -> String {
            var s = s
            while s.count > 2, let l = s.last, "aeiouy".contains(l) { s.removeLast() }
            return s
        }
        var out = [bare(k)]
        if k.count > 3, k.hasSuffix("v") { out.append(bare(String(k.dropLast()))) }
        return out
    }

    private static func close(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let n = min(a.count, b.count)
        guard n >= 6, a.first == b.first else { return false }      // 5 letters is too few: "manaku" (to us) ≈ "malaki"
        return EditDistance.between(a, b) <= (n >= 8 ? 2 : 1)
    }

    /// A book name heard as `k`: close spelling, or for long names the same consonants give or take one.
    private static func bookMatch(_ k: String, _ lex: Lexicon, strict: Bool = false) -> [String]? {
        guard k.count >= 3 else { return nil }
        if let b = lex.books.first(where: { close(k, $0.key) }) { return b.tokens }
        let sk = skeleton(k)
        guard sk.count >= 5 else { return nil }
        return lex.books.first { b in
            let bs = skeleton(b.key)
            // A vowel-initial word is never a consonant-initial book ("ఉన్నాయట వాటిలో", unnaayata vaatilo, is not Judges).
            let vowelStart = { (s: String) in s.first.map { "aeiou".contains($0) } ?? false }
            // Two everyday words run together must also start like the book: "vaallu manaku" (they, to us) is not Philemon.
            return bs.count >= 5 && vowelStart(k) == vowelStart(b.key) && EditDistance.between(sk, bs) <= 1 && (!strict || k.first == b.key.first)
        }?.tokens
    }

    // MARK: Mapping

    /// Spellings IndicConformer gave real sermons' book names, trusted only where a number follows ("సాతుల 3 12").
    private static let heardAs: [String: Int] = Dictionary(uniqueKeysWithValues: [
        ("మత్తేశ", 40), ("మత్తేయ", 40), ("సాతుల", 20), ("సామతుల", 20), ("సామంతుల", 20), ("యహోశవా", 6), ("యహోశివా", 6), ("యహోష్వా", 6),
        ("ద్వితీయపదేశకారను", 5), ("ద్వితయపేశ", 5), ("ఎబ్రిల్", 58), ("హెబ్రీల", 58), ("ఏవేలు", 29), ("లుకాసు", 42),
        ("కీడతన", 19), ("కీడ్తన", 19), ("ఓషియా", 28), ("హోష", 28),
    ].map { (norm($0.0), $0.1) })
    private static func english(_ book: Int) -> [String] {
        let e = Canon.data[book - 1].name.lowercased()
        return (e.first?.isNumber == true ? String(e.dropFirst(2)) : e).split(separator: " ").map(String.init)
    }

    /// Everyday words whose sound key equals a book's: "maata" (word) shortens like "mattayi" (Matthew).
    private static let notBooks: Set<String> = Set(["maata", "maatalu", "maataku"].map(norm))

    /// `growing`: the text is a live partial, whose last word may still be spelling out a longer number
    /// ("pada…" is 10 on its way to "padamoodava", 13), so a number word at the very end waits for the next word.
    static func map(_ t: [String], _ lex: Lexicon, growing: Bool = false) -> [String] {
        var t = t
        if growing, let last = t.last, last != ReferenceParser.boundary,
           Int(last) != nil || lex.numbers.contains(where: { n in stems(key(last)).contains { close($0, n.stem) } }) { t.removeLast() }
        return mapIndexed(t, lex).map(\.0)
    }

    /// Like `map`, for tokens that carry audio times (Parakeet): each new token keeps the time of the word it came from.
    static func mapTimed(_ t: [String], _ times: [Double], _ lex: Lexicon) -> ([String], [Double]) {
        let m = mapIndexed(t, lex)
        return (m.map(\.0), m.map { times[$0.1] })
    }

    /// The mapped tokens, each with the index of the (last) heard token it came from.
    private static func mapIndexed(_ t: [String], _ lex: Lexicon) -> [(String, Int)] {
        // Captions and Whisper write "40వ" (40th), "18లో" (in 18): the digits are the number.
        // IndicConformer glues "గ్రంథం" onto the book ("హోషగ్రథం"): the book alone is enough.
        let t = t.map { tok -> String in
            // By code points: Swift groups Telugu letters into Characters in ways that defeat hasSuffix here.
            let u = Array(tok.unicodeScalars)
            for g in ["గ్రంథం", "గ్రంధం", "గ్రథం", "గ్రంథము"].map({ Array($0.unicodeScalars) }) where u.count > g.count + 2 && Array(u.suffix(g.count)) == g {
                var out = String.UnicodeScalarView(); out.append(contentsOf: u.dropLast(g.count)); return String(out)
            }
            return tok
        }.map { tok -> String in
            guard let d = tok.first, d.isASCII, d.isNumber else { return tok }
            let digits = tok.prefix { $0.isASCII && $0.isNumber }
            return digits.count < tok.count && !tok.dropFirst(digits.count).contains(where: { $0.isASCII }) ? String(digits) : tok
        }
        func number(_ i: Int) -> (Int, Int)? {
            // A number written in digits is whole: "4 20 22" is 4, 20, 22, never 4 and 42.
            if i < t.count, let v = Int(t[i]) { return (v, 1) }
            func lookup(_ j: Int) -> (value: Int, kind: Kind)? {
                guard j < t.count, t[j] != ReferenceParser.boundary else { return nil }
                if ["అయితే", "ayite", "ayithe", "aithe"].contains(t[j].lowercased()) { return nil }   // "however", not the spelling "aithu" of 5
                if Int(t[j]) != nil { return nil }
                let k = key(t[j])
                // "ముప్పై మూడులో" (in thirty-three): a number word may carry a case ending.
                var ss = stems(k)
                for end in ["lo", "ki", "ku", "nu"] where norm(t[j]).hasSuffix(end) && k.count > end.count + 2 { ss += stems(key(String(norm(t[j]).dropLast(end.count)))) }
                // "ఆరవ" (aarava, 6th) and "అరవై" (aravai, 60) share a key; a word ending in a bare వ / "va" is the ordinal.
                let raw = t[j].lowercased()
                let ordinal = raw.unicodeScalars.last?.value == 0x0C35 || raw.hasSuffix("va")
                let order = ordinal ? Array(ss.reversed()) : ss
                if let n = order.lazy.compactMap({ st in lex.numbers.first(where: { st == $0.stem }) }).first
                    ?? order.lazy.compactMap({ st in lex.numbers.first(where: { close(st, $0.stem) }) }).first { return (n.value, n.kind) }   // exact first: "padihedo" is 17, not 15
                // Ordinal-only spellings ("idava", 5th): their bare form is another word ("idi", this).
                if k.hasSuffix("v"), let o = lex.ordinalOnly.first(where: { $0.key == k }) { return (o.value, .unit) }
                return nil
            }
            var j = i, total = 0
            if let h = lookup(j), h.kind == .hundred { total = h.value; j += 1 }
            if let d = lookup(j), d.kind == .ten { total += d.value; j += 1 }
            if let u = lookup(j), u.kind == .unit { total += u.value; j += 1 }
            // A teen heard in two words ("pada moodava" for padamoodava, 13; "pada harava" for padahaarava, 16).
            if total % 100 == 10, j < t.count, t[j] != ReferenceParser.boundary {
                let ss = stems(key(t[j]))
                if let u = lookup(j), u.kind == .unit, u.value < 10 { total += u.value; j += 1 }
                else if let e = lex.teenEndings.first(where: { e in ss.contains { $0 == e.stem } }) { total += e.value; j += 1 }
            }
            // Whisper writes the ordinal ending apart: "ఒకటి వ" (okati va, 1st).
            if j > i, j < t.count, ["వ", "va", "వది"].contains(t[j].lowercased()) { j += 1 }
            return j > i ? (total, j - i) : nil
        }
        func isKey(_ i: Int, _ prefixes: [String]) -> Bool {
            guard i < t.count else { return false }
            let k = norm(t[i])
            return prefixes.contains { k.hasPrefix($0) }
        }
        var out: [(String, Int)] = []
        func emit(_ words: [String], _ last: Int) { for w in words { out.append((w, last)) } }
        var i = 0
        while i < t.count {
            let tok = t[i]
            if tok == ReferenceParser.boundary { emit([tok], i); i += 1; continue }
            // "padahaarava vachanamu" (sixteenth verse) → "verse 16"; "moodava adhyaayamu" → "chapter 3".
            if let (n, len) = number(i) {
                let j = i + len
                // "4 nunchi 8 vachanaalu", "14 15 vachanaalu": verses 4 to 8, 14 to 15.
                if isKey(j, lex.from), let (m, l2) = number(j + 1), m > n, isKey(j + 1 + l2, lex.verse) {
                    emit(["verse", "\(n)", "to", "\(m)"], j + 1 + l2); i = j + 2 + l2; continue
                }
                if let (m, l2) = number(j), m > n, isKey(j + l2, lex.verse) {
                    emit(["verse", "\(n)", "to", "\(m)"], j + l2); i = j + l2 + 1; continue
                }
                // "103va keerthana": Psalm 103.
                if j < t.count, bookMatch(key(t[j]), lex) == ["psalms"] {
                    emit(["psalms", "\(n)"], j); i = j + 1
                    // "ముప్పై ఏడు కీర్తనలు ముప్పై ఏడు, ఏడు": the psalm number said again is not its verse.
                    if let (again, l2) = number(i), again == n { i += l2 }
                    continue
                }
                // "rendu vachanaalu chupistaa" (I'll show two verses), "enimidi vachanaallo" (in its eight verses): a count.
                if isKey(i + len, [norm("vachanaal")]) { emit(["\(n)"], i + len); i += len + 1; continue }
                // IndicConformer hears వచనం (verse) as వచ్చిన (came); after an ordinal ("పంతొమ్మిదో", 19th) it is the verse.
                if j < t.count, ["వచ్చిన", "vachina"].contains(t[j].lowercased()), let last = t[j - 1].unicodeScalars.last,
                   last.value == 0x0C4B || t[j - 1].hasSuffix("వ") || t[j - 1].lowercased().hasSuffix("o") {
                    emit(["verse", "\(n)"], j); i = j + 1; continue
                }
                if isKey(i + len, lex.chapter) { emit(["chapter", "\(n)"], i + len); i += len + 1 }
                else if isKey(i + len, lex.verse) { emit(["verse", "\(n)"], i + len); i += len + 1 }
                else { emit(["\(n)"], i + len - 1); i += len }
                continue
            }
            let k = key(tok)
            if lex.fillers.contains(k) { i += 1; continue }
            if isKey(i, lex.chapter) { emit(["chapter"], i); i += 1; continue }
            if isKey(i, lex.verse) { emit(["verse"], i); i += 1; continue }
            if isKey(i, lex.from) { emit(["to"], i); i += 1; continue }      // "16 nundi 18 varaku": 16 to 18
            if isKey(i, lex.until) { i += 1; continue }
            // "tarvaata" alone is "after that", said all the time; only "tarvaata vachanam" is the next verse.
            if isKey(i, lex.next), isKey(i + 1, lex.verse) || isKey(i + 1, lex.chapter) { emit(["next"], i); i += 1; continue }
            if isKey(i, lex.previous), isKey(i + 1, lex.verse) || isKey(i + 1, lex.chapter) { emit(["previous"], i); i += 1; continue }
            // A name the recogniser split in two ("maththa i", "karanti eevulaku"), tried first so no half is left over.
            if i + 1 < t.count, t[i + 1] != ReferenceParser.boundary, Int(t[i + 1]) == nil, number(i + 1) == nil,
               !lex.fillers.contains(key(t[i + 1])), let b = bookMatch(key(tok + t[i + 1]), lex, strict: true) { emit(b, i + 1); i += 2; continue }
            // A misspelt book ("మత్తేశ" for మత్తయి, "సాతుల" for సామెతల) is trusted when a number or chapter/verse follows it.
            // "ఒక" (one, but mostly "a") does not count.
            var nx = i + 1
            while nx < t.count, lex.fillers.contains(key(t[nx])) { nx += 1 }
            let numberFollows = nx < t.count && !["ఒక", "oka", "okka"].contains(t[nx].lowercased())
                && (number(nx) != nil || isKey(nx, lex.chapter) || isKey(nx, lex.verse))
            if !notBooks.contains(norm(tok)), let b = bookMatch(k, lex) ?? (numberFollows ? heardAs[norm(tok)].map { english($0) } : nil) {
                // "…kaku raasina modati patrika", "samuyelu modati grantham": the 1st/2nd book of that name.
                var j = i + 1, written = false
                while j < t.count, lex.fillers.contains(key(t[j])) { written = written || key(t[j]) == key("raasina"); j += 1 }
                if let (n, len) = number(j), (1...3).contains(n), Int(t[j]) == nil,
                   written || (j + len < t.count && lex.fillers.contains(key(t[j + len]))) {
                    emit(["\(n)"] + b, j + len); i = j + len; continue
                }
                // "40va adhyaayam yeshayaa grantham 31": the chapter came first; the number after the book is the verse.
                if out.count >= 2, out[out.count - 2].0 == "chapter", let ch = Int(out[out.count - 1].0) {
                    out.removeLast(2)
                    emit(b + ["chapter", "\(ch)"], i)
                    if let (v, len) = number(j), !isKey(j + len, lex.chapter), !isKey(j + len, lex.verse) { emit(["verse", "\(v)"], j + len - 1); i = j + len; continue }
                    i += 1; continue
                }
                emit(b, i); i += 1; continue
            }
            emit([tok], i)
            i += 1
        }
        return out
    }

    // MARK: Telugu

    static let telugu: Lexicon = {
        var lex = Lexicon()
        // The books as the Telugu Bible (BSI OV) names them, romanized; numbered books by their stem (ordinal said apart).
        let names = ["adikandamu", "nirgamakandamu", "leviyakandamu", "sankhyakandamu", "dvitiyopadesakandamu", "yehosuva",
                     "nyayadhipatulu", "rutu", "samuyelu", "samuyelu", "rajulu", "rajulu", "dinavrttantamulu", "dinavrttantamulu",
                     "ejra", "nehemya", "esteru", "yobu", "kirtanalu", "sametalu", "prasangi", "paramagitamu", "yesaya", "yirmiya",
                     "vilapavakyamulu", "yehejkelu", "daniyelu", "hoseya", "yovelu", "amosu", "obadya", "yona", "mika", "nahumu",
                     "habakkuku", "jephanya", "haggayi", "jekarya", "malaki", "mattayi", "marku", "luka", "yohanu", "apostalula",
                     "roma", "korinthiyulaku", "korinthiyulaku", "galatiyulaku", "ephesiyulaku", "philippiyulaku", "kolossayulaku",
                     "thessalonikayulaku", "thessalonikayulaku", "timotiki", "timotiki", "tituku", "philemonuku", "hebriyulaku",
                     "yakobu", "peturu", "peturu", "yohanu", "yohanu", "yohanu", "yuda", "prakatana"]
        func english(_ book: Int) -> [String] {
            let e = Canon.data[book - 1].name.lowercased()
            return (e.first?.isNumber == true ? String(e.dropFirst(2)) : e).split(separator: " ").map(String.init)
        }
        var seen = Set<String>()
        for (i, n) in names.enumerated() where seen.insert(key(n)).inserted {   // 1/2 Kings etc.: one entry, the stem
            lex.books.append((key(n), english(i + 1)))
        }

        // Spoken variants not in the Bible's own titles.
        for (n, book) in [("yasheya", 23), ("kirthana", 19), ("samethalu", 20), ("romiyulaku", 45), ("hebreyulaku", 58), ("korinthi", 46),
                          ("efesi", 49), ("philippi", 50), ("thessalonika", 52),
                          ("tesha", 23), ("dvitiyopadesa", 5), ("nirgama", 2), ("leviya", 3), ("sankhya", 4), ("timoti", 54), ("yahoshva", 6), ("yehoshva", 6), ("apostula", 44), ("apostalula", 44)] {      // Whisper-Telugu's usual spelling of Isaiah (యెషయా) when said fast: "తేషా"
            lex.books.append((key(n), english(book)))
        }
        let numbers: [(Int, Kind, [String])] = [
            (1, .unit, ["okati", "okka", "okkati", "modati", "modatidi"]), (2, .unit, ["rendu", "rende"]), (3, .unit, ["mudu", "muru"]),
            (4, .unit, ["nalugu", "nalgu"]), (5, .unit, ["aidu", "ayidu", "aithu"]), (6, .unit, ["aru"]), (7, .unit, ["edu"]),
            (8, .unit, ["enimidi", "enmidi"]), (9, .unit, ["tommidi"]), (10, .unit, ["padi"]), (11, .unit, ["padakondu"]),
            (12, .unit, ["pannendu", "pandrendu"]), (13, .unit, ["padamudu"]), (14, .unit, ["padnalugu", "padanalugu"]),
            (15, .unit, ["padihenu", "padihaenu"]), (16, .unit, ["padaharu", "padiyaru"]), (17, .unit, ["padihedu"]),
            (18, .unit, ["padhenimidi", "padenimidi"]), (19, .unit, ["pantommidi"]),
            (20, .ten, ["iravai", "iruvai", "irai"]), (30, .ten, ["muppai"]), (40, .ten, ["nalabhai", "nalubhai"]), (50, .ten, ["yabhai", "ebhai"]),
            (60, .ten, ["aravai"]), (70, .ten, ["debbai"]), (80, .ten, ["enabhai"]), (90, .ten, ["tombhai"]),
            (100, .hundred, ["vanda", "nuru", "nuta", "nutha"]),
        ]
        for (v, kind, words) in numbers { for w in words { lex.numbers.append((stems(key(w))[0], v, kind)) } }
        lex.ordinalOnly = [("idava", 5)].map { (key($0.0), $0.1) }
        lex.teenEndings = [("kondu", 1), ("haru", 6), ("henu", 5), ("hedu", 7)].map { (stems(key($0.0))[0], $0.1) }
        lex.chapter = ["adhya"].map(norm)
        lex.verse = ["vachan"].map(norm)
        lex.from = ["nund", "nunch"].map(norm)
        lex.until = ["varak"].map(norm)
        lex.next = ["tarvat", "taruvat", "taravat"].map(norm)
        lex.previous = ["mundat", "venak"].map(norm)
        lex.fillers = Set(["suvarta", "suvartha", "suvaru", "varta", "vartha", "patrika", "pustakam", "grantham", "granthamu", "gram", "grandham", "karyalu", "karyamulu", "raasina"].map(key))
        return lex
    }()

    /// Self-check of the mapping on recogniser output seen on a real Mac; runs under VC_INDICTEST.
    static func selfTest() -> Bool {
        let cases = [
            ("yohaan suvaartha moodava adhyaayamu padahaarava vachanamu", "john chapter 3 verse 16"),
            ("yohaanu moodu adhyaayam padaharu vachanam", "john chapter 3 verse 16"),
            ("kirtanalu iravai moodava adhyaayamu okatava vachanamu chaduvudaam", "psalms chapter 23 verse 1 chaduvudaam"),
            ("modati korinthiyulaku padamoodava adhyaayam naalugava vachanam", "1 corinthians chapter 13 verse 4"),
            ("రోమా ఎనిమిదవ అధ్యాయము ఇరవై ఎనిమిదవ వచనము", "romans chapter 8 verse 28"),
            ("tarvaata vachanam", "next verse"),
            ("kirtanalu noota pantommidava adhyaayam", "psalms chapter 119"),
            ("padahaarava vachanamu nundi padhenimidava vachanamu varaku", "verse 16 to verse 18"),
            ("yoan suvaartha moodava adhhyayamu padaharava vachan", "john chapter 3 verse 16"),
            ("modhati karanti eevulaku padamoodava adhyayamu naalugava vachanamu", "1 corinthians chapter 13 verse 4"),
            ("maththa i suvaaru aithava adhyaayamum moodava vachanamum", "matthew chapter 5 verse 3"),
            ("dilipiyulaku naalugava adhyaayamu padamoodava vachanamu", "philippians chapter 4 verse 13"),
            ("Yohanu Subarta Mudava Adhyayamu Padaharava Vachanamu.", "john chapter 3 verse 16 |"),
            ("1 corinthians pada moodava adhyayamu nalugava vachanamu", "1 corinthians chapter 13 verse 4"),
            ("john murava adhyayamu pada harava vachanamu", "john chapter 3 verse 16"),
            ("psalms irai moodava adhyayamu", "psalms chapter 23"),
            ("kirtanalu nuta panthommidava adhyaayamu nuta idava vachanamu", "psalms chapter 119 verse 105"),
            // Whisper-Telugu output from a real sermon (Telugu script, numbers as words).
            ("నలభై రెండవ అధ్యాయం తేషా గ్రంథం", "isaiah chapter 42"),
            ("ఆ 40వ అధ్యాయం యషయా గ్రంథం 31 ఇందాక", "ఆ isaiah chapter 40 verse 31 ఇందాక"),
            ("వాళ్ళు మనకు ఒక త్రోవ", "వాళ్ళు మనకు 1 త్రోవ"),
            ("ఆ తర్వాత భార్య", "ఆ తర్వాత భార్య"),
            ("మూడవ మాట 18వ వచనం", "3 మాట verse 18"),
            ("ముప్పై ఏడు కీర్తనలు ముప్పై ఏడు చూడండి ఏడు", "psalms 37 చూడండి 7"),
            ("ఒకటి వ అధ్యాయం ఇరవై తొమ్మిది నుంచి ముప్పై ఒకటి వచనాలు", "chapter 1 verse 29 to 31"),
            // IndicConformer on real sermons: rough book spellings with numbers after them.
            ("మత్తేశ వార్త ఆరు ముప్పై మూడులో ఒక మాట", "matthew 6 33 1 మాట"),
            ("సాతుల గ్రం మూడు పన్నెండు చదువు", "proverbs 3 12 చదువు"),
            ("ద్వితీయపదేశకారను ఒకటో అధ్యాయం", "deuteronomy chapter 1"),
            ("ఉదాహరణ యహోశవా గ్రంథం ఇరవై నాలుగు పదిహేనులో", "ఉదాహరణ joshua 24 15"),
            ("సాతుల", "సాతుల"),
            ("పంతొమ్మిదో వచ్చిన చూడండి హోషగ్రథం రెండు పంతొమ్మిది నీవు", "verse 19 చూడండి hosea 2 19 నీవు"),
            ("ఆయన వచ్చిన తర్వాత", "ఆయన వచ్చిన తర్వాత"),
            ("కీడతన నూట పంతొమ్మిదో కీడతన అరవై ఏడో వచ్చిన", "psalms 119 psalms verse 67"),
            ("అంటే రెండు వచనాలు చూపెడతా చూడండి", "అంటే 2 చూపెడతా చూడండి"),
            ("29 నుంచి 31 వచనాలు", "verse 29 to 31"),
            ("మత్తయి సువార్త 6 24లో", "matthew 6 24"),
            ("తిమోతికి రాసిన మొదటి పత్రికమూడునాలో", "1 timothy పత్రికమూడునాలో"),
            ("కీర్తన నలభై రెండు", "psalms 42"),
            ("నేను యాభై మూడు చదువుతున్నాను", "నేను 53 చదువుతున్నాను"),
            ("ఉన్నాయట", "ఉన్నాయట"), ("వాటిలో", "వాటిలో"), ("ఉన్నాయట వాటిలో", "ఉన్నాయట వాటిలో"), ("వాక్యభాగాలు", "వాక్యభాగాలు"),
            ("అయితే నాలుగు వాక్యభాగాలు ఉన్నాయట వాటిలో మొదటిది ఇప్పుడు మనం చూడబోయేది", "అయితే 4 వాక్యభాగాలు ఉన్నాయట వాటిలో 1 ఇప్పుడు మనం చూడబోయేది"),
            ("idi manaku telusu", "idi manaku telusu"),
            // YouTube captions of real Telugu sermons (digits, ordinal after the book, ranges, "103rd psalm").
            ("యషయా గ్రంథం 40వ అధ్యాయం 31వ వచనంలో మనకు", "isaiah chapter 40 verse 31 మనకు"),
            ("రోమా పత్రిక 4 20 22 లో", "romans 4 20 22 లో"),
            ("కొరింతీలకు రాసిన మొదటి పత్రిక 16వ అధ్యాయం 13వ వచనంలో", "1 corinthians chapter 16 verse 13"),
            ("తిమోతికి రాసిన రెండవ పత్రిక రెండవ అధ్యాయం 24 నుంచి 26 వచనాలు", "2 timothy chapter 2 verse 24 to 26"),
            ("103వ కీర్తన 13వ వచనం", "psalms 103 verse 13"),
            ("హోషియా గ్రంథం 2 18లో", "hosea 2 18"),
            ("అపోస్తుల కార్యాలు ఒకటవ అధ్యాయం నాలుగు నుంచి ఎనిమిది వచనాలు", "acts chapter 1 verse 4 to 8"),
            ("మత్తయి సువార్త ఆరవ అధ్యాయం 14 15 వచనాలు", "matthew chapter 6 verse 14 to 15"),
            ("devudu mannalanu yento preminchaadu Ayana manatho unnaadu", "devudu mannalanu yento preminchaadu ayana manatho unnaadu"),
        ]
        var ok = true
        for (heard, want) in cases {
            let got = map(ReferenceParser.tokenize(heard), telugu).joined(separator: " ")
            if got != want { ok = false }
            print("\(got == want ? "✓" : "✗") \(heard) → \(got)\(got == want ? "" : "   (want \(want))")")
        }
        return ok
    }
}
