import Darwin
import Foundation
import Network

/// Lets a Stream Deck, Bitfocus Companion, a lighting desk or a phone drive Anthem over the local network.
/// OSC (UDP): `/anthem/next`, `/anthem/theme "Azure"` … · HTTP: `GET /api/status`, `POST /api/control`,
/// and a small remote-control page at `/`. Off unless switched on in Settings → Remote control.
@MainActor
final class RemoteControl: ObservableObject {
    /// Runs an action ("next", "theme", …) with an optional value; returns an error message, or nil when it worked.
    var perform: (String, String?) -> String? = { _, _ in "not ready" }
    /// The current state, as JSON for `/api/status`.
    var status: () -> [String: Any] = { [:] }
    /// The phone remote's lists: `/api/library`, `/api/slides?id=`, `/api/chapter` (nil = not found).
    var data: (String, [String: String]) -> [String: Any]? = { _, _ in nil }
    /// JPEGs for the phone: `/api/screen.jpg?which=program|preview` (what the screen shows / the picked verse) and
    /// `/api/thumb.jpg?id=&i=` or `?item=` (a slide or service item as it would look).
    var picture: (String, [String: String]) -> Data? = { _, _ in nil }
    /// The AI assistant's reads and edits (`POST /api/ai`, see AIControl.swift); answers later when it draws a graphic.
    var ai: (Data, @escaping ([String: Any]) -> Void) -> Void = { _, done in done(["ok": false, "error": "not ready"]) }

    /// Asks the operator about an outside assistant's request (operation, its input): nil = go ahead, else the refusal.
    var approve: (String, [String: Any], @escaping (String?) -> Void) -> Void = { _, _, done in done("not ready") }
    /// Known only to Ask Anthem's own process, whose requests the operator has already answered in its column.
    static let panelToken = UUID().uuidString

    @Published private(set) var summary = "Off"
    private var osc: NWListener?
    private var http: NWListener?
    private var oscPort: UInt16 = 0, httpPort: UInt16 = 0
    private var key = ""
    private var trusted: Set<String> = []
    private var openHTTP = 0
    /// Connections waiting on a slow AI request (a graphic takes a few seconds), spared the 5-second cut-off.
    private var slow = Set<ObjectIdentifier>()

    static let actions = ["next", "prev", "show", "hide", "black", "live", "theme", "mode", "goto", "translation",
                          "nextslide", "prevslide", "alert", "hidealert",
                          "plan", "slide", "browse", "select", "chapter", "showselected", "toggleclear"]

