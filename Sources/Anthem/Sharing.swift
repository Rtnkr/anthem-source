import Foundation

// MARK: - Files that travel with services, decks and themes

/// Pictures, videos and slide pages are absolute paths on this Mac. When they travel (in a .anthem file or the sync folder)
/// each path becomes "euthus-file:<name>" with the file beside it, and the receiving Mac keeps its copy in Media/Shared.
enum SharedFiles {
    // File format token kept from before the rename: shared with already-exported files, older Macs and Windows (@anthem/core).
    static let prefix = "euthus-file:"
    /// Where received files live. A var so the self-test can point it at a scratch folder.
    nonisolated(unsafe) static var localDir = AppPaths.supportDir.appendingPathComponent("Media/Shared", isDirectory: true)

    /// The same file gets the same name on every Mac (size + file name), so it is copied across once.
    static func name(for path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        if url.deletingLastPathComponent().standardizedFileURL.path == localDir.standardizedFileURL.path { return url.lastPathComponent }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int else { return nil }
        return "\(size)-\(url.lastPathComponent)"
    }

    /// Puts the file into `dir` (once) and returns its token; a file that can't be read keeps its path.
    static func share(_ path: String, into dir: URL) -> String {
        if path.hasPrefix(prefix) { return path }
        guard let n = name(for: path) else { return path }
        let out = dir.appendingPathComponent(n)
        if !FileManager.default.fileExists(atPath: out.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard (try? FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: out)) != nil else { return path }
        }
        return prefix + n
    }

    /// A token's local copy (copied in from `dir` when new). nil when the name is unsafe or the file isn't there (yet).
    /// Plain paths are kept only when `keepPaths` (our own synced Macs); a file from someone else may only name its own files.
    static func localize(_ ref: String, from dir: URL, keepPaths: Bool) -> String? {
        guard ref.hasPrefix(prefix) else { return keepPaths ? ref : nil }
        let n = String(ref.dropFirst(prefix.count))
        guard !n.isEmpty, !n.contains("/"), !n.hasPrefix(".") else { return nil }
        let local = localDir.appendingPathComponent(n)
        if FileManager.default.fileExists(atPath: local.path) { return local.path }
        let src = dir.appendingPathComponent(n)
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        try? FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)
        return (try? FileManager.default.copyItem(at: src, to: local)) != nil ? local.path : nil
    }
}

/// Anything that names files: `mapFiles` hands each path to `f` and stores what comes back (nil removes it).
protocol HasFiles { mutating func mapFiles(_ f: (String) -> String?) }

extension Song: HasFiles { mutating func mapFiles(_ f: (String) -> String?) {} }
extension StageStyle: HasFiles { mutating func mapFiles(_ f: (String) -> String?) {} }
extension Deck: HasFiles {
    mutating func mapFiles(_ f: (String) -> String?) { for i in slides.indices { slides[i].media = slides[i].media.flatMap(f); slides[i].keyMedia = slides[i].keyMedia.flatMap(f) } }
}
extension Array: HasFiles where Element == ServiceItem {
    mutating func mapFiles(_ f: (String) -> String?) {
        for i in indices { self[i].media = self[i].media.flatMap(f); self[i].background = self[i].background.flatMap(f) }
    }
}
extension Theme: HasFiles {
    mutating func mapFiles(_ f: (String) -> String?) {
        // A background is a name in the Backgrounds folder or an absolute path; both travel as the file itself.
        func abs(_ s: String) -> String { s.hasPrefix(SharedFiles.prefix) || s.hasPrefix("/") ? s : AppPaths.backgroundURL(s).path }
        imageFile = imageFile.flatMap { f(abs($0)) }
        videoFile = videoFile.flatMap { f(abs($0)) }
        panelFile = panelFile.flatMap { f(abs($0)) }
    }
}
extension String: HasFiles { mutating func mapFiles(_ f: (String) -> String?) { self = f(self) ?? "" } }

extension HasFiles {
    func sharing(into dir: URL) -> Self { var c = self; c.mapFiles { SharedFiles.share($0, into: dir) }; return c }
    /// nil when a file it needs hasn't arrived yet.
    func localized(from dir: URL) -> Self? {
        var c = self, ok = true
        c.mapFiles { ref in
            if let p = SharedFiles.localize(ref, from: dir, keepPaths: true) { return p }
            ok = false; return nil
        }
        return ok ? c : nil
    }
}

