import Foundation

/// ChordPro songs: the format the church pastes into Proclaim. Lines carry inline chords (`[G]Amazing [D]grace`),
/// a section label line ("Verse 1", "[Chorus]", "Chorus:", `{soc}`) starts a section, and a blank line ends a slide.
/// Chords-over-lyrics sheets (Ultimate Guitar, websites) are converted with the same rules as the user's
/// chords-pro-convertor (index.html doConvert), so a song comes out exactly as it does there.
enum ChordPro {
    private static let chromatic = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let enharmonic = ["Db": "C#", "Eb": "D#", "Gb": "F#", "Ab": "G#", "Bb": "A#"]
    private static let chordRE = try! NSRegularExpression(pattern:
        #"^[A-G][b#]?(m|maj|min|sus|dim|aug|add|7|9|11|13|6|2|4|5|maj7|m7|dim7|aug7|sus2|sus4|m9|maj9)?[0-9]*(\/[A-G][b#]?)?(\*)?$"#)
    private static let sectionNames = "Verse|Chorus|Bridge|Intro|Outro|Pre-Chorus|Prechorus|Tag|Instrumental|Interlude|Refrain|Ending|Vamp"
    private static let bracketSectionRE = try! NSRegularExpression(pattern: #"^\[(\#(sectionNames))[^\]]*\]$"#, options: .caseInsensitive)
    private static let plainSectionRE = try! NSRegularExpression(pattern: #"^(\#(sectionNames))(\s+\d+)?:?$"#, options: .caseInsensitive)
    private static let inlineChordRE = try! NSRegularExpression(pattern: #"\[[A-G][b#]?[^\]]*\]"#)
    private static let anyBracketRE = try! NSRegularExpression(pattern: #"\[[^\]]*\]"#)
    /// "Artist: Chris Tomlin", "Key: Db | Capo: 1st fret": song details at the top of a sheet, never lyrics.
    private static let infoLineRE = try! NSRegularExpression(pattern:
        #"^(artist|album|song|title|original key|key|capo|tempo|time|bpm|ccli|copyright|author|writer|writers|words|music|tuning|difficulty|themes?|ministry|ministries|scripture references?)\s*(\(s\))?\s*(#\s*)?:"#, options: .caseInsensitive)

    static func isInfoLine(_ line: String) -> Bool { matches(infoLineRE, line.trimmingCharacters(in: .whitespaces)) }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// "N.C." (no chord) counts as a chord, so a "G   N.C." line is never shown as lyrics.
    static func isChord(_ token: String) -> Bool {
        matches(chordRE, token) || ["N.C.", "N.C", "NC"].contains(token.uppercased())
    }

    static func isChordOnlyLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.split(whereSeparator: \.isWhitespace).allSatisfy { isChord(String($0)) }
    }

    static func isSectionLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return matches(bracketSectionRE, t) || matches(plainSectionRE, t)
    }

    private static func isInlineChordLine(_ line: String) -> Bool { matches(inlineChordRE, line) }

    private static func isRhythmLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return false }
        if t.allSatisfy({ $0 == "|" || $0 == "/" || $0 == " " }) { return true }
        // "| G / / / | C / / / |": only chords, bars and slashes, with at least one slash.
        let tokens = t.replacingOccurrences(of: "|", with: " ").split(separator: " ").map(String.init)
        return t.contains("/") && tokens.allSatisfy { $0 == "/" || isChord($0) }
    }

    /// Text holds ChordPro already (inline chords or {directives}) rather than chords sitting above lyrics.
    static func isChordPro(_ text: String) -> Bool {
        text.split(separator: "\n").contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return isInlineChordLine(t) && !isSectionLine(t) || (t.hasPrefix("{") && t.hasSuffix("}"))
        }
    }

    // MARK: Chords-over-lyrics → ChordPro (port of doConvert)

    static func mergeChordLyric(_ chordLine: String, _ lyricLine: String) -> String {
        let chars = Array(chordLine)
        var chords: [(String, Int)] = []
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            let start = i
            while i < chars.count, !chars[i].isWhitespace { i += 1 }
            chords.append((String(chars[start..<i]), start))
        }
        guard let last = chords.last else { return trimEnd(lyricLine) }
        var lyric = Array(lyricLine)
        if lyric.count < last.1 { lyric += Array(repeating: " ", count: last.1 - lyric.count) }
        var out = "", pos = 0
        for (chord, col) in chords {
            if col > pos { out += String(lyric[pos..<col]) }
            pos = col
            out += "[\(chord)]"
        }
        out += String(lyric[pos...])
        return trimEnd(out)
    }

