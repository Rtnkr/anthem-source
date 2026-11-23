// Makes Anthem Pro licence keys, signed with the private key in this Mac's login keychain ("Euthus licence signing").
//   swift tools/licence/make_licence.swift --init                    # once: create the key pair, print the public key
//   swift tools/licence/make_licence.swift "Church name" email [YYYY-MM-DD]   # a key; no date = lifetime
import CryptoKit
import Foundation

func keychain(_ args: [String]) -> (out: String, ok: Bool) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/security"); p.arguments = args
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit()
    let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)!.trimmingCharacters(in: .whitespacesAndNewlines)
    return (out, p.terminationStatus == 0)
}
func b64url(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }

let service = "Euthus licence signing"   // keychain item created before the rename; renaming it would lose the signing key
let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--init" {
    if keychain(["find-generic-password", "-s", service, "-w"]).ok { print("A signing key already exists; not replacing it."); exit(1) }
    let key = Curve25519.Signing.PrivateKey()
    guard keychain(["add-generic-password", "-s", service, "-a", "anthem", "-w", key.rawRepresentation.base64EncodedString()]).ok else { print("keychain write failed"); exit(1) }
    print("public key (put in Licence.swift):", key.publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}
guard args.count >= 2 else { print("usage: make_licence.swift \"Church name\" email [YYYY-MM-DD]"); exit(1) }
let stored = keychain(["find-generic-password", "-s", service, "-w"])
guard stored.ok, let raw = Data(base64Encoded: stored.out), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { print("no signing key; run --init"); exit(1) }
var body: [String: Any] = ["name": args[0], "email": args[1], "plan": "pro", "issued": ISO8601DateFormatter().string(from: Date())]
if args.count > 2 { body["expires"] = args[2] + "T23:59:59Z" }
let json = try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
print(b64url(json) + "." + b64url(try! key.signature(for: json)))
