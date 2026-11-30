import CryptoKit
import Foundation
import Network

/// What linked Macs share: the live picture. Each Mac keeps its own outputs, themes and per-output translations,
/// so one can feed the livestream while the other drives the projector and confidence screen.
struct LinkState: Codable, Equatable {
    var live: LiveContent?
    var outputsLive = true
    var blackout = false
    var cleared: Bool?      // optional so a Mac on the previous build still decodes our messages
    var alert: String?
    var padKey: Int?        // key of the song on Program (0 = C … 11 = B), so the Mac with MainStage can play the pad
    var translation = ""
}

private struct LinkMessage: Codable {
    var from: String        // sender's instance id
    var name: String        // sender's Mac name, for the UI
    var at: Double          // when the sender's state last changed; the newest state wins
    var listening: Bool
    var state: LinkState
}

/// Finds other Anthem Macs on the local network (Bonjour) and keeps their live state in step.
/// Either Mac can drive: whichever changed most recently is what every linked Mac shows.
@MainActor
final class LinkService: ObservableObject {
    static let serviceType = "_anthem._tcp"

    struct Peer: Identifiable, Equatable {
        let id: String
        var name: String
        var listening: Bool
        var seen: Date
    }

    @Published private(set) var peers: [Peer] = []
    @Published private(set) var running = false
    var onReceive: ((LinkState) -> Void)?