// MARK: - .anthem package (export / import)

/// What one Mac hands another in a .anthem file: services, songs and decks, and optionally the look and the settings.
struct AnthemPackage: Codable {
    var version = 1
    var from = Host.current().localizedName ?? "another Mac"
    var plans: [String: [ServiceItem]] = [:]
    var planNames: [String: String] = [:]
    var songs: [Song] = []
    var decks: [Deck] = []
    // Formatting
    var themes: [Theme]?
    var stage: StageStyle?
    var logoFile: String?
    var outputThemes: [String: String]?        // output id → theme id
    // Settings (never this Mac's screens, remote key or folders)
    var settings: AppSettings?

    var hasContent: Bool { !plans.isEmpty || !songs.isEmpty || !decks.isEmpty }
    var hasFormatting: Bool { themes != nil || stage != nil }

    mutating func mapFiles(_ f: (String) -> String?) {
        for k in plans.keys { plans[k]?.mapFiles(f) }
        for i in decks.indices { decks[i].mapFiles(f) }
        if themes != nil { for i in themes!.indices { themes![i].mapFiles(f) } }
        logoFile = logoFile.flatMap(f)
    }

    /// The service on `date` with every song, deck and file it uses; or the whole library when `date` is nil.
    @MainActor static func make(_ state: AppState, date: String?, formatting: Bool, settings: Bool) -> AnthemPackage {
        let library = state.library
        var p = AnthemPackage()
        if let date {
            let items = library.plans[date] ?? []
            p.plans = [date: items]
            p.planNames = library.planNames[date].map { [date: $0] } ?? [:]
            let refs = Set(items.compactMap(\.refID))
            p.songs = library.songs.filter { refs.contains($0.id) }
            p.decks = library.decks.filter { refs.contains($0.id) }
        } else {
            p.plans = library.plans; p.planNames = library.planNames; p.songs = library.songs; p.decks = library.decks
        }
        if formatting {
            p.themes = state.themes.custom; p.stage = state.settings.stage; p.logoFile = state.settings.logoFile
            p.outputThemes = state.outputs.mapValues(\.themeID)
        }
        if settings {
            var s = state.settings; s.logoFile = nil; s.mediaFolder = nil; s.remoteKey = ""; s.linkCode = ""; s.oscTrusted = ""
            s.quickScreens = s.quickScreens.filter { $0.media == nil }   // shortcut: picture quick screens stay on this Mac; carry their files if churches ask
            p.settings = s
        }
        return p
    }

    // A zip of manifest.json + files/. ditto ships with every Mac.
    func write(to dest: URL) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("anthem-export-\(UUID().uuidString)")
        let files = tmp.appendingPathComponent("files")
        try fm.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        var p = self
        p.mapFiles { SharedFiles.share($0, into: files) }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(p).write(to: tmp.appendingPathComponent("manifest.json"))
        let out = fm.temporaryDirectory.appendingPathComponent("anthem-\(UUID().uuidString).zip")
        try Self.run("/usr/bin/ditto", ["-c", "-k", tmp.path, out.path])
        _ = try fm.replaceItemAt(dest, withItemAt: out)       // the old file is only replaced once the new one is complete
    }

    /// Opens a .anthem (or older .euthus) file. Its files are copied into Media/Shared; paths it names outside its own files are dropped.
    static func read(_ url: URL) throws -> AnthemPackage {
        let fm = FileManager.default
        // Refuse archives with entries that climb out of the folder they unpack into.
        let list = try run("/usr/bin/zipinfo", ["-1", url.path])
        guard !list.split(separator: "\n").contains(where: { $0.hasPrefix("/") || $0.split(separator: "/").contains("..") }) else {
            throw Failure("This file isn't an Anthem export.")
        }
        let tmp = fm.temporaryDirectory.appendingPathComponent("anthem-import-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        try run("/usr/bin/ditto", ["-x", "-k", url.path, tmp.path])
        // A link inside the archive could point anywhere on this Mac: refuse the file rather than follow it.
        let links = fm.enumerator(at: tmp, includingPropertiesForKeys: [.isSymbolicLinkKey])?.contains { item in
            ((item as? URL).flatMap { try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink }) == true
        } ?? false
        guard !links else { throw Failure("This file isn't an Anthem export.") }
        guard let data = try? Data(contentsOf: tmp.appendingPathComponent("manifest.json")),
              var p = try? JSONDecoder().decode(AnthemPackage.self, from: data) else { throw Failure("This file isn't an Anthem export, or needs a newer version of Anthem.") }
        let files = tmp.appendingPathComponent("files")
        p.mapFiles { SharedFiles.localize($0, from: files, keepPaths: false) }
        return p
    }

    struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure("This file couldn't be \(tool.hasSuffix("ditto") && args.first == "-c" ? "written" : "opened") (\(p.terminationStatus)).") }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Sync folder