    func configure(enabled: Bool, oscPort: Int, httpPort: Int, key: String, trusted: String = "") {
        self.key = key     // a changed key applies at once, without restarting the listeners
        self.trusted = Set(trusted.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { Self.normalised(String($0)) })
        let o = UInt16(clamping: oscPort), h = UInt16(clamping: httpPort)
        if enabled, osc != nil, http != nil, o == self.oscPort, h == self.httpPort { return }
        stop()
        guard enabled else { return }
        self.oscPort = o; self.httpPort = h
        osc = listen(.udp, port: o) { [weak self] conn in self?.receiveOSC(conn) }
        http = listen(.tcp, port: h) { [weak self] conn in self?.acceptHTTP(conn) }
        summary = osc == nil && http == nil ? "Couldn't open ports \(o) and \(h). Try other ports." : "OSC on UDP \(o) · web on http://\(Self.hostName):\(h)"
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
            if case .failed(let e) = st { MainActor.assumeIsolated { self?.summary = "Remote control stopped. \(e.localizedDescription)" } }
        }
        listener.start(queue: .main)
        return listener
    }

    // MARK: OSC

    /// "::ffff:192.168.1.5%en0" → "192.168.1.5", so the trusted list can hold plain addresses.
    static func normalised(_ host: String) -> String {
        var h = host.split(separator: "%").first.map(String.init) ?? host
        if h.lowercased().hasPrefix("::ffff:") { h = String(h.dropFirst(7)) }
        return h.lowercased()
    }

    /// This Mac's own network addresses: Companion on this Mac often sends to the Mac's network address, not 127.0.0.1.
    static func ownAddresses() -> Set<String> {
        var out: Set<String> = ["127.0.0.1", "::1", "localhost"]
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return out }
        defer { freeifaddrs(list) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let a = p.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) || a.pointee.sa_family == UInt8(AF_INET6) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.insert(normalised(String(cString: host)))
            }
        }
        return out
    }

    /// The last device whose OSC was ignored, so Settings can offer to trust it with one click.
    @Published private(set) var lastRefused: String?

    /// OSC has no key: it's taken from this Mac (Companion, Stream Deck software) and from the trusted addresses only.
    func oscAllowed(from endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        let h = Self.normalised("\(host)")
        return trusted.contains(h) || Self.ownAddresses().contains(h)
    }

    private func receiveOSC(_ conn: NWConnection) {
        let allowed = oscAllowed(from: conn.endpoint)
        if !allowed, case .hostPort(let host, _) = conn.endpoint {
            let h = Self.normalised("\(host)")
            if lastRefused != h { lastRefused = h; Log.write("remote osc from \(h) ignored: not this Mac or a trusted address") }
        }
        conn.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                if allowed, let data, data.count <= 1024, let (address, args) = OSC.parse(data) { self?.handleOSC(address, args) }
                if error == nil { self?.receiveOSC(conn) } else { conn.cancel() }
            }
        }
    }

    private func handleOSC(_ address: String, _ args: [String]) {
        let parts = address.split(separator: "/").map { String($0).lowercased() }
        // "/euthus/…" and "/versecast/…" still work: Stream Deck and Companion buttons were set up under the old names.
        guard parts.count >= 2, parts[0] == "anthem" || parts[0] == "euthus" || parts[0] == "versecast" else { return }
        // "/anthem/theme Azure" or "/anthem/theme/azure" both work; so does a Companion button sending 1.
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
            if case .cancelled = state { MainActor.assumeIsolated { self?.openHTTP -= 1; self?.slow.remove(ObjectIdentifier(conn)) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            MainActor.assumeIsolated { if self?.slow.contains(ObjectIdentifier(conn)) != true { conn.cancel() } }
        }
        receiveHTTP(conn, buffer: Data())
    }

    // An AI graphic's HTML or a long song can be a few hundred KB.
    private static let headerLimit = 8_192, requestLimit = 8_192 + maxBody
    nonisolated static let maxBody = 1_048_576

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

    /// The key from the `X-Anthem-Key` header (`X-Euthus-Key` from controllers set up before the rename) or `?key=`, compared in constant time.
    private func authorised(_ req: HTTPRequest) -> Bool {
        let given = Array((req.headers["x-anthem-key"] ?? req.headers["x-euthus-key"] ?? req.query["key"] ?? "").utf8), want = Array(key.utf8)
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
            let act = { [weak self] in
                guard let self else { return }
                let err = perform(action.lowercased(), value)
                send(conn, code: err == nil ? 200 : 400, type: "application/json", body: json(err.map { ["ok": false, "error": $0] } ?? ["ok": true]), cache: "no-store")
            }
            // A phone, Stream Deck or desk is a person pressing a button; an assistant has to be allowed.
            if Self.isAssistant(req) { ask(conn, req, "control", ["action": action, "value": value ?? ""], then: act) } else { act() }
            return
        case ("GET", "/api/library"), ("GET", "/api/slides"), ("GET", "/api/chapter"):
            if let obj = data(req.path, req.query) { body = json(obj) } else { code = 404; body = json(["ok": false, "error": "not found"]) }
        case ("POST", "/api/ai") where !Self.isLoopback(conn.endpoint):
            // The assistant's edits (create, delete, replace the service, render HTML) come only from anthem-mcp on this Mac.
            code = 403; body = json(["ok": false, "error": "the AI connector works only from this Mac"])
        case ("POST", "/api/ai"):
            let input = (try? JSONSerialization.jsonObject(with: req.body) as? [String: Any]) ?? [:]
            ask(conn, req, input["op"] as? String ?? "overview", input) { [weak self] in      // no op: aiRequest explains the mistake
                self?.ai(req.body) { [weak self] obj in
                    guard let self else { return }
                    self.send(conn, code: obj["ok"] as? Bool == false ? 400 : 200, type: "application/json", body: self.json(obj), cache: "no-store")
                }
            }
            return
        case ("GET", "/api/screen.jpg"), ("GET", "/api/thumb.jpg"):
            if let jpg = picture(req.path, req.query) { type = "image/jpeg"; body = jpg }
            else { code = 404; body = json(["ok": false, "error": "nothing to draw"]) }
        default:
            code = 404; body = json(["ok": false, "error": "not found"])
        }
        send(conn, code: code, type: type, body: body,
             cache: req.path == "/api/thumb.jpg" && req.query["v"] != nil ? "private, max-age=86400" : "no-store")
    }

    /// Runs `then` once the operator allows it (at once for Ask Anthem's own process, or when nothing needs asking).
    private func ask(_ conn: NWConnection, _ req: HTTPRequest, _ op: String, _ input: [String: Any], then: @escaping () -> Void) {
        let id = ObjectIdentifier(conn)
        slow.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 70) { [weak self] in MainActor.assumeIsolated { self?.slow.remove(id); conn.cancel() } }
        if req.headers["x-anthem-panel"] == Self.panelToken { return then() }
        approve(op, input) { [weak self] refusal in
            guard let self else { return }
            if let refusal { send(conn, code: 400, type: "application/json", body: json(["ok": false, "error": refusal]), cache: "no-store") } else { then() }
        }
    }

    /// The connector says so; versions up to 1.3.2 are known by the name macOS gave their requests.
    nonisolated static func isAssistant(_ req: HTTPRequest) -> Bool {
        let agent = req.headers["user-agent"] ?? ""
        return req.headers["x-anthem-client"] == "assistant" || agent.hasPrefix("Anthem/") || agent.hasPrefix("anthem-mcp")
    }

    static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || a.asIPv4?.isLoopback == true   // ::ffff:127.0.0.1 from a dual-stack listener
        case .name(let n, _): return n == "localhost"
        @unknown default: return false
        }
    }

    private func send(_ conn: NWConnection, code: Int, type: String, body: Data, cache: String) {
        // No Access-Control-Allow-Origin: a web page open on this network must not be able to drive the screen.
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed"][code] ?? "Error"
        let head = "HTTP/1.1 \(code) \(reason)\r\n"
            + "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: \(cache)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func json(_ obj: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    static var remotePage: String { PhoneRemote.page }
}

/// The parts of an OSC 1.0 message Anthem needs: the address and its arguments as text.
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
        // A negative or absurd length is a broken (or hostile) request, not a crash: treat it as no body.
        let length = min(max(fields["content-length"].flatMap { Int($0) } ?? 0, 0), RemoteControl.maxBody)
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
