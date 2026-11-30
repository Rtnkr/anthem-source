import AVFoundation
import CryptoKit
import XCTest
@testable import Anthem

final class SettingsTests: XCTestCase {
    /// One value a newer version wrote (or a damaged entry) must not reset everything else.
    func testUnknownValueKeepsTheRest() throws {
        var s = AppSettings()
        s.remoteKey = "keepthiskey12345"; s.oscPort = 9000; s.linkCode = "ABC123"
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        json["verseMode"] = "SomethingNew"
        json["custom"] = [["not": "a command"]]
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.verseMode, AppSettings().verseMode)
        XCTAssertEqual(back.remoteKey, "keepthiskey12345")
        XCTAssertEqual(back.oscPort, 9000)
        XCTAssertEqual(back.linkCode, "ABC123")
        XCTAssertTrue(back.custom.isEmpty)
    }

    func testOlderSettingsGetANewPairingCode() throws {
        let back = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"link": true}"#.utf8))
        XCTAssertEqual(back.linkCode.count, 6)
        XCTAssertTrue(back.oscTrusted.isEmpty)
    }

    @MainActor func testUnreadableSettingsAreKept() {
        XCTAssertNil(AppState.decodeOrKeep(AppSettings.self, Data("not json".utf8), key: "anthem-tests-settings"))
    }
}

final class NetworkTests: XCTestCase {
    @MainActor func testPairingCodeKey() {
        let a = LinkService.key(for: "abc 123"), b = LinkService.key(for: "ABC123"), c = LinkService.key(for: "ABC124")
        let body = Data("hello".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: body, using: a)
        XCTAssertTrue(HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: body, using: b), "case and spaces don't matter")
        XCTAssertFalse(HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: body, using: c))
    }

    func testNegativeContentLengthIsNotACrash() {
        let raw = "POST /api/control HTTP/1.1\r\nContent-Length: -1\r\n\r\nbody"
        let req = HTTPRequest(Data(raw.utf8))
        XCTAssertNotNil(req)
        XCTAssertEqual(req?.body.count, 0)
    }

    @MainActor func testOSCTrustedAddresses() {
        XCTAssertEqual(RemoteControl.normalised("::ffff:192.168.1.5%en0"), "192.168.1.5")
        let r = RemoteControl()
        r.configure(enabled: false, oscPort: 0, httpPort: 0, key: "k", trusted: "192.168.1.20, 10.0.0.9")
        func ep(_ h: String) -> NWEndpointShim { .init(h) }
        XCTAssertTrue(r.oscAllowed(from: ep("127.0.0.1").endpoint))
        XCTAssertTrue(r.oscAllowed(from: ep("192.168.1.20").endpoint))
        XCTAssertFalse(r.oscAllowed(from: ep("192.168.1.66").endpoint))
    }
}

import Network
struct NWEndpointShim {
    let endpoint: NWEndpoint
    init(_ host: String) { endpoint = .hostPort(host: NWEndpoint.Host(host), port: 8000) }
}

final class SyncTests: XCTestCase {
    /// A Mac whose library failed to load must not tell the others to delete theirs.
    func testEmptyLibraryDoesNotDeleteEverywhere() {
        var book: [String: Stamped<String>] = [:]
        SyncBook.record(["a": "A", "b": "B"], into: &book, now: Date())
        SyncBook.record([String: String](), into: &book, now: Date())
        XCTAssertEqual(book.values.filter { $0.value != nil }.count, 2)
        // Deleting one by one still works.
        SyncBook.record(["a": "A"], into: &book, now: Date())
        XCTAssertNil(book["b"]?.value)
    }
}

final class SelfChecks: XCTestCase {
    func testPadKeys() {
        XCTAssertEqual(PadMIDI.program(forKey: "C"), 0)
        XCTAssertEqual(PadMIDI.program(forKey: "Bb"), 10)
        XCTAssertEqual(PadMIDI.program(forKey: "F#m"), 6)
        XCTAssertEqual(PadMIDI.program(forKey: "Cb"), 11)
        XCTAssertNil(PadMIDI.program(forKey: "H"))
        XCTAssertNil(PadMIDI.program(forKey: nil))
    }

    // The checks the app already carried, now run on every change instead of only by hand.
    func testServicePlan() { XCTAssertTrue(ServicePlan.selfTest()) }
    func testChordPro() { XCTAssertTrue(ChordPro.selfTest()) }
    func testIndianLanguageMapping() { XCTAssertTrue(IndicSpeech.selfTest()) }
    func testLicence() { XCTAssertTrue(Licence.selfTest()) }
}

final class PadTests: XCTestCase {
    func testKeyFromFileName() {
        XCTAssertEqual(PadPlayer.key(forFileName: "C.wav"), 0)
        XCTAssertEqual(PadPlayer.key(forFileName: "Pad C#.m4a"), 1)
        XCTAssertEqual(PadPlayer.key(forFileName: "Worship Pad - Db.aif"), 1)
        XCTAssertEqual(PadPlayer.key(forFileName: "F sharp.wav"), 6)
        XCTAssertEqual(PadPlayer.key(forFileName: "Em pad.wav"), 4)
        XCTAssertEqual(PadPlayer.key(forFileName: "A Warm Pad - E.wav"), 4, "the last key word wins")
        XCTAssertEqual(PadPlayer.key(forFileName: "Bb.mp3"), 10)
        XCTAssertNil(PadPlayer.key(forFileName: "Warm pad.wav"))
    }

    func testKeyFromChords() {
        XCTAssertEqual(PadPlayer.key(fromChords: "[G]Amazing [C]grace how [G]sweet the [D]sound"), 7)
        XCTAssertEqual(PadPlayer.key(fromChords: "Verse 1:\nD    A    Bm   G\nWords here\nD    A    G"), 2)
        XCTAssertEqual(PadPlayer.key(fromChords: "[Chorus]\n[F#m]Words [D]more"), 6, "a section label isn't a chord; ties go to the first chord")
        XCTAssertNil(PadPlayer.key(fromChords: "Just words\nno chords"))
    }

    /// The built-in pad's sound (General MIDI Warm Pad) is in the instrument bank every Mac ships with.
    func testBuiltInPadSoundLoads() throws {
        let engine = AVAudioEngine(), sampler = AVAudioUnitSampler()
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        XCTAssertNoThrow(try sampler.loadSoundBankInstrument(at: bank, program: 89, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB)))
    }
}

final class SyncDeletionTests: XCTestCase {
    /// decks.json failed to load, so the library seeded its default deck: the other decks must not be deleted elsewhere.
    func testUnloadedCategoryNeverDeletes() {
        var book: [String: Stamped<String>] = [:]
        SyncBook.record(["a": "A", "b": "B", "c": "C"], into: &book, now: Date())
        SyncBook.record(["seed": "Announcements"], into: &book, now: Date(), deletions: false)
        XCTAssertEqual(book.values.filter { $0.value != nil }.count, 4)
    }

    @MainActor func testThisMacCountsAsLocalForOSC() {
        XCTAssertTrue(RemoteControl.ownAddresses().contains("127.0.0.1"))
        XCTAssertGreaterThan(RemoteControl.ownAddresses().count, 3, "the Mac's own network addresses are included")
    }
}