    /// Converts a chords-over-lyrics sheet. Lines go two to a slide, as in the converter the church already uses.
    static func convert(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        func isLyric(_ l: String) -> Bool {
            let t = l.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !isChordOnlyLine(t) && !isSectionLine(t) && !isRhythmLine(t) && !isInlineChordLine(t)
        }
        var items: [(text: String, section: Bool)] = []
        var i = 0
        while i < lines.count {
            let line = lines[i], t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { i += 1; continue }
            if isSectionLine(t) {
                var label = t
                if label.hasPrefix("[") { label.removeFirst() }
                if label.hasSuffix("]") { label.removeLast() }
                items.append((label, true)); i += 1; continue
            }
            if isRhythmLine(t) {
                let tokens = t.replacingOccurrences(of: "|", with: " ").replacingOccurrences(of: "/", with: " ")
                    .split(separator: " ").map(String.init).filter(isChord)
                let deduped = tokens.enumerated().filter { $0.offset == 0 || tokens[$0.offset - 1] != $0.element }.map(\.element)
                if !deduped.isEmpty { items.append((deduped.map { "[\($0)]" }.joined(separator: " "), false)) }
                i += 1; continue
            }
            if isInlineChordLine(t) { items.append((line, false)); i += 1; continue }
            if isChordOnlyLine(t) {
                let next = i + 1 < lines.count ? lines[i + 1] : ""
                if isLyric(next) { items.append((mergeChordLyric(line, next), false)); i += 2 }
                else { items.append((t.split(whereSeparator: \.isWhitespace).map { "[\($0)]" }.joined(separator: " "), false)); i += 1 }
                continue
            }
            items.append((line, false)); i += 1
        }
        var out: [String] = []
        var count = 0
        for (j, item) in items.enumerated() {
            if item.section {
                if !out.isEmpty { out.append("") }
                out.append(item.text); count = 0
            } else {
                out.append(item.text); count += 1
                if count == 2 {
                    if j + 1 < items.count, !items[j + 1].section { out.append("") }
                    count = 0
                }
            }
        }
        return trimEnd(out.joined(separator: "\n"))
    }

    /// Pasted text in the form songs are stored in: ChordPro stays as it is, a chords-over-lyrics sheet is converted.
    /// An imported sheet as ChordPro, without the song-details block above the first section and with HTML entities decoded.
    static func normalize(_ text: String) -> String {
        let clean = dropPreamble(decodeEntities(text))
        return isChordPro(clean) ? clean : convert(clean)
    }

    /// Song sites put title, writers, themes, BPM and CCLI above the song. When the song has section labels,
    /// nothing before the first one is sung.
    static func dropPreamble(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let first = lines.firstIndex(where: { sectionLabel($0) != nil }) else { return text }
        return lines[first...].joined(separator: "\n")
    }

