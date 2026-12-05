import AppKit
import AVFoundation
import WebKit

/// What an AI assistant (Claude, ChatGPT…) does through the `anthem-mcp` helper: `POST /api/ai {"op": …}`.
/// It reads the library and service, writes songs, decks and services, and draws announcement graphics from HTML.
/// Every change first backs up the library (Support/Backups/ai-…), at most once every ten minutes.
extension AppState {
    func aiRequest(_ body: Data, done: @escaping ([String: Any]) -> Void) {
        guard let req = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let op = req["op"] as? String else {
            return done(["ok": false, "error": "send JSON with an \"op\""])
        }
        if ["song", "deck", "service", "delete", "graphic", "importsong", "motion"].contains(op) { AIBackup.take() }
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
                    out.merge(self.aiAppend(Slide(kind: .media, title: title, media: url.path), toDeck: deckName)) { $1 }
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
        case "motion":
            guard let html = req["html"] as? String, !html.isEmpty else { return done(["ok": false, "error": "motion needs html"]) }
            let seconds = min(30, max(4, req["seconds"] as? Int ?? 10)), fps = req["fps"] as? Int == 24 ? 24 : 30
            let title = req["title"] as? String ?? "Motion background"
            let started = AIMotion.start(html: html, seconds: seconds, fps: fps) { [weak self] url in
                guard let self else { return [:] }
                var out: [String: Any] = [:]
                if let name = req["theme"] as? String, !name.isEmpty {
                    if let theme = self.themes.all.first(where: { $0.name.lowercased() == name.lowercased() }) {
                        // A built-in preset can't be changed (it wins over a saved copy with its id): give it a motion twin.
                        var t = theme.builtIn ? self.themes.duplicate(theme, name: theme.name + " Motion") : theme
                        t.background = .video; t.videoFile = url.lastPathComponent
                        self.themes.save(t)
                        out["theme"] = t.name
                    } else { out["themeError"] = "no theme named \(name)" }
                }
                if let deckName = req["deck"] as? String, !deckName.isEmpty {
                    out.merge(self.aiAppend(Slide(kind: .media, title: title, media: url.path), toDeck: deckName)) { $1 }
                }
                return out
            }
            switch started { case .success(let job): done(["ok": true, "job": job]); case .failure(let e): done(["ok": false, "error": e.text]) }
        case "motionstatus":
            done(AIMotion.status(req["job"] as? String ?? ""))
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

    /// Adds a slide to a deck (by id or title), creating the deck if there is none; returns its id and the slide's index.
    private func aiAppend(_ slide: Slide, toDeck deckName: String) -> [String: Any] {
        if let i = library.decks.firstIndex(where: { $0.id.uuidString == deckName || $0.title.lowercased() == deckName.lowercased() }) {
            library.decks[i].slides.append(slide)
            return ["deck": library.decks[i].id.uuidString, "index": library.decks[i].slides.count - 1]
        }
        let deck = Deck(title: deckName, slides: [slide])
        library.decks.append(deck)
        return ["deck": deck.id.uuidString, "index": 0]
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
        g.web.loadHTMLString(policy + html, baseURL: nil)
        // shortcut: a page whose pictures never finish loading is drawn as-is after 15 s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { MainActor.assumeIsolated { g.snap() } }
    }

    /// Pictures, fonts and script libraries may come from the web over https, but the page can't call out (fetch, XHR, sockets) or reach
    /// plain-http addresses such as devices on the church network. AIMotion pages get the same.
    static let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: data:; font-src https: data:; style-src 'unsafe-inline' https:; script-src 'unsafe-inline' https:; connect-src 'none'; frame-src 'none'; form-action 'none'">"#

    /// Only the page itself loads: links, redirects and scripted navigation elsewhere are refused.
    nonisolated static func allowed(_ action: WKNavigationAction) -> Bool {
        let url = action.request.url?.absoluteString ?? ""
        return url.hasPrefix("about:") || url.hasPrefix("data:")
    }

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let allow = Self.allowed(action)
        MainActor.assumeIsolated { decisionHandler(allow ? .allow : .cancel) }      // WebKit calls this on the main thread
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

/// Records a looping HTML animation to a 1920×1080 H.264 MP4 in the Backgrounds folder. Frames are stepped on a virtual
/// clock (performance.now, Date.now, requestAnimationFrame and every Web/CSS animation), so the loop is exact however
/// slowly the Mac draws. One render at a time; the assistant polls it as a job (`motionstatus`).
@MainActor
final class AIMotion: NSObject, WKNavigationDelegate {
    struct Job { var state = "rendering", progress = 0.0, path: String?, error: String?, preview: String?, extra: [String: Any] = [:] }
    static var jobs: [String: Job] = [:]
    private static var current: AIMotion?

    private let id = UUID().uuidString.prefix(8).lowercased()
    private let web: WKWebView
    private let seconds: Int, fps: Int
    private var started = false
    private var then: ((URL) -> [String: Any])?

    private static let clock = """
    (() => {
      let now = 0, cbs = [], next = 0;
      const t0 = Date.now();
      performance.now = () => now;
      Date.now = () => t0 + now;
      window.requestAnimationFrame = cb => { cbs.push([++next, cb]); return next; };
      window.cancelAnimationFrame = h => { cbs = cbs.filter(c => c[0] !== h); };
      window.__anthemStep = t => {
        now = t;
        const run = cbs; cbs = [];
        run.forEach(c => { try { c[1](t); } catch (e) {} });
        document.getAnimations().forEach(a => { a.pause(); a.currentTime = t; });
        return true;
      };
    })();
    """

    /// Starts a render and returns its job id, or "busy" while another one runs. `then` runs once the file is written.
    static func start(html: String, seconds: Int, fps: Int, then: @escaping (URL) -> [String: Any]) -> Result<String, AIError> {
        if let c = current { return .failure(AIError("busy, job \(c.id) rendering")) }
        let m = AIMotion(seconds: seconds, fps: fps)
        m.then = then
        current = m
        jobs[m.id] = Job()
        m.web.navigationDelegate = m
        m.web.loadHTMLString(AIGraphic.policy + html, baseURL: nil)
        // shortcut: a page whose pictures never finish loading is recorded as-is after 15 s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { MainActor.assumeIsolated { m.begin() } }
        return .success(m.id)
    }

    static func status(_ job: String) -> [String: Any] {
        guard let j = jobs[job] else { return ["ok": false, "error": "no motion job \(job)"] }
        var o: [String: Any] = ["ok": true, "job": job, "state": j.state, "progress": (j.progress * 100).rounded() / 100]
        o["path"] = j.path; o["error"] = j.error; o["preview"] = j.preview
        return o.merging(j.extra) { a, _ in a }
    }

    private init(seconds: Int, fps: Int) {
        self.seconds = seconds; self.fps = fps
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(source: Self.clock, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080), configuration: config)
    }

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let allow = AIGraphic.allowed(action)
        MainActor.assumeIsolated { decisionHandler(allow ? .allow : .cancel) }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Web fonts and pictures settle a moment after the page says it has loaded.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { self.begin() } }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let text = error.localizedDescription
        DispatchQueue.main.async { MainActor.assumeIsolated { if !self.started { self.started = true; self.fail(text) } } }
    }

    private func begin() {
        guard !started else { return }
        started = true
        Task { await record() }
    }

    private func record() async {
        let url = AppPaths.backgroundURL("motion-\(id).mp4")
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
            ])
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1080,
            ])
            writer.add(input)
            guard writer.startWriting() else { throw AIError(writer.error?.localizedDescription ?? "couldn't start the video") }
            writer.startSession(atSourceTime: .zero)
            let frames = seconds * fps
            for i in 0..<frames {
                _ = try await web.evaluateJavaScript("__anthemStep(\(Double(i) * 1000 / Double(fps)))")
                let image = try await snapshot()
                guard let pool = adaptor.pixelBufferPool, let buffer = Self.pixelBuffer(image, pool: pool) else { throw AIError("couldn't make a video frame") }
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))) else {
                    throw AIError(writer.error?.localizedDescription ?? "couldn't write frame \(i)")
                }
                if i == frames / 2 { Self.jobs[id]?.preview = Self.jpeg(image, width: 960) }
                Self.jobs[id]?.progress = Double(i + 1) / Double(frames)
            }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw AIError(writer.error?.localizedDescription ?? "couldn't finish the video") }
            Self.jobs[id]?.path = url.path
            Self.jobs[id]?.extra = then?(url) ?? [:]
            Self.jobs[id]?.state = "done"
            Self.current = nil
            Log.write("AI motion background: \(url.lastPathComponent), \(seconds) s at \(fps) fps")
        } catch {
            try? FileManager.default.removeItem(at: url)
            fail((error as? AIError)?.text ?? error.localizedDescription)
        }
    }

    private func fail(_ text: String) {
        Self.jobs[id]?.state = "failed"
        Self.jobs[id]?.error = text
        Self.current = nil
    }

    private func snapshot() async throws -> CGImage {
        let config = WKSnapshotConfiguration()
        config.rect = web.bounds
        config.snapshotWidth = 1920
        return try await withCheckedThrowingContinuation { cont in
            web.takeSnapshot(with: config) { image, error in
                if let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) { cont.resume(returning: cg) }
                else { cont.resume(throwing: AIError(error?.localizedDescription ?? "snapshot failed")) }
            }
        }
    }

    /// The snapshot is 2× on a Retina Mac: draw it into exactly 1920×1080.
    private static func pixelBuffer(_ image: CGImage, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let buffer = out else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 1920, height: 1080, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        return buffer
    }

    private static func jpeg(_ image: CGImage, width: Int) -> String? {
        let height = width * 9 / 16
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.75]) }?.base64EncodedString()
    }
}
