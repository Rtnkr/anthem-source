import AppKit
import WebKit

/// What an AI assistant (Claude, ChatGPT…) does through the `anthem-mcp` helper: `POST /api/ai {"op": …}`.
/// It reads the library and service, writes songs, decks and services, and draws announcement graphics from HTML.
/// Every change first backs up the library (Support/Backups/ai-…), at most once every ten minutes.
extension AppState {
    func aiRequest(_ body: Data, done: @escaping ([String: Any]) -> Void) {
        guard let req = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let op = req["op"] as? String else {
            return done(["ok": false, "error": "send JSON with an \"op\""])
        }
        if ["song", "deck", "service", "delete", "graphic", "importsong"].contains(op) { AIBackup.take() }
        switch op {
        case "overview": done(aiOverview(req["date"] as? String))
        case "get":
            let id = req["id"] as? String ?? ""
            if let s = library.songs.first(where: { $0.id.uuidString == id }) { done(["ok": true, "song": AIJSON.dict(s)]) }
            else if let d = library.decks.first(where: { $0.id.uuidString == id }) { done(["ok": true, "deck": aiDeck(d)]) }
            else { done(["ok": false, "error": "no song or deck with id \(id)"]) }
        case "song":
            var s = req["song"] as? [String: Any] ?? [:]
            s["id"] = s["id"] ?? UUID().uuidString
            // Updating: fields left out (lyrics, when only the song order changes) keep their value.
            let old = library.songs.first { $0.id.uuidString == s["id"] as? String }.map(AIJSON.dict)
            guard var song = AIJSON.decode(Song.self, s, defaults: old ?? ["title": "New song", "author": "", "lyrics": ""]) else {
                return done(["ok": false, "error": "couldn't read the song"])
            }
            if song.arrangement?.isEmpty == false, song.useArrangement == nil { song.useArrangement = true }
            if let i = library.songs.firstIndex(where: { $0.id == song.id }) { library.songs[i] = song } else { library.songs.append(song) }
            done(["ok": true, "id": song.id.uuidString, "slides": song.slides.count])
        case "deck":
            let d = req["deck"] as? [String: Any] ?? [:]
            guard let title = d["title"] as? String else { return done(["ok": false, "error": "a deck needs a title"]) }
            let id = (d["id"] as? String).flatMap(UUID.init) ?? UUID()
            var slides: [Slide] = []
            for raw in d["slides"] as? [[String: Any]] ?? [] {
                switch aiSlide(raw) {
                case .success(let s): slides.append(s)
                case .failure(let e): return done(["ok": false, "error": e.text])
                }
            }
            let deck = Deck(id: id, title: title, slides: slides)
            if let i = library.decks.firstIndex(where: { $0.id == id }) { library.decks[i] = deck } else { library.decks.append(deck) }
            done(["ok": true, "id": id.uuidString, "slides": slides.count])
        case "service":
            guard let date = AIJSON.day(req["date"] as? String) else { return done(["ok": false, "error": "date must be yyyy-MM-dd"]) }
            var items: [ServiceItem] = []
            for raw in req["items"] as? [[String: Any]] ?? [] {
                switch aiItem(raw, on: date) {
                case .success(let i): items.append(i)
                case .failure(let e): return done(["ok": false, "error": e.text])
                }
            }
            let key = ServicePlan.key(date)
            library.plans[key] = items
            if let name = req["name"] as? String { library.planNames[key] = name }
            planDate = date                       // the operator sees what was just built
            done(["ok": true, "date": key, "items": items.count])
        case "delete":
            let id = req["id"] as? String ?? ""
            let before = library.songs.count + library.decks.count
            library.songs.removeAll { $0.id.uuidString == id }
            library.decks.removeAll { $0.id.uuidString == id }
            done(before == library.songs.count + library.decks.count ? ["ok": false, "error": "no song or deck with id \(id)"] : ["ok": true])
        case "graphic":
            guard let html = req["html"] as? String, !html.isEmpty else { return done(["ok": false, "error": "graphic needs html"]) }
            let title = req["title"] as? String ?? "Announcement"
            AIGraphic.render(html) { [weak self] url, error in
                guard let self, let url else { return done(["ok": false, "error": error ?? "couldn't draw the graphic"]) }
                var out: [String: Any] = ["ok": true, "path": url.path]
                if let deckName = req["deck"] as? String, !deckName.isEmpty {
                    let slide = Slide(kind: .media, title: title, media: url.path)
                    if let i = self.library.decks.firstIndex(where: { $0.id.uuidString == deckName || $0.title.lowercased() == deckName.lowercased() }) {
                        self.library.decks[i].slides.append(slide)
                        out["deck"] = self.library.decks[i].id.uuidString; out["index"] = self.library.decks[i].slides.count - 1
                    } else {
                        let deck = Deck(title: deckName, slides: [slide])
                        self.library.decks.append(deck)
                        out["deck"] = deck.id.uuidString; out["index"] = 0
                    }
                }
                done(out)
            }
        case "findsong":
            let q = req["query"] as? String ?? "", artist = (req["artist"] as? String ?? "").lowercased()
            Task { @MainActor in
                do {
                    // UG answers a query it can't match with popular songs ("Iris"): keep only real title matches.
                    let key = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
                    let found = try await UltimateGuitar.search(q).filter {
                        (key($0.song).contains(key(q)) || key(q).contains(key($0.song))) && (artist.isEmpty || $0.artist.lowercased().contains(artist))
                    }
                    if found.isEmpty { return done(["ok": true, "results": [], "hint": "No match. Search by the song title only (artist goes in artist), or try a shorter title."]) }
                    done(["ok": true, "results": found.prefix(10).map {
                        ["song": $0.song, "artist": $0.artist, "key": $0.key, "rating": $0.rating, "votes": $0.votes, "url": $0.url.absoluteString]
                    }])
                } catch { done(["ok": false, "error": error.localizedDescription]) }
            }
        case "importsong":
            guard let url = (req["url"] as? String).flatMap(URL.init(string:)), UltimateGuitar.isUG(url) else {
                return done(["ok": false, "error": "url must be an Ultimate Guitar link from anthem_find_song"])
            }
            Task { @MainActor in
                do {
                    var song = UltimateGuitar.song(try await UltimateGuitar.sheet(url))
                    if let t = req["title"] as? String, !t.isEmpty { song.title = t }
                    self.library.songs.append(song)
                    done(["ok": true, "id": song.id.uuidString, "title": song.title, "key": song.key ?? "",
                          "sections": song.sectionNames, "slides": song.slides.count])
                } catch { done(["ok": false, "error": error.localizedDescription]) }
            }
        case "verse":
            let tr = (req["translation"] as? String).flatMap { id in translations.first { $0.id.lowercased() == id.lowercased() } } ?? translation
            guard let tr else { return done(["ok": false, "error": "no Bible translations loaded"]) }
            guard let t = req["ref"] as? String, let ref = ReferenceParser.find(in: t, translation: tr).first else {
                return done(["ok": false, "error": "not a Bible reference: \(req["ref"] as? String ?? "")"])
            }
            let text = tr.text(for: ref)
            done(text.isEmpty ? ["ok": false, "error": "\(tr.id) has no text for \(ref.label)"] : ["ok": true, "ref": ref.label, "translation": tr.id, "text": text])
        case "detections":
            done(["ok": true, "listening": speech.isListening, "transcript": String(speech.displayText.suffix(500)),
                  "suggestions": detections.prefix(10).map { d -> [String: Any] in   // newest first
                      var o: [String: Any] = ["title": d.title, "kind": "\(d.kind)"]
                      if let s = d.score { o["score"] = s }
                      if let r = d.ref { o["ref"] = r.label }
                      return o
                  }])
        case "listen":
            let on = req["on"] as? Bool ?? false
            // A toggle while already starting (or stopping) would cancel it; otherwise toggle once and wait for it to settle.
            if on != speech.isListening, !(on ? speech.isStarting : speech.isStopping) { toggleListening() }
            Task { @MainActor in
                for _ in 0..<40 where speech.isListening != on || speech.isStarting || speech.isStopping {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                done(["ok": true, "isListening": speech.isListening, "status": speech.status])
            }
        default: done(["ok": false, "error": "unknown op \(op)"])
        }
    }

    private func aiOverview(_ date: String?) -> [String: Any] {
        let day = AIJSON.day(date) ?? planDate
        let key = ServicePlan.key(day)
        let items = (library.plans[key] ?? []).map { i -> [String: Any] in
            var d: [String: Any] = ["id": i.id.uuidString, "kind": i.kind.rawValue, "title": i.title]
            if let r = i.refID { d["refID"] = r.uuidString }
            if let v = i.verses { d["ref"] = v.label }
            if let s = i.seconds { d["seconds"] = s }
            if let u = i.until { d["at"] = AIJSON.clock.string(from: u) }
            if let m = i.media { d["media"] = m }
            return d
        }
        let live: String
        switch displayed { case .verse(let r)?: live = r.label; case .slide(let s)?: live = s.title; case nil: live = "" }
        return ["ok": true, "date": key, "name": library.planNames[key] ?? "", "items": items,
                "otherServiceDates": Array(library.plans.filter { !$0.value.isEmpty }.keys.sorted().suffix(12)),
                "songs": library.songs.map { ["id": $0.id.uuidString, "title": $0.title, "author": $0.author, "key": $0.key ?? "",
                                              "sections": $0.sectionNames] },
                "decks": library.decks.map { ["id": $0.id.uuidString, "title": $0.title, "slides": $0.slides.count] },
                "themes": themes.all.map(\.name), "translations": translations.map(\.id),
                "status": ["live": live, "outputsLive": outputsLive, "blackout": blackout, "translation": selectedID,
                           "theme": outputTheme("main").name]]
    }

    private func aiDeck(_ d: Deck) -> [String: Any] {
        ["id": d.id.uuidString, "title": d.title, "slides": d.slides.map { s -> [String: Any] in
            var o: [String: Any] = ["kind": s.kind.rawValue, "title": s.title, "body": s.body]
            if let r = s.ref { o["ref"] = r.label }
            if let m = s.media { o["media"] = m }
            if let k = s.keyMedia { o["keyMedia"] = k }
            return o
        }]
    }

    private func aiRef(_ text: Any?) -> Result<VerseRef?, AIError> {
        guard let t = text as? String, !t.isEmpty else { return .success(nil) }
        guard let r = ReferenceParser.find(in: t, translation: translation).first else { return .failure(AIError("not a Bible reference: \(t)")) }
        return .success(r)
    }

    private func aiMedia(_ path: Any?) -> Result<String?, AIError> {
        guard let p = path as? String, !p.isEmpty else { return .success(nil) }
        let full = (p as NSString).expandingTildeInPath
        return FileManager.default.fileExists(atPath: full) ? .success(full) : .failure(AIError("no file at \(p)"))
    }

    private func aiSlide(_ raw: [String: Any]) -> Result<Slide, AIError> {
        guard let kind = Slide.Kind(rawValue: raw["kind"] as? String ?? "text") else {
            return .failure(AIError("slide kind must be one of title, point, verse, text, media, countdown"))
        }
        var s = Slide(kind: kind, title: raw["title"] as? String ?? "", body: raw["body"] as? String ?? "")
        switch aiRef(raw["ref"]) { case .success(let r): s.ref = r; case .failure(let e): return .failure(e) }
        switch aiMedia(raw["media"]) { case .success(let m): s.media = m; case .failure(let e): return .failure(e) }
        switch aiMedia(raw["keyMedia"]) { case .success(let k): s.keyMedia = k; case .failure(let e): return .failure(e) }
        if kind == .verse, s.ref == nil { return .failure(AIError("a verse slide needs a ref like \"John 3:16\"")) }
        if kind == .media, s.media == nil { return .failure(AIError("a media slide needs a media file path")) }
        return .success(s)
    }

    private func aiItem(_ raw: [String: Any], on date: Date) -> Result<ServiceItem, AIError> {
        guard let kind = ServiceItem.Kind(rawValue: raw["kind"] as? String ?? "") else {
            return .failure(AIError("item kind must be one of section, song, deck, scripture, sermon, countdown, media"))
        }
        var item = ServiceItem(kind: kind, title: raw["title"] as? String ?? "")
        if let id = (raw["id"] as? String).flatMap(UUID.init) { item.id = id }
        if let r = (raw["refID"] as? String).flatMap(UUID.init) { item.refID = r }
        if kind == .song || kind == .deck {
            let known = kind == .song ? library.songs.map(\.id) : library.decks.map(\.id)
            guard let r = item.refID, known.contains(r) else {
                return .failure(AIError("\(kind.rawValue) item “\(item.title)” needs the refID of a \(kind.rawValue) in the library"))
            }
            if item.title.isEmpty { item.title = library.songs.first { $0.id == r }?.title ?? library.decks.first { $0.id == r }?.title ?? "" }
        }
        switch aiRef(raw["ref"]) { case .success(let r): item.verses = r; case .failure(let e): return .failure(e) }
        if kind == .scripture, item.verses == nil { return .failure(AIError("a scripture item needs a ref like \"Psalm 23:1-6\"")) }
        if kind == .scripture, item.title.isEmpty { item.title = item.verses?.label ?? "" }
        switch aiMedia(raw["media"]) { case .success(let m): item.media = m; case .failure(let e): return .failure(e) }
        if kind == .media, item.media == nil { return .failure(AIError("a media item needs a media file path")) }
        item.seconds = raw["seconds"] as? Int
        if let at = raw["at"] as? String {
            let p = at.split(separator: ":").compactMap { Int($0) }
            guard p.count == 2 else { return .failure(AIError("at must be HH:mm (24 h)")) }
            item.until = ServicePlan.time(p[0], p[1], on: date)
        }
        if kind == .countdown, item.until == nil { return .failure(AIError("a countdown needs at, e.g. \"10:00\"")) }
        return .success(item)
    }
}

struct AIError: Error { let text: String; init(_ t: String) { text = t } }

enum AIJSON {
    static let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()

