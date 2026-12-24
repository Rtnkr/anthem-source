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
    // The checks the app already carried, now run on every change instead of only by hand.
    func testServicePlan() { XCTAssertTrue(ServicePlan.selfTest()) }
    func testChordPro() { XCTAssertTrue(ChordPro.selfTest()) }
    func testIndianLanguageMapping() { XCTAssertTrue(IndicSpeech.selfTest()) }
    func testLicence() { XCTAssertTrue(Licence.selfTest()) }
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

final class AssistantTests: XCTestCase {
    private func asks(_ tool: String, _ input: [String: Any] = [:]) -> AssistantPolicy.Question? {
        AssistantPolicy.question("mcp__anthem__" + tool, input) { $0 == "S1" ? "Way Maker" : nil }
    }

    /// Whatever can change the screens, the open service or remove something needs the operator's click.
    func testScreenChangesNeedApproval() {
        for a in RemoteControl.actions { XCTAssertNotNil(asks("anthem_control", ["action": a]), a) }
        XCTAssertNotNil(asks("anthem_listen", ["on": true]))
        XCTAssertNotNil(asks("anthem_set_service", ["date": "2026-12-27", "items": []]))
        XCTAssertNotNil(asks("anthem_delete", ["id": "S1"]))
        XCTAssertNotNil(asks("anthem_make_motion_background", ["html": "x", "theme": "Azure"]))
        XCTAssertNotNil(asks("anthem_added_later"), "a tool nobody has judged yet")
        XCTAssertNotNil(AssistantPolicy.question("Bash", [:]) { _ in nil })
        XCTAssertNotNil(AssistantPolicy.question("anthem_get", [:]) { _ in nil }, "not from Anthem's own connector")
    }

    func testPreparingRunsWithoutAsking() {
        for t in ["anthem_overview", "anthem_get", "anthem_verse", "anthem_save_song", "anthem_import_song", "anthem_save_deck", "anthem_make_graphic"] {
            XCTAssertNil(asks(t), t)
        }
        XCTAssertNil(asks("anthem_make_motion_background", ["html": "x"]))
    }

    func testQuestionsUseNamesNotIds() {
        XCTAssertEqual(asks("anthem_control", ["action": "slide", "value": "S1:1"])?.title, "Show “Way Maker”, slide 2, on the screens?")
        XCTAssertEqual(asks("anthem_set_service", ["date": "2026-12-27", "items": [["kind": "song", "refID": "S1"], ["kind": "sermon"]]])?.detail, "Anthem opens that date.\n1. Way Maker\n2. Sermon")
    }

    /// Every screen action has its own words, not the fallback's raw action name.
    func testEveryActionReadsPlainly() {
        for a in RemoteControl.actions { XCTAssertFalse(asks("anthem_control", ["action": a, "value": "1"])!.title.hasPrefix("Change the screens"), a) }
        XCTAssertEqual(asks("anthem_control", ["action": "live", "value": "off"])?.title, "Take the screens off air?")
    }

    func testLinesSplitAcrossReads() {
        var b = LineBuffer()
        let bytes = Data("{\"t\":\"యేసు\"}\n{\"n\":2}\n{\"n\"".utf8)
        XCTAssertEqual(b.add(bytes.prefix(8)), [])          // cut inside a Telugu letter
        XCTAssertEqual(b.add(bytes.dropFirst(8)).map { String(decoding: $0, as: UTF8.self) }, ["{\"t\":\"యేసు\"}", "{\"n\":2}"])
        XCTAssertEqual(b.add(Data(":3}\n".utf8)), [Data("{\"n\":3}".utf8)])
    }

    /// Requests from outside follow the same rules, by operation; one added later asks until someone judges it.
    func testOutsideRequestsAsk() {
        func q(_ op: String, _ i: [String: Any] = [:]) -> AssistantPolicy.Question? { AssistantPolicy.question(op: op, i) { _ in nil } }
        for op in ["control", "listen", "delete", "service", "addedlater"] { XCTAssertNotNil(q(op), op) }
        XCTAssertNotNil(q("motion", ["theme": "Azure"]))
        for op in ["overview", "get", "verse", "song", "deck", "graphic", "motion", "motionstatus"] { XCTAssertNil(q(op), op) }
    }

    func testConnectorIsToldFromPhones() {
        func req(_ h: String) -> HTTPRequest { HTTPRequest(Data("POST /api/control HTTP/1.1\r\n\(h)\r\n\r\n".utf8))! }
        XCTAssertTrue(RemoteControl.isAssistant(req("X-Anthem-Client: assistant")))
        XCTAssertTrue(RemoteControl.isAssistant(req("User-Agent: Anthem/26 CFNetwork/3896 Darwin/27.3.0")), "connector up to 1.3.2")
        XCTAssertFalse(RemoteControl.isAssistant(req("User-Agent: Mozilla/5.0 (iPhone) Safari")))
    }

    @MainActor func testAnswersOnceAndGivesUp() async throws {
        _ = NSApplication.shared
        let a = OutsideApprovals(); a.patience = .milliseconds(100)
        var said: [String?] = []
        let q = AssistantPolicy.Question(title: "t", button: "b")
        a.ask(q) { said.append($0) }
        a.answer(a.waiting[0].id, true)
        XCTAssertEqual(said, [nil])
        for _ in 0..<4 { a.ask(q) { said.append($0) } }
        XCTAssertEqual(said.count, 2, "a fourth question is refused at once")
        let late = a.waiting[0].id
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(said.count, 5); XCTAssertTrue(a.waiting.isEmpty)
        a.answer(late, true)
        XCTAssertEqual(said.count, 5, "a late click does nothing")
    }
}
