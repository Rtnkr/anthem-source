import Foundation

// anthem-mcp: lets Claude (Desktop or Code), ChatGPT or any MCP client run Anthem.
// Speaks MCP over stdio (one JSON-RPC message per line) and passes each tool call to the running app's
// web remote (Settings → Remote control must be on). Port and key come from Anthem's own settings;
// ANTHEM_URL / ANTHEM_KEY override them (tests).

let lyricsHelp = """
Lyrics: sections separated by a blank line; a section may start with a label line ending in ":" ("Verse 1:", "Chorus:"). \
Chords may be inline ChordPro ("[G]Amazing [C]grace"). arrangement is an optional song order like "Verse 1, Chorus, Verse 2, Chorus".
"""

func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
func tool(_ name: String, _ desc: String, _ props: [String: Any], required: [String] = [], readOnly: Bool = false, destructive: Bool = false) -> [String: Any] {
    var t: [String: Any] = ["name": name, "description": desc, "inputSchema": ["type": "object", "properties": props, "required": required]]
    if readOnly { t["annotations"] = ["readOnlyHint": true] } else if destructive { t["annotations"] = ["destructiveHint": true] }
    return t
}

let tools: [[String: Any]] = [
    tool("anthem_overview", """
    Start here. Returns the service plan for a date (default: the one open in Anthem), the songs and decks in the library \
    (with ids), themes, Bible translations, and what is on screen.
    """, ["date": str("Service date yyyy-MM-dd (optional)")], readOnly: true),
    tool("anthem_get", "A song's full lyrics, or a deck's slides, by id.", ["id": str("Song or deck id")], required: ["id"], readOnly: true),
    tool("anthem_save_song", "Add a song (title + lyrics), or change one when id is given (fields left out stay as they are). " + lyricsHelp, [
        "id": str("Existing song id to replace (omit for a new song)"), "title": str("Title"), "author": str("Author"),
        "key": str("Musical key, e.g. G"), "ccli": str("CCLI number"), "lyrics": str("Lyrics, see description"),
        "arrangement": str("Song order, comma separated section names"),
    ]),
    tool("anthem_find_song", """
    Search Ultimate Guitar for a worship song's chords and lyrics (the same search as Anthem's Import button). \
    Returns up to 10 versions with rating and votes; pick the best-rated "Chords" match for the right artist.
    """, ["query": str("Song title only (Ultimate Guitar finds nothing when the artist is mixed in)"),
          "artist": str("Artist, to keep only their versions (optional)")], required: ["query"], readOnly: true),
    tool("anthem_import_song", """
    Import a song found with anthem_find_song into the library (chords and lyrics, sections labelled). Returns its id and \
    section names; set a song order afterwards with anthem_save_song (id + arrangement) if the user asks for one. \
    Use this for existing published songs rather than writing their lyrics out.
    """, ["url": str("The url from anthem_find_song"), "title": str("Title to use (optional)")], required: ["url"]),
    tool("anthem_save_deck", """
    Add a slide deck (announcements, sermon points…), or replace one when id is given. Each slide: kind is title, point, text, \
    verse (needs ref like "Romans 8:28"), or media (needs media: a picture/video file path, e.g. one from anthem_make_graphic).
    """, [
        "id": str("Existing deck id to replace (omit for new)"), "title": str("Deck title"),
        "slides": ["type": "array", "items": ["type": "object", "properties": [
            "kind": str("title | point | text | verse | media"), "title": str("Heading"), "body": str("Text"),
            "ref": str("Bible reference for verse slides"), "media": str("File path for media slides"),
            "keyMedia": str("Optional lower-third twin (transparent PNG) shown on keyed outputs such as the ATEM instead of nothing"),
        ]]],
    ], required: ["title", "slides"]),
    tool("anthem_set_service", """
    Replace the whole service order for a date (read it first with anthem_overview to keep what should stay). Items in order; \
    kind is one of: section (a header like "Worship"; seconds>0 makes its pictures/decks loop), song (refID = song id), \
    deck (refID = deck id; seconds = auto-advance), scripture (ref like "Psalm 23"), sermon, countdown (at = "HH:mm"), \
    media (media = file path). Keep an item's id to keep it. Anthem switches to this date so the operator sees it.
    """, [
        "date": str("Service date yyyy-MM-dd"), "name": str("Service name, e.g. Christmas Sunday"),
        "items": ["type": "array", "items": ["type": "object", "properties": [
            "id": str("Keep an existing item's id"), "kind": str("section | song | deck | scripture | sermon | countdown | media"),
            "title": str("Title"), "refID": str("Song or deck id"), "ref": str("Bible reference"),
            "seconds": ["type": "integer", "description": "Seconds per slide (decks, looping sections)"],
            "at": str("Countdown target time HH:mm"), "media": str("File path"),
        ], "required": ["kind"]]],
    ], required: ["date", "items"], destructive: true),
    tool("anthem_make_graphic", """
    Design a 1920×1080 slide graphic (announcement, sermon title, event promo) as one self-contained HTML page and Anthem \
    draws it to a PNG. Use <body style="margin:0;width:1920px;height:1080px;overflow:hidden">, inline CSS; Google Fonts and \
    https images (e.g. images.unsplash.com photo URLs) load. Text must be large enough to read across a church (≥ 48px). \
    With deck, the picture is added as a slide to that deck (by id or title; created if missing). Returns the file path and \
    a preview image — check it and redo if anything is cut off or hard to read.
    """, [
        "html": str("Complete HTML page"), "title": str("Slide name"), "deck": str("Deck id or title to add it to (optional)"),
    ], required: ["html"]),
    tool("anthem_delete", "Delete a song or deck from the library (the library is backed up first).", ["id": str("Song or deck id")], required: ["id"], destructive: true),
    tool("anthem_control", """
    Drive the live screens. Actions: plan (value = service item id: show it), slide (value = "<song or deck id>:<index from 0>"), \
    goto (value = Bible reference: show it), next, prev, nextslide, prevslide, show, hide, black (on/off), live (on/off), \
    theme (value = theme name), translation (value = id), alert (value = text; empty hides), mode (auto/manual).
    """, ["action": str("Action name"), "value": str("Value, when the action takes one")], required: ["action"]),
    tool("anthem_look", """
    See a picture: what the main screen shows now (default), or one slide of a song/deck (id + index), or a service item (item).
    """, ["id": str("Song or deck id"), "index": ["type": "integer", "description": "Slide index from 0"], "item": str("Service item id")], readOnly: true),
    tool("anthem_verse", "The text of a Bible reference in one of Anthem's translations (default: the one selected).",
         ["ref": str("Bible reference, e.g. John 3:16-18"), "translation": str("Translation id from anthem_overview (optional)")],
         required: ["ref"], readOnly: true),
    tool("anthem_suggestions", "What Anthem heard while listening: its newest 10 suggestions (verses, quotes, commands) and the last words of the transcript.",
         [:], readOnly: true),
    tool("anthem_listen", "Start (on: true) or stop (on: false) listening to the sermon. Returns whether Anthem is listening.",
         ["on": ["type": "boolean", "description": "true to listen, false to stop"]], required: ["on"]),
    tool("anthem_make_motion_background", """
    Design a seamlessly looping 1920×1080 motion background (for song lyrics) as one self-contained HTML page, and Anthem \
    records it to an MP4 video. Use CSS animations, Web Animations or <canvas> with requestAnimationFrame. Every animation's \
    period must divide `seconds` exactly, so the last frame meets the first. No text; slow, soft motion; dark or low \
    contrast so white lyrics stay readable on top. Any randomness must be seeded (no Math.random). Takes up to a few \
    minutes. Returns the video path and a preview frame: check it, and redo if it is busy or bright. With theme, the \
    video becomes that theme's background; with deck, it is added as a media slide.
    """, [
        "html": str("Complete HTML page, <body style=\"margin:0;width:1920px;height:1080px;overflow:hidden\">"),
        "seconds": ["type": "integer", "description": "Loop length in seconds, 4–30 (default 10)", "minimum": 4, "maximum": 30],
        "fps": ["type": "integer", "description": "30 (default) or 24", "enum": [24, 30]],
        "title": str("Name"), "theme": str("Theme name to use it as background (optional)"),
        "deck": str("Deck id or title to add it to as a slide (optional)"),
    ], required: ["html"]),
]

