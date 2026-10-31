import Foundation
import Network

/// Lets a Stream Deck, Bitfocus Companion, a lighting desk or a phone drive Euthus over the local network.
/// OSC (UDP): `/euthus/next`, `/euthus/theme "Azure"` … · HTTP: `GET /api/status`, `POST /api/control`,
/// and a small remote-control page at `/`. Off unless switched on in Settings → Remote control.
@MainActor
final class RemoteControl: ObservableObject {
    /// Runs an action ("next", "theme", …) with an optional value; returns an error message, or nil when it worked.
    var perform: (String, String?) -> String? = { _, _ in "not ready" }
    /// The current state, as JSON for `/api/status`.
    var status: () -> [String: Any] = { [:] }

    @Published private(set) var summary = "Off"
    private var osc: NWListener?
    private var http: NWListener?
    private var oscPort: UInt16 = 0, httpPort: UInt16 = 0
    private var key = ""
    private var openHTTP = 0

    static let actions = ["next", "prev", "show", "hide", "black", "live", "theme", "mode", "goto", "translation",
                          "nextslide", "prevslide", "alert", "hidealert"]

    func configure(enabled: Bool, oscPort: Int, httpPort: Int, key: String) {
        self.key = key     // a changed key applies at once, without restarting the listeners
        let o = UInt16(clamping: oscPort), h = UInt16(clamping: httpPort)
        if enabled, osc != nil, http != nil, o == self.oscPort, h == self.httpPort { return }
        stop()
        guard enabled else { return }
        self.oscPort = o; self.httpPort = h
        osc = listen(.udp, port: o) { [weak self] conn in self?.receiveOSC(conn) }
        http = listen(.tcp, port: h) { [weak self] conn in self?.acceptHTTP(conn) }
        summary = osc == nil && http == nil ? "Couldn't open ports \(o) / \(h)" : "OSC on UDP \(o) · web on http://\(Self.hostName):\(h)"
    }

    func stop() {
        osc?.cancel(); http?.cancel(); osc = nil; http = nil
        summary = "Off"
    }

    static var hostName: String {
        let name = ProcessInfo.processInfo.hostName
        return name.hasSuffix(".local") ? name : name + ".local"
    }

    private func listen(_ params: NWParameters, port: UInt16, accept: @escaping (NWConnection) -> Void) -> NWListener? {
        params.allowLocalEndpointReuse = true
        guard let p = NWEndpoint.Port(rawValue: port), let listener = try? NWListener(using: params, on: p) else { return nil }
        listener.newConnectionHandler = { conn in
            conn.start(queue: .main)
            MainActor.assumeIsolated { accept(conn) }
        }
        listener.stateUpdateHandler = { [weak self] st in
            if case .failed(let e) = st { MainActor.assumeIsolated { self?.summary = "Remote control stopped: \(e.localizedDescription)" } }
        }
        listener.start(queue: .main)
        return listener
    }

    // MARK: OSC