struct Stamped<T: Codable & Equatable>: Codable, Equatable {
    var at: Date
    var value: T?        // nil = deleted
}

/// One Mac's file in the sync folder: everything it knows, each with when it last changed. Newest wins, per item.
struct SyncBook: Codable, Equatable {
    var name = ""
    var songs: [String: Stamped<Song>] = [:]
    var decks: [String: Stamped<Deck>] = [:]
    var plans: [String: Stamped<[ServiceItem]>] = [:]
    var planNames: [String: Stamped<String>] = [:]
    var themes: [String: Stamped<Theme>] = [:]
    var look: [String: Stamped<StageStyle>] = [:]     // "stage"
    var logo: [String: Stamped<String>] = [:]         // "logo"

    /// Anything different from what we last wrote is stamped `now`; anything gone gets a deleted mark.
    static func record<T>(_ current: [String: T], into book: inout [String: Stamped<T>], now: Date, deletions: Bool = true) {
        for (k, v) in current where book[k]?.value != v { book[k] = Stamped(at: now, value: v) }
        guard deletions else { return }
        // Everything gone at once (two or more entries) is a library that failed to load or a damaged file, not an
        // operator deleting things one by one: never tell the other Macs to delete their copies because of it.
        let live = book.values.filter { $0.value != nil }.count
        if current.isEmpty && live >= 2 { Log.write("sync: \(T.self) list is empty here but had \(live); not sending deletions"); return }
        for (k, s) in book where s.value != nil && current[k] == nil { book[k] = Stamped(at: now, value: nil) }
    }

    /// Takes every entry of `other` that is newer than ours and passes `accept`. Returns the taken keys.
    static func merge<T>(_ other: [String: Stamped<T>], into book: inout [String: Stamped<T>], accept: (Stamped<T>) -> Bool = { _ in true }) -> [String] {
        var taken: [String] = []
        for (k, s) in other where s.at > (book[k]?.at ?? .distantPast) && accept(s) { book[k] = s; taken.append(k) }
        return taken
    }
}

/// This Mac's library as the sync pass sees it.
struct SyncSnapshot {
    var songs: [String: Song], decks: [String: Deck], plans: [String: [ServiceItem]], planNames: [String: String]
    var themes: [String: Theme], stage: StageStyle, logo: String?
    /// Library files that didn't load on this Mac ("songs.json"…): what's missing from them isn't a deletion.
    var unloaded: Set<String> = []
}

/// What a sync pass found on the other Macs: entries this Mac should now apply (nil = delete), files already local.
struct SyncChanges {
    var songs: [String: Song?] = [:], decks: [String: Deck?] = [:], plans: [String: [ServiceItem]?] = [:]
    var planNames: [String: String?] = [:], themes: [String: Theme?] = [:], stage: StageStyle?, logo: String??
    var isEmpty: Bool { songs.isEmpty && decks.isEmpty && plans.isEmpty && planNames.isEmpty && themes.isEmpty && stage == nil && logo == nil }
}

/// Keeps songs, decks, services and the look the same on every Mac that uses the same folder (an iCloud Drive folder
/// shared with the other person, Dropbox, Google Drive…). Each Mac writes only its own file there, so the cloud service
/// never has to merge anything; every 5 seconds each Mac reads the others' files and takes whatever is newer.
@MainActor
final class SyncService: ObservableObject {
    @Published private(set) var folder: URL? = UserDefaults.standard.string(forKey: "syncFolder").map { URL(fileURLWithPath: $0) }
    @Published private(set) var status = ""