// MARK: Talking to Anthem

struct Remote {
    let base: String, key: String
    static func find() -> Result<Remote, Failure> {
        let env = ProcessInfo.processInfo.environment
        if let url = env["ANTHEM_URL"] { return .success(Remote(base: url, key: env["ANTHEM_KEY"] ?? "")) }
        // CFPreferences, not UserDefaults(suiteName:): inside Anthem.app this helper shares the app's bundle id,
        // and UserDefaults refuses a suite named after its own bundle.
        // The bundle id kept its pre-rename value (com.ratnakar.euthus), so the saved settings live there.
        guard let data = CFPreferencesCopyAppValue("settings-v2" as CFString, "com.ratnakar.euthus" as CFString) as? Data,
              let s = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(Failure("Anthem settings not found — open Anthem once on this Mac."))
        }
        guard s["remoteControl"] as? Bool == true else {
            return .failure(Failure("In Anthem, turn on Settings → Remote control (the AI assistant drives Anthem through it), then try again."))
        }
        return .success(Remote(base: "http://127.0.0.1:\(s["httpPort"] as? Int ?? 8080)", key: s["remoteKey"] as? String ?? ""))
    }

    func call(_ path: String, query: [String: String] = [:], json: [String: Any]? = nil) -> Result<Data, Failure> {
        // URLComponents percent-encodes ids and items; a malformed ANTHEM_URL is an error, not a crash.
        guard var parts = URLComponents(string: base) else { return .failure(Failure("bad Anthem address \(base)")) }
        parts.path = path
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { return .failure(Failure("bad Anthem address \(base)\(path)")) }
        var req = URLRequest(url: url, timeoutInterval: 60)      // longer than Anthem waits for the operator's click
        req.setValue(key, forHTTPHeaderField: "X-Anthem-Key")
        req.setValue("assistant", forHTTPHeaderField: "X-Anthem-Client")
        if let panel = ProcessInfo.processInfo.environment["ANTHEM_PANEL"] { req.setValue(panel, forHTTPHeaderField: "X-Anthem-Panel") }
        if let json {
            req.httpMethod = "POST"
            req.httpBody = try? JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: Result<Data, Failure> = .failure(Failure("no answer"))
        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err { out = .failure(Failure("Anthem isn't answering (\(err.localizedDescription)). Is it open, with Remote control on?")) }
            else if let data, (resp as? HTTPURLResponse)?.statusCode == 200 { out = .success(data) }
            else { out = .failure(Failure(data.map { String(decoding: $0, as: UTF8.self) } ?? "error")) }
            sem.signal()
        }.resume()
        sem.wait()
        return out
    }
}