    private func receiveOSC(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                if let data, data.count <= 1024, let (address, args) = OSC.parse(data) { self?.handleOSC(address, args) }
                if error == nil { self?.receiveOSC(conn) } else { conn.cancel() }
            }
        }
    }

    private func handleOSC(_ address: String, _ args: [String]) {
        let parts = address.split(separator: "/").map { String($0).lowercased() }
        // "/versecast/…" still works: Stream Deck and Companion buttons were set up under the old name.
        guard parts.count >= 2, parts[0] == "euthus" || parts[0] == "versecast" else { return }
        // "/euthus/theme Azure" or "/euthus/theme/azure" both work; so does a Companion button sending 1.
        let value = (args.first ?? (parts.count > 2 ? parts[2...].joined(separator: " ") : nil)).map { String($0.prefix(200)) }
        if let err = perform(parts[1], value) { Log.write("remote osc \(address): \(err)") }
    }

    // MARK: HTTP

    /// One request is one short exchange: cap how many are open and give each a few seconds, so a stalled or hostile
    /// client can't tie the server up.
    private func acceptHTTP(_ conn: NWConnection) {
        guard openHTTP < 16 else { conn.cancel(); return }
        openHTTP += 1
        conn.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state { MainActor.assumeIsolated { self?.openHTTP -= 1 } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { conn.cancel() }
        receiveHTTP(conn, buffer: Data())
    }

    private static let headerLimit = 8_192, requestLimit = 8_192 + 16_384

    private func receiveHTTP(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                let headerDone = buf.range(of: Data("\r\n\r\n".utf8)) != nil
                if buf.count > Self.requestLimit || (!headerDone && buf.count > Self.headerLimit) {
                    conn.cancel()
                } else if let request = HTTPRequest(buf) {
                    self.respond(conn, to: request)
                } else if done || error != nil {
                    conn.cancel()
                } else {
                    self.receiveHTTP(conn, buffer: buf)
                }
            }
        }
    }

    /// The key from the `X-Euthus-Key` header or `?key=`, compared in constant time.
    private func authorised(_ req: HTTPRequest) -> Bool {
        let given = Array((req.headers["x-euthus-key"] ?? req.query["key"] ?? "").utf8), want = Array(key.utf8)
        var diff = given.count ^ want.count
        for i in 0..<given.count { diff |= Int(given[i] ^ (i < want.count ? want[i] : 0)) }
        return !want.isEmpty && diff == 0
    }

    private func respond(_ conn: NWConnection, to req: HTTPRequest) {
        var code = 200, type = "application/json", body: Data
        switch (req.method, req.path) {
        case (let m, _) where m != "GET" && m != "POST":
            code = 405; body = json(["ok": false, "error": "method not allowed"])
        // Everything but the page itself and the health check needs the key.
        case (_, let p) where !["/", "/remote", "/api/health"].contains(p) && !authorised(req):
            code = 401; body = json(["ok": false, "error": "missing or wrong key"])
        case ("GET", "/"), ("GET", "/remote"):
            type = "text/html; charset=utf-8"; body = Data(Self.remotePage.utf8)
        case ("GET", "/api/health"):
            body = json(["ok": true])
        case ("GET", "/api/status"):
            body = json(status())
        case (_, "/api/control"), (_, "/api/mode"), (_, "/api/theme"):
            // GET with ?action=next&value=… (handy for Companion's generic HTTP), or POST {"action": "next", "value": …}.
            var params = req.query
            if let obj = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any] {
                for (k, v) in obj { params[k] = "\(v)" }
            }
            let action = req.path == "/api/mode" ? "mode" : req.path == "/api/theme" ? "theme" : params["action"] ?? ""
            let value = (params["value"] ?? params["mode"] ?? params["theme"] ?? params["ref"]).map { String($0.prefix(200)) }
            if let err = perform(action.lowercased(), value) { code = 400; body = json(["ok": false, "error": err]) }
            else { body = json(["ok": true]) }
        default:
            code = 404; body = json(["ok": false, "error": "not found"])
        }
        // No Access-Control-Allow-Origin: a web page open on this network must not be able to drive the screen.
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 405: "Method Not Allowed"][code] ?? "Error"
        let head = "HTTP/1.1 \(code) \(reason)\r\n"
            + "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func json(_ obj: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// A phone-sized remote: open http://<this Mac>.local:8080 on any device on the church network.
    static let remotePage = """
    <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Euthus Remote</title><style>
    body{margin:0;font:16px -apple-system,system-ui,sans-serif;background:#111;color:#eee;padding:16px}
    h1{font-size:18px;margin:0 0 4px} #st{color:#999;font-size:13px;min-height:36px;margin-bottom:12px}
    .g{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-bottom:10px}
    button{font:600 17px -apple-system,system-ui;border:0;border-radius:12px;padding:20px 8px;background:#2a2a2a;color:#fff}
    button:active{opacity:.6} .a{background:#e8743b} .r{background:#d64541} .w{background:#eee;color:#111}
    form{display:flex;gap:8px;margin-top:6px} input{flex:1;font-size:17px;padding:12px;border-radius:10px;border:1px solid #444;background:#1c1c1c;color:#fff}
    </style></head><body><h1>Euthus</h1><div id="st">Connecting…</div>
    <div class="g"><button onclick="c('prev')">◀ Previous</button><button onclick="c('next')">Next ▶</button></div>
    <div class="g"><button class="a" onclick="c('show')">Show</button><button onclick="c('hide')">Clear</button>
    <button class="r" onclick="c('live')">LIVE on/off</button><button class="w" onclick="c('black')">Black</button></div>
    <div class="g"><button onclick="c('mode','auto')">Auto mode</button><button onclick="c('mode','manual')">Manual mode</button></div>
    <form onsubmit="c('goto',document.getElementById('r').value);return false"><input id="r" placeholder="John 3:16"><button class="a">Go</button></form>
    <script>
    var K=new URLSearchParams(location.search).get('key')||'',H={'Content-Type':'application/json','X-Euthus-Key':K};
    function m(t){document.getElementById('st').textContent=t}
    function c(a,v){fetch('/api/control',{method:'POST',headers:H,body:JSON.stringify({action:a,value:v})}).then(r=>r.json()).then(j=>{if(j.ok)s();else m(j.error)}).catch(()=>m('No connection'))}
    function s(){fetch('/api/status',{headers:H}).then(r=>r.status==401?Promise.reject('Open this page from the link in Euthus Settings (it includes the key)'):r.json()).then(j=>{m(
      (j.live||'Nothing on screen')+' · '+j.translation+' · '+j.mode+(j.outputsLive?'':' · LIVE off')+(j.blackout?' · BLACK':''))}).catch(e=>{if(typeof e=='string')m(e)})}
    s();setInterval(s,1500)
    </script></body></html>
    """
}

