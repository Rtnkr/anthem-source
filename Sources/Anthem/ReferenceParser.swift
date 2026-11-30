import Foundation
import AppKit

enum VoiceAction: String, Codable, CaseIterable, Identifiable {
    case nextVerse = "Next verse", previousVerse = "Previous verse"
    case nextChapter = "Next chapter", previousChapter = "Previous chapter"
    case clearScreen = "Clear screen", blackScreen = "Black screen"
    case nextSlide = "Next slide", previousSlide = "Previous slide"
    var id: String { rawValue }
}

struct CustomCommand: Codable, Identifiable, Equatable {
    var id = UUID()
    var phrase: String
    var action: VoiceAction
}

enum Command: Equatable {
    case action(VoiceAction)
    case switchTranslation(String)
}

struct Found {
    enum Kind { case reference(VerseRef), command(Command) }
    let kind: Kind
    let start: Int          // token index where this match begins
    let end: Int            // token index just past this match
    var chapterOnly = false // "Psalm 23" — the verse may still be coming
}

/// The chapter currently on screen; lets "from 8 onwards" or "verse 9" mean a verse of that chapter.
struct VerseContext { var book: Int; var chapter: Int }

/// Finds Bible references and voice commands in typed or spoken text.
enum ReferenceParser {
    private static let ones: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13,
        "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let ordinals: [String: String] = [
        "first": "1", "1st": "1", "second": "2", "2nd": "2", "third": "3", "3rd": "3",
    ]
    private static let verseWords: Set<String> = ["colon", "verse", "verses", "vs", "v", "ver"]   // "ver": a half-typed partial
    private static let rangeWords: Set<String> = ["to", "through", "thru", "until"]
    // "let's" arrives as "let" + "s" (the apostrophe splits it).
    private static let fillers: Set<String> = ["okay", "ok", "please", "now", "and", "so", "alright", "uh", "um", "the", "go", "to", "a", "lets", "let's",
                                               "let", "s", "us", "then", "on", "move", "turn", "next"]

    /// Splits text into lowercase tokens (numbers like "8.28" become "8 colon 28", dashes become "to").
    /// "|" marks a sentence boundary so a command can be judged against its own sentence, not the whole text.
    static let boundary = "|"
    /// Stands for the operator's main translation in a switch command ("…in English").
    static let primaryTranslation = "@primary"

    private static func rawTokens(_ text: String) -> [String] {
        var t = text.lowercased()
        // "3.16" / "3:16" is a verse; "verse 11. 1st 12" is two sentences, so the dot must sit between the digits.
        t = t.replacingOccurrences(of: #"(\d)[.:](\d)"#, with: "$1 colon $2", options: .regularExpression)
        t = t.replacingOccurrences(of: ":", with: " colon ")
        // Sentence-ending punctuation (a full stop that isn't inside a number) becomes a boundary token.
        t = t.replacingOccurrences(of: #"[.!?]+(\s|$)"#, with: " | ", options: .regularExpression)
        // Parakeet writes "twenty-nine": that hyphen joins a number, every other dash means a range ("3-5").
        t = t.replacingOccurrences(of: #"\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)-(one|two|three|four|five|six|seven|eight|nine)\b"#,
                                   with: "$1 $2", options: .regularExpression)
        for dash in ["-", "–", "—"] { t = t.replacingOccurrences(of: dash, with: " to ") }
        var out: [String] = []
        var word = ""
        func flush() { if !word.isEmpty { out.append(ordinals[word] ?? word); word = "" } }
        for ch in t {
            if ch == "|" { flush(); out.append(boundary) }
            else if ch.isLetter || ch.isNumber { word.append(ch) }
            else { flush() }
        }
        flush()
        return out
    }

    /// Recognisers often spell acronyms out: "e s v" → "esv". Each merged token keeps the time of its first letter.
    private static func mergeLetters(_ tokens: [String], _ times: [Double]) -> ([String], [Double]) {
        var out: [String] = [], outTimes: [Double] = []
        var pending: [String] = [], pendingTimes: [Double] = []
        func flush() {
            if pending.count >= 2 { out.append(pending.joined()); outTimes.append(pendingTimes[0]) }
            else { out.append(contentsOf: pending); outTimes.append(contentsOf: pendingTimes) }
            pending = []; pendingTimes = []
        }
        for (i, tok) in tokens.enumerated() {
            if tok.count == 1, tok.first!.isLetter { pending.append(tok); pendingTimes.append(times[i]) }
            else { flush(); out.append(tok); outTimes.append(times[i]) }
        }
        flush()
        return (out, outTimes)
    }

    static func tokenize(_ text: String) -> [String] {
        let raw = rawTokens(text)
        return mergeLetters(raw, [Double](repeating: 0, count: raw.count)).0
    }

    /// Like `tokenize`, for words that carry audio times: every token inherits the time of the word it came from.
    static func tokenizeTimed(_ words: [(text: String, time: Double)]) -> (tokens: [String], times: [Double]) {
        var toks: [String] = [], times: [Double] = []
        for w in words { for t in rawTokens(w.text) { toks.append(t); times.append(w.time) } }
        return mergeLetters(toks, times)
    }

    // MARK: Numbers

    private static func small(_ t: [String], _ i: inout Int) -> Int? {
        guard i < t.count else { return nil }
        if let n = Int(t[i]) { i += 1; return n }
        if let n = tens[t[i]] {
            i += 1
            if i < t.count, let o = ones[t[i]], (1...9).contains(o) { i += 1; return n + o }
            return n
        }
        if let n = ones[t[i]] { i += 1; return n }
        return nil
    }

    private static func number(_ t: [String], _ i: inout Int) -> Int? {
        var j = i
        guard let s = small(t, &j) else { return nil }
        var value = s
        if j < t.count, t[j] == "hundred", s < 10 {
            j += 1
            if j < t.count, t[j] == "and" { j += 1 }
            var k = j
            if let r = small(t, &k) { value = s * 100 + r; j = k } else { value = s * 100 }
        }
        i = j
        return value
    }

    /// Splits a run-together number like "828" into chapter 8, verse 28 using the Bible's real chapter/verse counts.
    private static func splitBlob(_ blob: String, book: Int, translation: Translation?) -> (Int, Int)? {
        guard blob.count >= 2, blob.allSatisfy(\.isNumber) else { return nil }
        if blob.count == 2, translation == nil { return nil }
        let digits = Array(blob)
        var best: (Int, Int)?
        for cut in 1..<digits.count {
            guard let c = Int(String(digits[..<cut])), let v = Int(String(digits[cut...])), c > 0, v > 0 else { continue }
            if let tr = translation {
                if tr.hasVerse(book, c, v) { best = best ?? (c, v) }       // prefer the shortest chapter that fits
            } else if cut >= digits.count - 3, v < 177, c < 151 { best = best ?? (c, v) }
        }
        return best
    }

    // MARK: Scan

    /// Scans tokens from `from`, returning references and (standalone) voice commands in order.
    static func scan(_ t: [String], from: Int = 0, translation: Translation?, aliases: [(tokens: [String], id: String)] = [],
                     custom: [CustomCommand] = [], commands: Bool = false, context: VerseContext? = nil) -> [Found] {
        var found: [Found] = []
        var context = context
        var i = from
        while i < t.count {
            if let (book, len) = matchBook(t, at: i) {
                if let (ref, end, chapterOnly) = parseRef(t, book: book, after: i + len, translation: translation) {
                    found.append(Found(kind: .reference(ref), start: i, end: end, chapterOnly: chapterOnly))
                    context = VerseContext(book: ref.book, chapter: ref.chapter)
                    i = max(end, i + 1)
                    continue
                }
                // A book with an impossible chapter ("James chapter 9"): a mishearing. Step over its number so the
                // follow-up rule can't read "chapter 9" as a chapter of the book on screen.
                var j = i + len
                if j < t.count, t[j] == "chapter" { j += 1 }
                if j < t.count, number(t, &j) != nil { i = j; continue }
            }
            // "reading chapter 3 verse 4 of my notes": not this Bible's chapter, so not its "verse 4" either — step over it all.
            if context != nil, t[i] == "chapter", !chapterStartsPhrase(t, i) {
                var j = i + 1
                if number(t, &j) != nil {
                    while j < t.count, verseWords.contains(t[j]) { j += 1 }
                    _ = number(t, &j)
                    i = j; continue
                }
            }
            // Follow-ups relative to the chapter on screen: "verse 9", "from 8 onwards", "chapter 42".
            if let ctx = context, let (ref, end, chapterOnly) = parseFollowUp(t, at: i, ctx: ctx, translation: translation) {
                found.append(Found(kind: .reference(ref), start: i, end: end, chapterOnly: chapterOnly))
                context = VerseContext(book: ref.book, chapter: ref.chapter)
                i = max(end, i + 1)
                continue
            }
            // A translation named anywhere in the sentence ("…in NIV", "switch to ESV", "put that in an IV") switches to it.
            if commands, let alias = aliases.first(where: { starts(t, $0.tokens, at: i) }),
               !languageSwitches.contains(alias.id) || endsSentence(t, after: i + alias.tokens.count) {
                found.append(Found(kind: .command(.switchTranslation(alias.id)), start: i, end: i + alias.tokens.count))
                i += alias.tokens.count
                continue
            }
            // "in"/"to" before it, possibly via "an"/"the"; "any SV" is how "in E S V" comes out.
            if commands, i > 0, ["in", "to", "into", "any"].contains(t[i - 1])
                || (i > 1 && ["a", "an", "the"].contains(t[i - 1]) && ["in", "to", "into"].contains(t[i - 2])),
               endsSentence(t, after: i + 1),
               let id = soundAlikeTranslation(t[i], ids: aliases.filter { $0.tokens.count == 1 }.map(\.id)) {
                found.append(Found(kind: .command(.switchTranslation(id)), start: i, end: i + 1))
                i += 1
                continue
            }
            if commands, let (cmd, len) = matchCommand(t, at: i, aliases: aliases, custom: custom),
               isStandalone(t, start: i, length: len, after: found.last.flatMap { if case .reference = $0.kind { $0.end } else { nil } } ?? (from > 0 ? from : nil)) {
                found.append(Found(kind: .command(cmd), start: i, end: i + len))
                i += len
                continue
            }
            i += 1
        }
        return found
    }

    static func find(in text: String, translation: Translation?) -> [VerseRef] {
        scan(tokenize(text), translation: translation).compactMap {
            if case .reference(let r) = $0.kind { return r } else { return nil }
        }
    }

    /// "to 9" / "through verse 12" after a verse: the end of the range, consuming it from `j`; else the verse itself.
    private static func rangeEnd(_ t: [String], _ j: inout Int, book: Int, chapter: Int, from verse: Int, translation: Translation?) -> Int {
        var m = j
        guard m < t.count, rangeWords.contains(t[m]) else { return verse }
        m += 1
        if m < t.count, verseWords.contains(t[m]) { m += 1 }
        if let e = number(t, &m), e > verse, translation?.hasVerse(book, chapter, e) ?? true { j = m; return e }
        return verse
    }

    private static func parseRef(_ t: [String], book: Int, after start: Int, translation: Translation?) -> (VerseRef, Int, Bool)? {
        var j = start
        if j < t.count, t[j] == "chapter" { j += 1 }
        guard j < t.count else { return nil }

        // Run-together "828" (or "56" when there is no chapter 56) straight after the book name.
        // A number that is itself a real chapter ("Psalm 131", "Psalm 119") stays the chapter, not 13:1 or 11:9.
        let asChapter = Int(t[j]).flatMap { translation?.hasChapter(book, $0) }
        let isBlob = (t[j].count >= 3 && asChapter != true) || (t[j].count == 2 && asChapter == false)
        // Someone who said the word "chapter" gave a chapter. A number that isn't one ("John chapter 29": John has 21)
        // is a mis-heard digit, not "2:9", so it reads as nothing rather than as the wrong verse.
        let saidChapter = t[start] == "chapter"
        if isBlob, !saidChapter, let (c, v) = splitBlob(t[j], book: book, translation: translation) {
            var k = j + 1
            let end = rangeEnd(t, &k, book: book, chapter: c, from: v, translation: translation)
            return (VerseRef(book: book, chapter: c, start: v, end: end), k, false)
        }
        guard let chapter = number(t, &j) else { return nil }
        if let tr = translation, !tr.hasChapter(book, chapter) { return nil }

        // "Luke chapter 3. Verse 5.": a pause between chapter and verse is still one reference, not "Luke 3" then "verse 5".
        if j + 2 < t.count, t[j] == boundary, ["verse", "verses"].contains(t[j + 1]) {
            var probe = j + 2
            if number(t, &probe) != nil { j += 1 }
        }
        var sawVerseWord = false
        while j < t.count, verseWords.contains(t[j]) { j += 1; sawVerseWord = true }
        // Recognisers sometimes write "verse" as another word: "chapter 5 or 8", "chapter 20 was 6".
        // "was" is how both recognisers most often write "verse" ("Proverbs 29 was 15"), so it counts even without "chapter".
        if !sawVerseWord, j + 1 < t.count, t[j] == "was" || (t[start] == "chapter" && ["or", "is", "as", "us", "words", "word"].contains(t[j])) {
            var probe = j + 1
            if number(t, &probe) != nil { j += 1; sawVerseWord = true }
        }
        var k = j
        if let verse = number(t, &k), translation?.hasVerse(book, chapter, verse) ?? true {
            j = k
            let end = rangeEnd(t, &j, book: book, chapter: chapter, from: verse, translation: translation)
            return (VerseRef(book: book, chapter: chapter, start: verse, end: end), j, false)
        } else if !sawVerseWord {
            return (VerseRef(book: book, chapter: chapter, start: 1), j, true)      // chapter only
        }
        return nil
    }

    private static let onwardWords: Set<String> = ["onwards", "onward", "forward"]

    /// "chapter" at the start of its phrase ("…turn to chapter 5"), not after an unknown word ("Chromicles chapter 5",
    /// "reading chapter 3 of my notes") — that word was a misheard book or another kind of chapter.
    private static func chapterStartsPhrase(_ t: [String], _ i: Int) -> Bool {
        i == 0 || t[i - 1] == boundary || fillers.contains(t[i - 1]) || ["in", "of", "at", "from", "read"].contains(t[i - 1])
    }

    private static func parseFollowUp(_ t: [String], at i: Int, ctx: VerseContext, translation: Translation?) -> (VerseRef, Int, Bool)? {
        let tok = t[i]
        func ok(_ v: Int) -> Bool { translation?.hasVerse(ctx.book, ctx.chapter, v) ?? true }
        func ref(_ v: Int, _ end: Int) -> VerseRef { VerseRef(book: ctx.book, chapter: ctx.chapter, start: v, end: end) }
        /// Optional "to 12" / "through 12" after a verse number.
        func rangeEnd(_ j: inout Int, after v: Int) -> Int {
            guard j < t.count, rangeWords.contains(t[j]) else { return v }
            var m = j + 1
            if m < t.count, verseWords.contains(t[m]) { m += 1 }
            if let e = number(t, &m), e > v, ok(e) { j = m; return e }
            return v
        }
        func skipOnward(_ j: inout Int) { if j < t.count, onwardWords.contains(t[j]) { j += 1 } }

        // "chapter 42 [verse 3]" — another chapter of the same book.
        // Only when "chapter" starts its phrase: after an unknown word ("Chromicles chapter 5") that word was a misheard
        // book, and the chapter must not land in the book on screen.
        if tok == "chapter", chapterStartsPhrase(t, i), let r = parseRef(t, book: ctx.book, after: i, translation: translation) { return r }

        // "verse 9", "verses 8 to 10", "verse 8 onwards"
        if ["verse", "verses", "vs", "ver"].contains(tok) {
            var j = i + 1
            if let v = number(t, &j), ok(v) { let e = rangeEnd(&j, after: v); skipOnward(&j); return (ref(v, e), j, false) }
        }
        // "First 12." on its own: the recogniser's favourite way of writing "verse 12" (never "1 Timothy": no book follows).
        if tok == "1", i + 1 < t.count, (i == 0 || t[i - 1] == boundary), let v = Int(t[i + 1]), ok(v),
           i + 2 >= t.count || t[i + 2] == boundary || Int(t[i + 2]) != nil || matchBook(t, at: i + 2) != nil {
            return (ref(v, v), i + 2, false)
        }
        // "from 8 onwards", "from verse 9", "starting at 7", "from 7 to 10"
        if ["from", "starting", "beginning"].contains(tok) {
            var j = i + 1
            if j < t.count, ["at", "with"].contains(t[j]) { j += 1 }
            let sawVerseWord = j < t.count && verseWords.contains(t[j]) && t[j] != "colon"
            if sawVerseWord { j += 1 }
            if let v = number(t, &j), ok(v) {
                let next = j < t.count ? t[j] : nil
                if sawVerseWord || next == nil || onwardWords.contains(next!) || rangeWords.contains(next!) {
                    let e = rangeEnd(&j, after: v); skipOnward(&j); return (ref(v, e), j, false)
                }
            }
        }
        // "8 onwards"
        var j = i
        if let v = number(t, &j), j < t.count, onwardWords.contains(t[j]), ok(v) { j += 1; return (ref(v, v), j, false) }
        return nil
    }

    /// Switches named by language ("in Telugu", "in English") — words a bilingual preacher also uses in passing
    /// ("in Telugu we say…"), so they only count at the end of a sentence.
    private static let languageSwitches: Set<String> = ["TELUGU", "TEL ERV", primaryTranslation]
    private static let trailingFillers: Set<String> = ["please", "now", "also", "too", "here", "for", "us", "me", "everyone", "bible", "version"]

    private static func endsSentence(_ t: [String], after i: Int) -> Bool {
        var j = i
        while j < t.count, trailingFillers.contains(t[j]) || fillers.contains(t[j]) { j += 1 }
        return j < t.count && t[j] == boundary
    }

    private static func starts(_ t: [String], _ phrase: [String], at i: Int) -> Bool {
        !phrase.isEmpty && i + phrase.count <= t.count && Array(t[i..<(i + phrase.count)]) == phrase
    }

    private static let numberedStems: Set<String> = ["samuel", "kings", "chronicles", "corinthians", "thessalonians", "timothy", "peter"]

    private static func matchBook(_ t: [String], at i: Int) -> (Int, Int)? {
        for alias in Canon.aliasList where i + alias.tokens.count <= t.count {
            if Array(t[i..<(i + alias.tokens.count)]) == alias.tokens { return (alias.book, alias.tokens.count) }
        }
        // "First" lost to a pause or misheard ("First. Chronicles 5", "for Chronicles chapter 5", "Corinthians 13"):
        // the numbered book still counts when a chapter follows, the first of the pair unless a number was said.
        do {
            var k = i, ordinal = "1"
            if ["for", "fast", "furst", "fist", "1", "2", "3"].contains(t[k]) {
                if Int(t[k]) != nil { ordinal = t[k] }
                k += 1
                if k < t.count, t[k] == boundary { k += 1 }
            }
            var probe = k + 1
            if k + 1 < t.count, numberedStems.contains(t[k]), t[k + 1] == "chapter" || number(t, &probe) != nil,
               let b = Canon.data.firstIndex(where: { $0.name == "\(ordinal) \(t[k].capitalized)" }) {
                return (b + 1, k - i + 1)
            }
        }
        // Misheard long names ("Philippines", "Collosians"): close enough, and only when a chapter/number follows.
        for name in Canon.fuzzyNames where i + name.tokens.count < t.count {
            let n = name.tokens.count
            let heard = t[i..<(i + n)].joined(separator: " ")
            let want = name.tokens.joined(separator: " ")
            guard heard.first == want.first, heard.count >= 5 else { continue }
            let limit = want.count >= 8 ? 2 : 1
            let next = t[i + n]
            if EditDistance.between(heard, want) <= limit, next == "chapter" || Int(next) != nil || ones[next] != nil || tens[next] != nil {
                return (name.book, n)
            }
        }
        // Badly misheard names ("Travers chapter 29 verse 13", "Hammokut 2 verse 4"): the closest-sounding book, but only
        // when a chapter AND a verse clearly follow, and only when one book is clearly closest.
        if i + 2 < t.count, let book = Canon.soundAlikeBook(t[i]) {
            func isNum(_ s: String) -> Bool { Int(s) != nil || ones[s] != nil || tens[s] != nil }
            var j = i + 1
            if t[j] == "chapter" { j += 1 }
            if j < t.count, isNum(t[j]), j + 1 < t.count, ["verse", "verses", "colon"].contains(t[j + 1]) || isNum(t[j + 1]) && t[i + 1] == "chapter" {
                return (book, 1)
            }
        }
        return nil
    }

    // MARK: Commands

    private static let builtIn: [(phrase: [String], action: VoiceAction)] = [
        (["next", "verse"], .nextVerse), (["next", "line"], .nextVerse),
        (["previous", "verse"], .previousVerse), (["last", "verse"], .previousVerse), (["back", "one", "verse"], .previousVerse),
        (["next", "chapter"], .nextChapter), (["previous", "chapter"], .previousChapter),
        (["clear", "screen"], .clearScreen), (["clear", "the", "screen"], .clearScreen), (["clear", "the", "display"], .clearScreen),
        (["hear", "the", "screen"], .clearScreen), (["hear", "screen"], .clearScreen), (["clean", "screen"], .clearScreen), (["cleared", "screen"], .clearScreen), (["clear", "display"], .clearScreen), (["clear", "verse"], .clearScreen),
        (["black", "screen"], .blackScreen), (["go", "black"], .blackScreen), (["blackout"], .blackScreen),
        (["next", "slide"], .nextSlide), (["previous", "slide"], .previousSlide), (["last", "slide"], .previousSlide),
    ]
    private static let switchPrefixes: [[String]] = [["switch"], ["give", "me"], ["use"], ["change"], ["show", "me"]]

    private static func matchCommand(_ t: [String], at i: Int, aliases: [(tokens: [String], id: String)], custom: [CustomCommand]) -> (Command, Int)? {
        func starts(_ phrase: [String], at i: Int) -> Bool {
            !phrase.isEmpty && i + phrase.count <= t.count && Array(t[i..<(i + phrase.count)]) == phrase
        }
        for c in custom {
            let phrase = tokenize(c.phrase)
            if starts(phrase, at: i) { return (.action(c.action), phrase.count) }
        }
        for (phrase, action) in builtIn where starts(phrase, at: i) { return (.action(action), phrase.count) }
        // How recognisers write "next verse": "next to us", "next was", "next us", "next vs", "nexus". A short word ending in
        // an s sound right after next/previous; only taken when it is the whole sentence (isStandalone), so
        // "next week…" or "the next verse says…" never fire.
        if t[i] == "nexus" { return (.action(.nextVerse), 1) }
        if let action = ["next": VoiceAction.nextVerse, "previous": .previousVerse, "last": .previousVerse][t[i]] {
            for k in 1...2 where i + k < t.count {
                let tail = t[(i + 1)...(i + k)]
                guard !tail.contains(boundary) else { break }
                let s = tail.joined()
                if s.count <= 7, s.allSatisfy(\.isLetter), ["s", "z", "se", "ce", "st"].contains(where: { s.hasSuffix($0) }) { return (.action(action), k + 1) }
            }
        }
        if t[i] == "next" { return (.action(.nextVerse), 1) }        // "Next." / "Next, please." on its own
        return nil
    }

    nonisolated(unsafe) private static var wordCache: [String: Bool] = [:]
    static func isEnglishWord(_ w: String) -> Bool {
        if let known = wordCache[w] { return known }
        let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        wordCache[w] = r.location == NSNotFound
        return r.location == NSNotFound
    }

    /// Letters whose names sound alike to a recogniser ("N L T" heard as "LLD"): the "ee" rhymes, the "e-" starts, …
    private static let letterSound: [Character: Int] = {
        var m: [Character: Int] = [:]
        for (n, group) in ["bcdegptvz", "flmnsx", "ahjk", "iy", "quw", "o", "r"].enumerated() { for c in group { m[c] = n } }
        return m
    }()

    /// A translation acronym the recogniser spelled wrong ("lld" → NLT, "nsb" → NASB): same letter sounds, at most one
    /// letter dropped; nil unless exactly one loaded translation fits.
    static func soundAlikeTranslation(_ heard: String, ids: [String]) -> String? {
        let h = Array(heard)
        guard (2...5).contains(h.count), h.allSatisfy({ letterSound[$0] != nil }) else { return nil }
        // A real word is what was said, not a misspelt acronym: "go to it." was NIV, "to me." MSG, "to see." AMPC.
        // Vowel-less tokens ("lld", "nsb") skip the check — the spell checker calls "lld" a word.
        if h.contains(where: { "aeiouy".contains($0) }), isEnglishWord(heard) { return nil }
        func same(_ a: [Character], _ b: [Character]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { letterSound[$0] == letterSound[$1] } }
        // Score = letters heard exactly right; the best unique fit wins ("asb": NASB with N dropped beats AMP).
        var scored: [(id: String, score: Int)] = []
        for id in Set(ids) {
            let w = Array(id.lowercased())
            guard w.allSatisfy({ letterSound[$0] != nil }) else { continue }
            let variants = [w] + (w.count == h.count + 1 ? w.indices.map { Array(w[..<$0] + w[($0 + 1)...]) } : [])
            if let best = variants.filter({ same(h, $0) }).map({ zip(h, $0).filter { $0 == $1 }.count }).max() { scored.append((id, best)) }
        }
        guard let top = scored.map(\.score).max(), scored.filter({ $0.score == top }).count == 1 else { return nil }
        return scored.first { $0.score == top }!.id
    }

    /// A command only counts when it is (nearly) the whole sentence, so "the next verse says…" doesn't trigger it.
    /// Words of a reference found just before it in the same sentence don't count against it ("John 3:16, next verse").
    private static func isStandalone(_ t: [String], start: Int, length: Int, after refEnd: Int? = nil) -> Bool {
        var lo = start, hi = start + length
        while lo > 0, t[lo - 1] != boundary { lo -= 1 }
        while hi < t.count, t[hi] != boundary { hi += 1 }
        if let refEnd, refEnd <= start, refEnd > lo, !t[lo..<refEnd].contains(boundary) { lo = refEnd }
        for idx in lo..<hi where idx < start || idx >= start + length {
            if !fillers.contains(t[idx]) { return false }
        }
        return true
    }

    /// Spoken names for each translation (including common recogniser mistakes), longest first.
    static func translationAliases(_ translations: [Translation]) -> [(tokens: [String], id: String)] {
        let names: [String: [String]] = [
            "KJV": ["king james version", "king james", "kjb", "k james", "kay james"],
            "NKJV": ["new king james version", "new king james", "nkjb", "nkjd", "nkjy", "nkj"],
            // "new international" and "new living" alone are everyday English ("a new living hope"): only the full names count.
            "NIV": ["new international version", "an iv", "in iv", "a niv"],
            "NIRV": ["new international readers version", "niv readers", "nerv"],
            "ESV": ["english standard version", "english standard", "in english standard", "es v"],
            "NASB": ["new american standard bible", "new american standard", "nasp", "nas b"],
            "NLT": ["new living translation", "nld", "nlb", "nlte"],
            "AMP": ["amplified bible", "amplified"],
            "AMPC": ["amplified bible", "amplified"],
            "MSG": ["the message bible", "the message translation"],
            // "Telugu" alone is an everyday word in a bilingual sermon, so it only counts as a request:
            // "put this in Telugu", "Telugu version", "Telugu lo".
            "TELUGU": ["in telugu", "to telugu", "into telugu", "telugu version", "telugu bible", "telugu translation",
                       "telugu lo", "telugu low", "in telegu", "telegu version", "in tellugu", "in the telugu",
                       "this intelligent", "that intelligent", "it intelligent"],
            "TEL ERV": ["easy telugu", "simple telugu", "telugu easy to read", "telugu erv", "telugu e r v"],
        ]
        var out: [(tokens: [String], id: String)] = []
        for tr in translations {
            // An id that is an everyday word ("Easy") only counts with a translation word after it ("I'm not easy." switched).
            if !tr.id.contains(" "), tr.id != "TELUGU" {
                if isEnglishWord(tr.id.lowercased()) {
                    for w in ["version", "bible", "translation", "to read"] { out.append((([tr.id.lowercased()] + w.split(separator: " ").map(String.init)), tr.id)) }
                } else { out.append(([tr.id.lowercased()], tr.id)) }
            }
            // Spelled out by the recogniser: "N L T" → ["n", "l", "t"].
            if (2...5).contains(tr.id.count), tr.id.allSatisfy(\.isLetter), tr.id != "TELUGU" { out.append((tr.id.lowercased().map(String.init), tr.id)) }
            for n in names[tr.id] ?? [] { out.append((n.split(separator: " ").map(String.init), tr.id)) }
        }
        // "…in English" goes back to the main translation.
        for n in ["in english", "back to english", "english version", "english bible", "into english"] {
            out.append((n.split(separator: " ").map(String.init), primaryTranslation))
        }
        return out.sorted { $0.tokens.count > $1.tokens.count }
    }
}