struct Failure: Error { let text: String; init(_ t: String) { text = t } }

func image(_ r: Result<Data, Failure>) -> [String: Any]? {
    guard case .success(let d) = r else { return nil }
    return ["type": "image", "data": d.base64EncodedString(), "mimeType": "image/jpeg"]
}

func text(_ r: Result<Data, Failure>) -> ([[String: Any]], Bool) {
    switch r {
    case .success(let d): return ([["type": "text", "text": String(decoding: d, as: UTF8.self)]], false)
    case .failure(let e): return ([["type": "text", "text": e.text]], true)
    }
}

func runTool(_ name: String, _ args: [String: Any]) -> ([[String: Any]], Bool) {
    let remote: Remote
    switch Remote.find() { case .success(let r): remote = r; case .failure(let e): return ([["type": "text", "text": e.text]], true) }
    func ai(_ body: [String: Any]) -> ([[String: Any]], Bool) { text(remote.call("/api/ai", json: body)) }
    switch name {
    case "anthem_overview": return ai(["op": "overview", "date": args["date"] ?? NSNull()])
    case "anthem_get": return ai(["op": "get", "id": args["id"] ?? ""])
    case "anthem_save_song": return ai(["op": "song", "song": args])
    case "anthem_save_deck": return ai(["op": "deck", "deck": args])
    case "anthem_set_service": return ai(args.merging(["op": "service"]) { $1 })
    case "anthem_find_song": return ai(args.merging(["op": "findsong"]) { $1 })
    case "anthem_import_song": return ai(args.merging(["op": "importsong"]) { $1 })
    case "anthem_delete": return ai(["op": "delete", "id": args["id"] ?? ""])
    case "anthem_make_graphic":
        let r = remote.call("/api/ai", json: args.merging(["op": "graphic"]) { $1 })
        var (content, err) = text(r)
        // Show the assistant its own work, so it can fix text that is cut off or hard to read.
        if case .success(let d) = r, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let deck = o["deck"] as? String, let i = o["index"] as? Int, let pic = image(remote.call("/api/thumb.jpg", query: ["id": deck, "i": "\(i)"])) {
            content.append(pic)
        } else if !err {
            content.append(["type": "text", "text": "(no preview: pass deck to see it)"]); err = false
        }
        return (content, err)
    case "anthem_control":
        return text(remote.call("/api/control", json: ["action": args["action"] ?? "", "value": args["value"].map { "\($0)" } ?? ""]))
    case "anthem_look":
        let r: Result<Data, Failure>
        if let item = args["item"] as? String { r = remote.call("/api/thumb.jpg", query: ["item": item]) }
        else if let id = args["id"] as? String { r = remote.call("/api/thumb.jpg", query: ["id": id, "i": "\(args["index"] as? Int ?? 0)"]) }
        else { r = remote.call("/api/screen.jpg", query: ["which": "program"]) }
        if let pic = image(r) { return ([pic], false) }
        return text(r)
    case "anthem_verse": return ai(args.merging(["op": "verse"]) { $1 })
    case "anthem_suggestions": return ai(["op": "detections"])
    case "anthem_listen": return ai(["op": "listen", "on": args["on"] as? Bool ?? false])
    case "anthem_make_motion_background": return motion(remote, args)
    default: return ([["type": "text", "text": "unknown tool \(name)"]], true)
    }
}