/// The parts of an OSC 1.0 message Euthus needs: the address and its arguments as text.
enum OSC {
    static func parse(_ data: Data) -> (String, [String])? {
        let bytes = [UInt8](data)
        var i = 0
        func string() -> String? {
            guard i < bytes.count, let end = bytes[i...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: bytes[i..<end], as: UTF8.self)
            i = (end + 4) & ~3          // past the terminator, padded to 4 bytes
            return s
        }
        func int32() -> UInt32? {
            guard i + 4 <= bytes.count else { return nil }
            defer { i += 4 }
            return bytes[i..<(i + 4)].reduce(0) { $0 << 8 | UInt32($1) }
        }
        guard bytes.first == UInt8(ascii: "/"), let address = string() else { return nil }
        guard i < bytes.count, let tags = string(), tags.hasPrefix(",") else { return (address, []) }
        var args: [String] = []
        for t in tags.dropFirst() {
            switch t {
            case "s", "S": if let s = string() { args.append(s) }
            case "i": if let v = int32() { args.append(String(Int32(bitPattern: v))) }
            case "f": if let v = int32() { args.append(String(Float(bitPattern: v))) }
            case "T": args.append("true")
            case "F": args.append("false")
            default: return (address, args)
            }
        }
        return (address, args)
    }
}

struct HTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]      // names lower-cased
    let body: Data

    /// Nil until the whole request (headers and any body) has arrived.
    init?(_ data: Data) {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return nil }
        let pairs = lines.dropFirst().compactMap { line -> (String, String)? in
            let kv = line.split(separator: ":", maxSplits: 1)
            return kv.count == 2 ? (kv[0].lowercased(), kv[1].trimmingCharacters(in: .whitespaces)) : nil
        }
        let fields = Dictionary(pairs, uniquingKeysWith: { $1 })
        let length = fields["content-length"].flatMap { Int($0) } ?? 0
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        method = String(first[0]).uppercased()
        headers = fields
        let comps = URLComponents(string: String(first[1]))
        path = comps?.path ?? "/"
        query = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        self.body = Data(body.prefix(length))
    }
}