    /// Macs link only when they share this code (Settings › Linked Macs). Every message is signed with it, so a device on
    /// the network that doesn't know it can't change what the screens show.
    var code = "" {
        didSet {
            guard code != oldValue else { return }
            key = Self.key(for: code)
            // Reconnect everyone under the new code once typing has paused, not on every keystroke.
            recode?.cancel()
            guard running else { return }        // not linked yet (launch): start() uses the new key anyway
            recode = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.running else { return }
                self.stop(); self.start()
            }
        }
    }
    private var key = LinkService.key(for: "")
    private var recode: Task<Void, Never>?
    static func key(for code: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data(("anthem-link:" + code.uppercased().filter { !$0.isWhitespace }).utf8)))
    }
    /// Other Anthem Macs that answered with a different code, so the operator can see why they don't link.
    @Published private(set) var unpaired = 0
    private var rejected = Set<ObjectIdentifier>()

    let instance = UUID().uuidString
    let name = Host.current().localizedName ?? "Mac"
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connections: [NWConnection] = []
    private var peerOf: [ObjectIdentifier: String] = [:]
    private var state = LinkState()
    private var listening = false
    private var changedAt = 0.0
    private var seeded = false
    private var heartbeat: Timer?

    func start() {
        guard !running else { return }
        running = true
        do {
            let l = try NWListener(using: .tcp)
            l.service = NWListener.Service(name: instance, type: Self.serviceType)
            l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.adopt(c) } }
            l.stateUpdateHandler = { state in if case .failed(let e) = state { Log.write("link listener failed: \(e)") } }
            l.start(queue: .main)
            listener = l
        } catch { Log.write("link listener error: \(error)") }

        let b = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in MainActor.assumeIsolated { self?.found(results) } }
        b.start(queue: .main)
        browser = b

        heartbeat = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.broadcast()
                let stale = Date().addingTimeInterval(-7)
                if self.peers.contains(where: { $0.seen < stale }) { self.peers.removeAll { $0.seen < stale } }
            }
        }
        Log.write("link started as \(name)")
    }

    func stop() {
        guard running else { return }
        running = false
        heartbeat?.invalidate(); heartbeat = nil
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        connections.forEach { $0.cancel() }
        connections = []; peerOf = [:]; peers = []; rejected = []; unpaired = 0
    }

    /// Called whenever this Mac's live state may have changed (including after applying a peer's state,
    /// in which case it's unchanged and nothing is sent back).
    func publish(_ new: LinkState, listening nowListening: Bool) {
        let listeningChanged = nowListening != listening
        listening = nowListening
        guard new != state else { if listeningChanged { broadcast() }; return }
        state = new
        // The state a Mac starts up with is not a change: joining mid-service must not blank the others.
        guard seeded else { seeded = true; return }
        // Monotonic past anything a peer has sent, so a small clock difference between Macs can't lose a change.
        changedAt = max(Date().timeIntervalSince1970, changedAt + 0.001)
        broadcast()
    }

    // MARK: Connections

    private func found(_ results: Set<NWBrowser.Result>) {
        for r in results {
            guard case .service(let peer, _, _, _) = r.endpoint, peer != instance else { continue }
            // One connection per pair: the Mac with the larger id dials.
            guard instance > peer, !peerOf.values.contains(peer) else { continue }
            let c = NWConnection(to: r.endpoint, using: .tcp)
            peerOf[ObjectIdentifier(c)] = peer
            adopt(c)
        }
    }

    private func adopt(_ c: NWConnection) {
        connections.append(c)
        c.stateUpdateHandler = { [weak self, weak c] s in
            MainActor.assumeIsolated {
                guard let self, let c else { return }
                switch s {
                case .ready: self.send(self.message(), on: c)
                case .failed, .cancelled: self.drop(c)
                default: break
                }
            }
        }
        c.start(queue: .main)
        receive(on: c)
    }

    private func drop(_ c: NWConnection) {
        if rejected.remove(ObjectIdentifier(c)) != nil { unpaired = rejected.count }
        if let peer = peerOf.removeValue(forKey: ObjectIdentifier(c)) { peers.removeAll { $0.id == peer } }
        connections.removeAll { $0 === c }
        c.cancel()
    }

    // MARK: Messages (4-byte length + 32-byte HMAC-SHA256 of the JSON + JSON)

    private func message() -> LinkMessage {
        LinkMessage(from: instance, name: name, at: changedAt, listening: listening, state: state)
    }

    private func broadcast() {
        let m = message()
        for c in connections where c.state == .ready { send(m, on: c) }
    }

    private func send(_ m: LinkMessage, on c: NWConnection) {
        guard let body = try? JSONEncoder().encode(m) else { return }
        var len = UInt32(body.count + 32).bigEndian
        var frame = Data(bytes: &len, count: 4)
        frame.append(Data(HMAC<SHA256>.authenticationCode(for: body, using: key)))
        frame.append(body)
        c.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func receive(on c: NWConnection) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self, weak c] head, _, done, error in
            MainActor.assumeIsolated {
                guard let self, let c else { return }
                guard error == nil, !done, let head, head.count == 4 else { self.drop(c); return }
                let len = Int(head.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
                guard len > 32, len < 4_000_000 else { self.drop(c); return }
                c.receive(minimumIncompleteLength: len, maximumLength: len) { [weak self, weak c] frame, _, _, error in
                    MainActor.assumeIsolated {
                        guard let self, let c else { return }
                        guard error == nil, let frame, frame.count == len else { self.drop(c); return }
                        let mac = frame.prefix(32), body = frame.dropFirst(32)
                        guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: body, using: self.key) else {
                            // Another Anthem with a different code (or not Anthem at all): ignore it, keep listening, count it once.
                            if self.rejected.insert(ObjectIdentifier(c)).inserted { self.unpaired = self.rejected.count; Log.write("link: message with the wrong code ignored") }
                            self.receive(on: c); return
                        }
                        guard let m = try? JSONDecoder().decode(LinkMessage.self, from: body) else { self.drop(c); return }
                        self.handle(m, from: c)
                        self.receive(on: c)
                    }
                }
            }
        }
    }

    private func handle(_ m: LinkMessage, from c: NWConnection) {
        peerOf[ObjectIdentifier(c)] = m.from
        let peer = Peer(id: m.from, name: m.name, listening: m.listening, seen: Date())
        if let i = peers.firstIndex(where: { $0.id == m.from }) { peers[i] = peer } else { peers.append(peer) }
        // A clock far ahead would win every "newest wins" comparison from then on: ignore such a message's state.
        guard m.at > changedAt, m.at < Date().timeIntervalSince1970 + 120, m.state != state else { return }
        changedAt = m.at
        state = m.state
        onReceive?(m.state)
    }
}