    static func day(_ s: String?) -> Date? {
        guard let s else { return nil }
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// Codable needs every key; the assistant may leave optional-looking ones out.
    static func decode<T: Decodable>(_ type: T.Type, _ dict: [String: Any], defaults: [String: Any]) -> T? {
        let merged = defaults.merging(dict) { $1 }
        guard let data = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func dict<T: Encodable>(_ v: T) -> [String: Any] {
        (try? JSONEncoder().encode(v)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
}

enum AIBackup {
    @MainActor private static var last = Date.distantPast

    /// Copies songs, decks and services aside before the assistant changes them, so a bad edit can be undone by hand.
    @MainActor static func take() {
        guard Date().timeIntervalSince(last) > 600 else { return }
        last = Date()
        let fm = FileManager.default, stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = AppPaths.supportDir.appendingPathComponent("Backups/ai-\(stamp)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for f in ["songs.json", "decks.json", "plans.json", "plan-names.json"] {
            try? fm.copyItem(at: AppPaths.supportDir.appendingPathComponent(f), to: dir.appendingPathComponent(f))
        }
        Log.write("AI edit: library backed up to \(dir.path)")
    }
}

/// Draws a 1920×1080 HTML page to a PNG in Support/Media/AI.
@MainActor
final class AIGraphic: NSObject, WKNavigationDelegate {
    private static var running: [AIGraphic] = []
    private let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080))
    private var done: ((URL?, String?) -> Void)?

    static func render(_ html: String, done: @escaping (URL?, String?) -> Void) {
        let g = AIGraphic()
        g.done = done
        running.append(g)
        g.web.navigationDelegate = g
        g.web.loadHTMLString(html, baseURL: nil)
        // shortcut: a page whose pictures never finish loading is drawn as-is after 15 s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { MainActor.assumeIsolated { g.snap() } }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Web fonts and pictures settle a moment after the page says it has loaded.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { self.snap() } }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let text = error.localizedDescription
        DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(nil, text) } }
    }

    private func snap() {
        guard done != nil else { return }
        let config = WKSnapshotConfiguration()
        config.rect = web.bounds
        config.snapshotWidth = 1920
        web.takeSnapshot(with: config) { image, error in
            MainActor.assumeIsolated {
                guard let image, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                    return self.finish(nil, error?.localizedDescription ?? "snapshot failed")
                }
                let dir = AppPaths.supportDir.appendingPathComponent("Media/AI", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent("graphic-\(UUID().uuidString.prefix(8)).png")
                do { try png.write(to: url); self.finish(url, nil) } catch { self.finish(nil, error.localizedDescription) }
            }
        }
    }

    private func finish(_ url: URL?, _ error: String?) {
        guard let d = done else { return }
        done = nil
        d(url, error)
        Self.running.removeAll { $0 === self }
    }
}