    private let device: String = {
        if let id = UserDefaults.standard.string(forKey: "syncDeviceID") { return id }
        let id = UUID().uuidString; UserDefaults.standard.set(id, forKey: "syncDeviceID"); return id
    }()
    private var book: SyncBook?
    private var timer: Timer?
    private var busy = false
    var snapshot: (() -> SyncSnapshot?)?
    var apply: ((SyncChanges) -> Void)?

    func start() {
        timer?.invalidate(); timer = nil; book = nil
        guard folder != nil else { status = ""; return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        tick()
    }

    func use(_ url: URL?) {
        folder = url
        UserDefaults.standard.set(url?.path, forKey: "syncFolder")
        start()
    }

    private func tick() {
        guard !busy, let folder, let current = snapshot?() ?? nil else { return }
        busy = true
        let device = device, book = book
        Task.detached(priority: .utility) {
            let result = Self.pass(folder: folder, device: device, book: book, current: current)
            await MainActor.run {
                self.busy = false
                guard self.folder == folder else { return }      // switched off or moved while this round ran
                self.book = result.book
                self.status = result.status
                if !result.changes.isEmpty { self.apply?(result.changes) }
            }
        }
    }

    /// The shared folder inside the chosen one. A folder a Mac set up before the rename keeps its "Euthus Sync",
    /// so two Macs mid-update still sync with each other.
    nonisolated static func root(in folder: URL) -> URL {
        let old = folder.appendingPathComponent("Euthus Sync"), new = folder.appendingPathComponent("Anthem Sync")
        return !FileManager.default.fileExists(atPath: new.path) && FileManager.default.fileExists(atPath: old.path) ? old : new
    }

    /// One round, off the main thread: record this Mac's changes, take newer ones from the others, write our file.
    nonisolated static func pass(folder: URL, device: String, book loaded: SyncBook?, current: SyncSnapshot, now: Date = Date())
        -> (book: SyncBook, changes: SyncChanges, status: String) {
        let fm = FileManager.default
        let root = root(in: folder)
        let devices = root.appendingPathComponent("devices"), files = root.appendingPathComponent("files")
        let mine = devices.appendingPathComponent("\(device).json")
        try? fm.createDirectory(at: devices, withIntermediateDirectories: true)
        let saved = loaded ?? (try? Data(contentsOf: mine)).flatMap { try? JSONDecoder().decode(SyncBook.self, from: $0) }
        var book = saved ?? SyncBook()
        let before = book
        let names = ((try? fm.contentsOfDirectory(atPath: devices.path)) ?? []).filter { $0.hasSuffix(".json") && $0 != "\(device).json" }
        // A Mac joining a folder another Mac already uses stamps what it had as oldest, so the shared copy wins where both have something.
        let stamp = saved == nil && !names.isEmpty ? Date(timeIntervalSince1970: 0) : now
        book.name = Host.current().localizedName ?? "Mac"

        SyncBook.record(current.songs.mapValues { $0.sharing(into: files) }, into: &book.songs, now: stamp, deletions: !current.unloaded.contains("songs.json"))
        SyncBook.record(current.decks.mapValues { $0.sharing(into: files) }, into: &book.decks, now: stamp, deletions: !current.unloaded.contains("decks.json"))
        SyncBook.record(current.plans.mapValues { $0.sharing(into: files) }, into: &book.plans, now: stamp, deletions: !current.unloaded.contains("plans.json"))
        SyncBook.record(current.planNames, into: &book.planNames, now: stamp, deletions: !current.unloaded.contains("plan-names.json"))
        SyncBook.record(current.themes.mapValues { $0.sharing(into: files) }, into: &book.themes, now: stamp)
        SyncBook.record(["stage": current.stage], into: &book.look, now: stamp)
        SyncBook.record(current.logo.map { ["logo": $0.sharing(into: files)] } ?? [:], into: &book.logo, now: stamp)

        var changes = SyncChanges(), others: [String] = [], waiting = 0
        // An entry is taken only once every file it needs has arrived in the folder; until then it waits for the next round.
        func take<T: HasFiles>(_ other: [String: Stamped<T>], _ mine: inout [String: Stamped<T>], _ out: (String, T?) -> Void) {
            for k in SyncBook.merge(other, into: &mine, accept: { s in
                guard let v = s.value, v.localized(from: files) == nil else { return true }
                waiting += 1; return false
            }) { out(k, mine[k]?.value.flatMap { $0.localized(from: files) }) }
        }
        for n in names {
            guard let data = try? Data(contentsOf: devices.appendingPathComponent(n)),
                  let o = try? JSONDecoder().decode(SyncBook.self, from: data) else { continue }
            others.append(o.name)
            take(o.songs, &book.songs) { changes.songs[$0] = $1 }
            take(o.decks, &book.decks) { changes.decks[$0] = $1 }
            take(o.plans, &book.plans) { changes.plans[$0] = $1 }
            take(o.planNames, &book.planNames) { changes.planNames[$0] = $1 }
            take(o.themes, &book.themes) { changes.themes[$0] = $1 }
            take(o.look, &book.look) { if let v = $1 { changes.stage = v } }
            take(o.logo, &book.logo) { changes.logo = .some($1) }
        }
        if book != before || saved == nil, let data = try? JSONEncoder().encode(book) { try? data.write(to: mine, options: .atomic) }
        let time = now.formatted(date: .omitted, time: .shortened)
        let status = others.isEmpty ? "Waiting for another Mac · Checked \(time)"
            : "In sync with \(others.sorted().joined(separator: ", ")) · \(time)" + (waiting > 0 ? " · \(waiting) files downloading" : "")
        return (book, changes, status)
    }
}

// MARK: - Self-test (VC_SHARETEST=1)

enum SharingSelfTest {
    static func run() -> Bool {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("anthem-sharetest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        SharedFiles.localDir = root.appendingPathComponent("local")
        var ok = true
        func check(_ c: Bool, _ what: String) { if !c { print("sharetest FAIL:", what); ok = false } }

        let pic = root.appendingPathComponent("pic.png")
        try? Data("picture".utf8).write(to: pic)
        let deck = Deck(title: "Notices", slides: [Slide(kind: .media, title: "p", media: pic.path)])
        let song = Song(title: "Amazing Grace", lyrics: "Amazing grace")
        let plan = [ServiceItem(kind: .song, title: song.title, refID: song.id, background: pic.path), ServiceItem(kind: .deck, title: "Notices", refID: deck.id),
                    ServiceItem(kind: .media, title: "pic", media: pic.path)]

        // 1. A .anthem file round trip: the picture travels and lands in Media/Shared.
        var p = AnthemPackage(); p.plans = ["2026-11-23": plan]; p.songs = [song]; p.decks = [deck]
        var theme = Theme.presets[0]; theme.id = "t1"; theme.imageFile = pic.path; p.themes = [theme]
        let file = root.appendingPathComponent("a.anthem")
        do {
            try p.write(to: file)
            let back = try AnthemPackage.read(file)
            let m = back.decks.first?.slides.first?.media
            check(m?.hasPrefix(SharedFiles.localDir.path) == true, "deck media localized (\(m ?? "nil"))")
            check(m.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } == Data("picture".utf8), "deck media content")
            check(back.plans["2026-11-23"]?.last?.media == m, "plan media is the same shared copy")
            check(back.plans["2026-11-23"]?.first?.background == m, "song's own background travels")
            check(back.themes?.first?.imageFile == m, "theme background travels")
            check(back.songs == [song], "song round trip")
        } catch { check(false, "round trip threw \(error)") }

        // 2. A file from elsewhere may not name paths on this Mac or climb out of its folder.
        do {
            var evil = AnthemPackage()
            evil.decks = [Deck(title: "x", slides: [Slide(kind: .media, title: "a", media: "/etc/hosts"), Slide(kind: .media, title: "b", media: SharedFiles.prefix + "../x")])]
            let dir = root.appendingPathComponent("evil"); try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try JSONEncoder().encode(evil).write(to: dir.appendingPathComponent("manifest.json"))
            let zip = root.appendingPathComponent("evil.anthem")
            let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); t.arguments = ["-c", "-k", dir.path, zip.path]
            try t.run(); t.waitUntilExit()
            let back = try AnthemPackage.read(zip)
            check(back.decks.first?.slides.allSatisfy { $0.media == nil } == true, "outside paths dropped")
        } catch { check(false, "evil read threw \(error)") }