    private static let entities = ["&amp;": "&", "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“", "&quot;": "\"",
                                   "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&hellip;": "…", "&ndash;": "–", "&mdash;": "—"]
    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return entities.reduce(s) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }

    // MARK: Transpose

    static func transposeChord(_ chord: String, _ steps: Int) -> String {
        // The bass note after a slash moves too (G/B → A/C#).
        if let slash = chord.firstIndex(of: "/") {
            return transposeChord(String(chord[..<slash]), steps) + "/" + transposeChord(String(chord[chord.index(after: slash)...]), steps)
        }
        guard let first = chord.first, "ABCDEFG".contains(first) else { return chord }
        var root = String(first)
        var rest = chord.dropFirst()
        if let acc = rest.first, acc == "#" || acc == "b" { root.append(acc); rest = rest.dropFirst() }
        guard let idx = chromatic.firstIndex(of: enharmonic[root] ?? root) else { return chord }
        return chromatic[((idx + steps) % 12 + 12) % 12] + rest
    }

    static func transpose(_ text: String, _ steps: Int) -> String {
        guard steps % 12 != 0 else { return text }
        var out = text
        for m in inlineChordRE.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let r = Range(m.range, in: text) else { continue }
            let chord = String(text[r].dropFirst().dropLast())
            out.replaceSubrange(Range(m.range, in: out)!, with: "[\(transposeChord(chord, steps))]")
        }
        return out
    }

    // MARK: Reading a song

    struct Meta { var title: String?; var artist: String?; var key: String?; var ccli: String? }

    static func meta(_ text: String) -> Meta {
        var m = Meta()
        for line in text.split(separator: "\n") {
            if isInfoLine(String(line)), let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].lowercased().replacingOccurrences(of: "(s)", with: "").replacingOccurrences(of: "#", with: "")
                    .trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: colon)...].split(separator: "|").first?.trimmingCharacters(in: .whitespaces) ?? ""
                switch name {
                case "song", "title": if m.title == nil { m.title = value }
                case "artist", "author": if m.artist == nil { m.artist = value }
                case "key", "original key": if m.key == nil { m.key = value }
                case "ccli": if m.ccli == nil { m.ccli = value }
                default: break
                }
                continue
            }
            guard let (name, value) = directive(String(line)) else { continue }
            switch name {
            case "title", "t": m.title = value
            case "artist", "subtitle", "st": if m.artist == nil { m.artist = value }
            case "key": m.key = value
            default: break
            }
        }
        return m
    }

    private static func directive(_ line: String) -> (String, String)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("{"), t.hasSuffix("}") else { return nil }
        let inner = t.dropFirst().dropLast()
        let parts = inner.split(separator: ":", maxSplits: 1)
        guard let first = parts.first else { return nil }
        let name = first.trimmingCharacters(in: .whitespaces).lowercased()
        return (name, parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "")
    }

    /// The lyric with the chords taken out.
    static func lyric(_ line: String) -> String {
        let stripped = anyBracketRE.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "")
        return stripped.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// Chord row and lyric row for the stage screen, with each chord over the letter it sits on.
    static func chordRows(_ line: String) -> (chords: String, lyric: String) {
        var chords = "", lyric = ""
        var i = line.startIndex
        while i < line.endIndex {
            if line[i] == "[", let close = line[i...].firstIndex(of: "]") {
                let chord = String(line[line.index(after: i)..<close])
                if chords.count > lyric.count { lyric += String(repeating: " ", count: chords.count - lyric.count) }   // two chords on one letter: push the words along
                chords += String(repeating: " ", count: lyric.count - chords.count) + chord + " "
                i = line.index(after: close)
            } else {
                lyric.append(line[i]); i = line.index(after: i)
            }
        }
        return (trimEnd(chords), trimEnd(lyric))
    }

    /// A section label line: "Verse 1", "[Chorus]", "Chorus:" (the app's older format), or a {soc}/{c: Bridge} directive.
    private static func sectionLabel(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        if isSectionLine(t) { return t.trimmingCharacters(in: CharacterSet(charactersIn: "[]:")).trimmingCharacters(in: .whitespaces) }
        if let (name, value) = directive(t) {
            switch name {
            case "soc", "start_of_chorus": return value.isEmpty ? "Chorus" : value
            case "sov", "start_of_verse": return value.isEmpty ? "Verse" : value
            case "sob", "start_of_bridge": return value.isEmpty ? "Bridge" : value
            case "c", "comment", "ci", "comment_italic": return value.isEmpty || value.count > 30 ? nil : value
            default: return nil
            }
        }
        if t.hasSuffix(":"), t.count <= 30, !isInlineChordLine(t) { return String(t.dropLast()) }
        return nil
    }

    /// The song as slides: one per blank-line block, chords kept for the stage screen and taken out for everyone else.
    /// `lines`: lyric lines per slide (2 by default, as churches project songs); 0 keeps each blank-line block whole.
    /// A section with no words (Intro, Interlude, Outro played on instruments) still gets one empty slide, so the operator
    /// can step onto it and the stage screen shows its chords.
    /// `split`: lyric lines longer than this many letters are broken in two (0 = never), so the words can be big on screen.
    static func slides(_ text: String, title: String, lines: Int = 2, split: Int = 0) -> [Slide] {
        let text = dropPreamble(decodeEntities(text))
        var slides: [Slide] = []
        var section: String?
        var block: [String] = []
        var sectionChords: [String] = [], sectionHadWords = false
        func isLyric(_ line: String) -> Bool { let l = lyric(line); return !l.isEmpty && !isChordOnlyLine(l) }
        func emit(_ group: [String]) {
            // A bare chord row left in a ChordPro song ("G   N.C.") stays on the stage screen but is not a lyric.
            let words = group.filter(isLyric).map(lyric)
            guard !words.isEmpty else { return }
            slides.append(Slide(kind: .lyric, title: title, body: words.joined(separator: "\n"), chords: group.joined(separator: "\n"), section: section))
            sectionHadWords = true
        }
        func flush() {
            var group: [String] = [], count = 0
            for line in block {
                if lines > 0, isLyric(line), count == lines { emit(group); group = []; count = 0 }
                group.append(line)
                if isLyric(line) { count += 1 }
            }
            emit(group)
            sectionChords += block
            block = []
        }
        func closeSection() {
            flush()
            if let section, !sectionHadWords {
                slides.append(Slide(kind: .lyric, title: title, body: "", chords: sectionChords.joined(separator: "\n"), section: section))
            }
            sectionChords = []; sectionHadWords = false
        }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); continue }
            if let label = sectionLabel(t) { closeSection(); section = label; continue }
            if directive(t) != nil || isInfoLine(t) { continue }   // {title:}, {key:}, "Artist: …", {eoc} and the like are not lyrics
            block += isLyric(t) ? splitLong(trimEnd(raw), limit: split) : [trimEnd(raw)]
        }
        closeSection()
        return slides
    }

    /// A lyric line over `limit` letters, split where it reads best: after a comma near the middle, else at the space nearest
    /// the middle. Chords stay on their syllables; a chord just before the break moves to the start of the second half.
    static func splitLong(_ raw: String, limit: Int) -> [String] {
        let total = lyric(raw).count
        guard limit > 0, total > limit else { return [raw] }
        let chars = Array(raw)
        var depth = 0, count = 0, lastLetter: Character = " "
        var best: (at: Int, score: Double)?
        for (i, c) in chars.enumerated() {
            if c == "[" { depth += 1; continue }
            if c == "]" { depth = max(0, depth - 1); continue }
            if depth > 0 { continue }
            if c == " " {
                if count >= 6, total - count >= 6, lastLetter != " " {
                    let score = abs(Double(count) - Double(total) / 2) - ([",", ";", "!", "?"].contains(lastLetter) ? Double(total) * 0.2 : 0)
                    if best == nil || score < best!.score { best = (i, score) }
                }
            } else { lastLetter = c }
            if c != " " || lastLetter != " " { count += 1 }
        }
        guard let at = best?.at else { return [raw] }
        var left = String(chars[..<at]), right = String(chars[(at + 1)...]).trimmingCharacters(in: .whitespaces)
        while let r = left.range(of: #"\[[^\]]*\]\s*$"#, options: .regularExpression) {   // trailing chord → next half
            right = left[r].trimmingCharacters(in: .whitespaces) + right; left.removeSubrange(r)
        }
        left = trimEnd(left)
        guard !lyric(left).isEmpty, !lyric(right).isEmpty else { return [raw] }
        return splitLong(left, limit: limit) + splitLong(right, limit: limit)
    }

    private static func trimEnd(_ s: String) -> String {
        var s = s
        while let last = s.last, last.isWhitespace { s.removeLast() }
        return s
    }

    // MARK: Self-test (VC_CHORDTEST=1)

    static func selfTest() -> Bool {
        var ok = true
        func check(_ name: String, _ got: Any, _ want: Any) {
            let pass = "\(got)" == "\(want)"
            if !pass { ok = false }
            print(pass ? "  ok  " : "  FAIL", name, pass ? "" : "→ got \(got) want \(want)")
        }
        let ug = """
        [Verse 1]
        G              D
        Amazing grace, how sweet the sound
               Em        C
        That saved a wretch like me
        G           D
        I once was lost
              C       G
        But now am found

        [Chorus]
        | G / / / | C / / / |
        C          G
        My chains are gone
        """
        check("N.C. is a chord", isChordOnlyLine("G          N.C."), true)
        check("bare chord row not a lyric", slides("Verse 1\nI was [G]lost in shame\n   G     N.C.\nUntil He called", title: "t").first?.body ?? "",
              "I was lost in shame\nUntil He called")
        let site = "Behold (Then Sings My Soul) HILLSONG WORSHIP\nWriter(s): Joel Houston\n\nTheme(s): Adoration &amp; Praise\nBPM: 73\n\nOriginal Key(s): B\nCCLI #: 7068430\n\nVerse 1\n[B]Behold the Father&rsquo;s heart"
        check("site preamble dropped", slides(site, title: "t").map(\.body), ["Behold the Father’s heart"])
        check("site meta key", meta(site).key ?? "-", "B")
        check("site meta ccli", meta(site).ccli ?? "-", "7068430")
        check("two lines a slide (songs)", slides("Verse 1\na\nb\nc\nd\ne", title: "t").map(\.body), ["a\nb", "c\nd", "e"])
        check("whole blocks when lines = 0", slides("Verse 1\na\nb\nc", title: "t", lines: 0).map(\.body), ["a\nb\nc"])
        check("instrumental intro gets a slide", slides("Intro\n[G] [D]\n\nVerse 1\na", title: "t").map { "\($0.section ?? "")=\($0.body)" }, ["Intro=", "Verse 1=a"])
        var song = Song(title: "t", lyrics: "Verse 1\na\n\nb\n\nChorus\nc\n\nVerse 2\nd\n\nChorus\nc again")
        song.arrangement = "Verse 1, Chorus, Verse 2, chorus, Blank"; song.useArrangement = true
        check("song order", song.slides.map(\.body), ["a", "b", "c", "d", "c", ""])
        song.useArrangement = false
        check("song order off", song.slides.map(\.body), ["a", "b", "c", "d", "c again"])
        check("section names", song.sectionNames, ["Verse 1", "Chorus", "Verse 2"])
        let cp = convert(ug)
        check("section label", cp.components(separatedBy: "\n").first ?? "", "Verse 1")
        check("merge chords", cp.components(separatedBy: "\n")[1], "[G]Amazing grace, [D]how sweet the sound")
        check("two lines a slide", cp.contains("me\n\n[G]I once"), true)
        check("rhythm line", cp.contains("[G] [C]"), true)
        check("already ChordPro untouched", normalize(cp), cp)
        let s = slides(cp, title: "Amazing Grace")
        check("slide count", s.count, 3)                       // the rhythm-only line has no lyric, so it adds no slide
        check("audience has no chords", s[0].body, "Amazing grace, how sweet the sound\nThat saved a wretch like me")
        check("stage keeps chords", s[0].chords?.contains("[Em]") ?? false, true)
        check("section on slide", s[2].section ?? "", "Chorus")
        check("chord rows", chordRows("[G]Amazing grace, how [D]sweet").chords, "G" + String(repeating: " ", count: 18) + "D")
        check("chords on one letter", chordRows("[G][D]Amen"), (chords: "G D", lyric: "  Amen"))
        check("transpose", transpose("[G]a [D/F#]b [Bb]c", 2), "[A]a [E/G#]b [C]c")
        check("transpose down", transposeChord("C", -1), "B")
        let old = "Verse 1:\nFirst line\nSecond line\n\nChorus:\nChorus line"
        check("old format", slides(old, title: "Old").map { "\($0.section ?? "")=\($0.body)" },
              ["Verse 1=First line\nSecond line", "Chorus=Chorus line"])
        let dir = "{title: How Great}\n{key: A}\n{soc}\n[A]How great is [E]our God\n{eoc}"
        check("directives", meta(dir).title ?? "", "How Great")
        check("soc section", slides(dir, title: "x").first?.section ?? "", "Chorus")
        check("chords-over-lyrics detected", isChordPro(ug), false)
        let header = "Artist: Chris Tomlin\nAlbum: Always\n\nSong: Holy Forever\nKey: Db | Capo: 1st fret\n\nIntro\n[F] [Am] [G]\n\nVerse 1\n[F]A thousand generations"
        check("info lines are not slides", slides(header, title: "x").map { "\($0.section ?? "")=\($0.body)" }, ["Intro=", "Verse 1=A thousand generations"])
        check("long line split in the middle", splitLong("When I start remembering how good You've been", limit: 32),
              ["When I start remembering", "how good You've been"])
        check("long line split after a comma, chords kept", splitLong("Fear turns to [G]worship, tears turn to [D]praise", limit: 32),
              ["Fear turns to [G]worship,", "tears turn to [D]praise"])
        check("chord before the break moves on", splitLong("Yeah, You've been so so[Bm] so so so so good to me", limit: 32).last?.hasPrefix("[Bm]") ?? false, true)
        check("short line kept", splitLong("Oh yeah", limit: 32), ["Oh yeah"])
        check("split lines make two-line slides", slides("Verse 1\nWhen I start remembering how good You've been", title: "x", split: 32).first?.body ?? "",
              "When I start remembering\nhow good You've been")
        check("info lines read as details", [meta(header).title ?? "", meta(header).artist ?? "", meta(header).key ?? ""], ["Holy Forever", "Chris Tomlin", "Db"])
        return ok
    }
}