/// Rendering a loop takes longer than one HTTP request may: start a job, then poll it (1 s, up to 180 s).
func motion(_ remote: Remote, _ args: [String: Any]) -> ([[String: Any]], Bool) {
    func obj(_ r: Result<Data, Failure>) -> Result<[String: Any], Failure> {
        r.flatMap { d in
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return .failure(Failure("unreadable answer")) }
            return o["ok"] as? Bool == false ? .failure(Failure(o["error"] as? String ?? "failed")) : .success(o)
        }
    }
    let job: String
    switch obj(remote.call("/api/ai", json: args.merging(["op": "motion"]) { $1 })) {
    case .failure(let e): return ([["type": "text", "text": e.text]], true)
    case .success(let o):
        guard let j = o["job"] as? String else { return ([["type": "text", "text": "Anthem didn't start the render"]], true) }
        job = j
    }
    for _ in 0..<180 {
        Thread.sleep(forTimeInterval: 1)
        switch obj(remote.call("/api/ai", json: ["op": "motionstatus", "job": job])) {
        case .failure(let e): return ([["type": "text", "text": e.text]], true)
        case .success(var o):
            guard let state = o["state"] as? String, state != "rendering" else { continue }
            if state == "failed" { return ([["type": "text", "text": o["error"] as? String ?? "render failed"]], true) }
            let preview = o.removeValue(forKey: "preview") as? String
            let summary = (try? JSONSerialization.data(withJSONObject: o)).map { String(decoding: $0, as: UTF8.self) } ?? "done"
            var content: [[String: Any]] = [["type": "text", "text": summary]]
            if let preview { content.append(["type": "image", "data": preview, "mimeType": "image/jpeg"]) }
            return (content, false)
        }
    }
    return ([["type": "text", "text": "Still rendering after 3 minutes (job \(job)). Try a shorter clip."]], true)
}

// MARK: MCP over stdio

func reply(_ id: Any, result: Any? = nil, error: [String: Any]? = nil) {
    var msg: [String: Any] = ["jsonrpc": "2.0", "id": id]
    if let error { msg["error"] = error } else { msg["result"] = result ?? [:] }
    guard let data = try? JSONSerialization.data(withJSONObject: msg) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

while let line = readLine(strippingNewline: true) {
    guard let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          let method = msg["method"] as? String, let id = msg["id"] else { continue }   // notifications need no answer
    let params = msg["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let asked = params["protocolVersion"] as? String ?? ""
        // Bundle.main is the enclosing Anthem.app when this helper runs from its Contents/MacOS.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        reply(id, result: ["protocolVersion": ["2025-06-18", "2025-03-26", "2024-11-05"].contains(asked) ? asked : "2025-06-18",
                           "capabilities": ["tools": [:]],
                           "serverInfo": ["name": "anthem", "version": version],
                           "instructions": "Anthem is the church's presentation app (Bible verses, songs, slides, service order). Call anthem_overview first. Anthem asks the operator, in its own window, before anything changes the screens, replaces a service or is deleted; if they decline or don't answer, tell them and wait."])
    case "ping": reply(id, result: [:])
    case "tools/list": reply(id, result: ["tools": tools])
    case "tools/call":
        let (content, isError) = runTool(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
        reply(id, result: ["content": content, "isError": isError])
    default: reply(id, error: ["code": -32601, "message": "method not found: \(method)"])
    }
}