        // 3. Sync between two Macs through one folder.
        let folder = root.appendingPathComponent("cloud")
        func snap(songs: [Song] = [], decks: [Deck] = [], plans: [String: [ServiceItem]] = [:]) -> SyncSnapshot {
            SyncSnapshot(songs: Dictionary(uniqueKeysWithValues: songs.map { ($0.id.uuidString, $0) }),
                         decks: Dictionary(uniqueKeysWithValues: decks.map { ($0.id.uuidString, $0) }),
                         plans: plans, planNames: [:], themes: [:], stage: StageStyle(), logo: nil)
        }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var a = SyncService.pass(folder: folder, device: "A", book: nil, current: snap(songs: [song], decks: [deck], plans: ["2026-11-23": plan]), now: t0)
        var b = SyncService.pass(folder: folder, device: "B", book: nil, current: snap(plans: ["2026-11-23": []]), now: t0 + 1)
        check(b.changes.songs[song.id.uuidString] == .some(song), "B receives the song")
        let bm = b.changes.decks[deck.id.uuidString]??.slides.first?.media
        check(bm?.hasPrefix(SharedFiles.localDir.path) == true, "B receives the deck picture")
        check(b.changes.plans["2026-11-23"]??.count == 3, "joining Mac takes the shared service over its own")

