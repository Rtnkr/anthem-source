import CryptoKit
import Foundation

/// Euthus Pro, checked offline: the key is `base64url(json).base64url(Ed25519 signature)`, made by
/// tools/licence/make_licence.swift with the private key in the maker's keychain. No server, works without internet.
struct Licence: Codable, Equatable {
    var name: String
    var email: String
    var plan: String
    var expires: Date?

    static let publicKey = "7ikTLdDA8uh102wfhDC+4N6qfHZqOT3Wrbvwvfeu0fk="

    /// The licence in `key` if the signature is ours and it hasn't expired; nil otherwise.
    static func verify(_ key: String, publicKey: String = publicKey, now: Date = Date()) -> Licence? {
        let parts = key.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").map(String.init)
        guard parts.count == 2, let body = data(parts[0]), let sig = data(parts[1]),
              let pk = Data(base64Encoded: publicKey).flatMap({ try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }),
              pk.isValidSignature(sig, for: body) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let l = try? decoder.decode(Licence.self, from: body), l.plan == "pro" else { return nil }
        if let e = l.expires, e < now { return nil }
        return l
    }

    private static func data(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        return Data(base64Encoded: b)
    }

    /// The key saved on this Mac.
    static var saved: String? {
        get { UserDefaults.standard.string(forKey: "licenceKey") }
        set { UserDefaults.standard.set(newValue, forKey: "licenceKey") }
    }

    /// `VC_LICENCETEST=1`: a signed key unlocks, a tampered, foreign or expired one doesn't.
    static func selfTest() -> Bool {
        var ok = true
        func check(_ c: Bool, _ name: String) { if !c { ok = false; print("licence FAIL:", name) } }
        func b64url(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        let k = Curve25519.Signing.PrivateKey(), pub = k.publicKey.rawRepresentation.base64EncodedString()
        func make(_ json: String, with key: Curve25519.Signing.PrivateKey? = nil) -> String {
            let d = Data(json.utf8); return b64url(d) + "." + b64url(try! (key ?? k).signature(for: d))
        }
        let lifetime = make(#"{"email":"a@b.c","name":"Church","plan":"pro"}"#)
        check(verify(lifetime, publicKey: pub)?.name == "Church", "lifetime key unlocks")
        check(verify(" " + lifetime + "\n", publicKey: pub) != nil, "pasted with spaces")
        let dated = make(#"{"email":"a@b.c","expires":"2026-12-31T23:59:59Z","name":"Church","plan":"pro"}"#)
        let before = ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z")!, after = ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!
        check(verify(dated, publicKey: pub, now: before) != nil, "yearly key before expiry")
        check(verify(dated, publicKey: pub, now: after) == nil, "yearly key after expiry")
        let parts = lifetime.split(separator: ".")
        let forged = b64url(Data(#"{"email":"x@y.z","name":"Other","plan":"pro"}"#.utf8)) + "." + parts[1]
        check(verify(forged, publicKey: pub) == nil, "edited body rejected")
        check(verify(make(#"{"email":"a@b.c","name":"Church","plan":"pro"}"#, with: Curve25519.Signing.PrivateKey()), publicKey: pub) == nil, "someone else's key rejected")
        check(verify(make(#"{"email":"a@b.c","name":"Church","plan":"free"}"#), publicKey: pub) == nil, "non-pro plan rejected")
        check(verify("garbage", publicKey: pub) == nil && verify("", publicKey: pub) == nil, "junk rejected")
        return ok
    }
}