        // B applies, then edits the song; A picks the edit up.
        var edited = song; edited.title = "Amazing Grace (My chains)"
        let bPlan = b.changes.plans["2026-11-23"]!!
        let bDeck = b.changes.decks[deck.id.uuidString]!!
        b = SyncService.pass(folder: folder, device: "B", book: b.book, current: snap(songs: [song], decks: [bDeck], plans: ["2026-11-23": bPlan]), now: t0 + 2)
        check(b.changes.isEmpty, "B applying is not a change (\(b.changes))")
        b = SyncService.pass(folder: folder, device: "B", book: b.book, current: snap(songs: [edited], decks: [bDeck], plans: ["2026-11-23": bPlan]), now: t0 + 3)
        a = SyncService.pass(folder: folder, device: "A", book: a.book, current: snap(songs: [song], decks: [deck], plans: ["2026-11-23": plan]), now: t0 + 4)
        check(a.changes.songs[song.id.uuidString] == .some(edited), "A receives B's edit")
        check(a.changes.decks.isEmpty, "A's deck untouched (same file on both)")

        // A deletes the deck; B deletes it too.
        a = SyncService.pass(folder: folder, device: "A", book: a.book, current: snap(songs: [edited], plans: ["2026-11-23": plan]), now: t0 + 5)
        b = SyncService.pass(folder: folder, device: "B", book: b.book, current: snap(songs: [edited], decks: [bDeck], plans: ["2026-11-23": bPlan]), now: t0 + 6)
        check(b.changes.decks[deck.id.uuidString] == .some(nil), "deletion reaches B")

        // A file still downloading holds its entry back.
        let late = root.appendingPathComponent("late.png"); try? Data("late".utf8).write(to: late)
        let d2 = Deck(title: "Late", slides: [Slide(kind: .media, title: "l", media: late.path)])
        a = SyncService.pass(folder: folder, device: "A", book: a.book, current: snap(songs: [edited], decks: [d2], plans: ["2026-11-23": plan]), now: t0 + 7)
        try? fm.removeItem(at: SyncService.root(in: folder).appendingPathComponent("files/\(SharedFiles.name(for: late.path) ?? "")"))
        b = SyncService.pass(folder: folder, device: "B", book: b.book, current: snap(songs: [edited], plans: ["2026-11-23": bPlan]), now: t0 + 8)
        check(b.changes.decks[d2.id.uuidString] == nil && b.status.contains("downloading"), "entry waits for its file")

        // A folder set up before the rename keeps its "Euthus Sync"; a new one gets "Anthem Sync".
        let legacy = root.appendingPathComponent("legacy"); try? fm.createDirectory(at: legacy.appendingPathComponent("Euthus Sync"), withIntermediateDirectories: true)
        check(SyncService.root(in: legacy).lastPathComponent == "Euthus Sync" && SyncService.root(in: folder).lastPathComponent == "Anthem Sync", "sync folder name")

        // 4. Order is kept when changes are applied.
        let list = ["a", "b", "c"]
        let ch: [String: String?] = ["b": "B", "c": nil, "d": "d"]
        check(AppState.applying(ch, to: list) { $0.lowercased() } == ["a", "B", "d"], "applying keeps order")
        return ok
    }
}
