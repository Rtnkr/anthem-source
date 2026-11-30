import AppKit
import Combine
import NaturalLanguage
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    /// Where to look for Bibles before the operator picks a folder: Documents/Anthem Bibles (a saved folder setting wins).
    static var defaultFolder: String {
        let docs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        // "Euthus Bibles" and "VerseCast Bibles": folders copied into Documents under the app's older names.
        let candidates = ["Anthem Bibles", "Euthus Bibles", "VerseCast Bibles"].map { docs.appendingPathComponent($0).path }
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates[0]
    }
    static let outputIDs = ["main", "out2", "out3", "out4"]
    static let defaultOutputs: [String: OutputConfig] = [
        "main": OutputConfig(enabled: true, themeID: "azure", ndiName: "Anthem"),
        "out2": OutputConfig(enabled: false, themeID: "lowerthird", target: "ndi", ndiName: "Anthem Output 2"),
        "out3": OutputConfig(enabled: false, themeID: "azure", ndiName: "Anthem Output 3"),
        "out4": OutputConfig(enabled: false, themeID: "azure", ndiName: "Anthem Output 4"),
    ]

    // Bibles
    @Published var translations: [Translation] = []
    @Published var selectedID = "NKJV" { didSet { if selectedID != oldValue { linkedTranslationMissing = nil } } }
    @Published var folder = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "folder") ?? AppState.defaultFolder)
    @Published var loading = false
    @Published var unreadableBibles: [String] = []     // files in the Bible folder that are not a Bible Anthem can read

    // Settings + outputs
    @Published var settings = AppSettings() { didSet { settingsChanged(old: oldValue) } }
    @Published var outputs: [String: OutputConfig] = AppState.defaultOutputs { didSet { outputsChanged() } }

    // Live state
    @Published var live: LiveContent? { didSet { if live != oldValue { cleared = false; MediaPlayer.shared.follow(live) } } }   // new content un-clears the screen
    /// "Clear text": audience outputs show their background only; the confidence screen keeps the verse for the preacher.
    @Published var cleared = false
    /// ON AIR. Off = Preview: everything still reaches Program and the monitors here, while the real screens hold the
    /// picture they had when it was switched off.
    @Published var outputsLive = true {
        didSet {
            guard outputsLive != oldValue else { return }
            if !outputsLive { heldLive = live; heldCleared = cleared }
            MediaPlayer.shared.offAir = !outputsLive
        }
    }
    private(set) var heldLive: LiveContent?
    private var heldCleared = false
    @Published var sheet: Sheet?               // the quick-task sheet a menu or toolbar item asked for
    @Published var showInspector = true        // Suggestions / Queue / Transcript column
    @Published var tab: Tab = .scriptures      // the library view under the monitors (top-bar picker)
    @Published var songID: UUID?               // the song open on the Songs view
    @Published var deckID: UUID?               // the deck open on the Slides view

    // MARK: Service plan

    @Published var planDate = ServicePlan.upcomingSunday()
    @Published var planItemID: UUID?
    /// When the song or deck on Program first went up: the stage screen's item timer.
    @Published var itemStart = Date()
    /// The plan item whose slides are on air; → past its last slide opens the next item in Preview.
    private(set) var livePlanItemID: UUID?
    private var loopTask: Task<Void, Never>?

    var plan: [ServiceItem] {
        get { library.plans[ServicePlan.key(planDate)] ?? [] }
        set { library.plans[ServicePlan.key(planDate)] = newValue }
    }

    /// Opens a plan item in its view, where Preview shows its first slide; nothing goes on air until Live.
    func open(_ item: ServiceItem) {
        planItemID = item.id
        switch item.kind {
        case .song: songID = item.refID; tab = .songs
        case .deck: deckID = item.refID; tab = .slides
        case .scripture: if let v = item.verses { goTo(v) }; tab = .scriptures
        case .sermon: tab = .scriptures
        case .section, .countdown, .media, .timerStart, .timerStop: break
        }
    }

    /// Double-click: open the item and put it straight on Program (its first slide, or the passage).
    /// A section header starts its first item (and, if the section loops, the loop).
    func goLive(_ item: ServiceItem) {
        if item.kind == .section {
            guard let h = plan.firstIndex(where: { $0.id == item.id }) else { return }
            let first = ServicePlan.loopMembers(ofSection: h, in: plan).first ?? ServicePlan.neighbour(of: h, 1, in: plan)
            if let f = first, ServicePlan.sectionIndex(of: f, in: plan) == h { goLive(plan[f]) }
            return
        }
        if item.isCue, let i = plan.firstIndex(where: { $0.id == item.id }) { fire(item); planItemID = item.id; passCues(from: i, 1); return }
        open(item)
        if case .scripture = item.kind, let v = item.verses { show(v); return }
        if let s = slides(for: item) { present(slides: s, at: 0, owner: item.id) }
    }

    /// What a plan item puts on screen (nil for scripture, the sermon and section headers).
    func slides(for item: ServiceItem) -> [Slide]? {
        switch item.kind {
        case .song: return library.songs.first { $0.id == item.refID }?.slides
        case .deck: return library.decks.first { $0.id == item.refID }?.slides
        case .countdown:
            // Only the time of day counts: a plan copied from last week still counts down to this service.
            let c = Calendar.current.dateComponents([.hour, .minute], from: item.until ?? Date())
            let until = ServicePlan.time(c.hour ?? 10, c.minute ?? 0, on: planDate)
            return [Slide(kind: .countdown, title: item.title, until: until)]
        case .media: return item.media.map { [Slide(kind: .media, title: item.title, media: $0)] }
        case .scripture, .sermon, .section, .timerStart, .timerStop: return nil
        }
    }

    /// A cue: the stage countdown starts (its length) or stops. Nothing changes on Program.
    func fire(_ cue: ServiceItem) {
        if cue.kind == .timerStart { timerStart = Date(); timerLength = TimeInterval(cue.seconds ?? 3600) }
        if cue.kind == .timerStop { timerStart = nil }
    }

    /// Moves on from plan row `i`, firing the cues on the way; returns false when there was nowhere to go.
    @discardableResult
    private func passCues(from i: Int, _ delta: Int) -> Bool {
        let s = ServicePlan.step(from: i, delta, in: plan)
        s.cues.forEach { fire(plan[$0]) }
        if let j = s.to {
            // A picture or video has nothing to preview: it goes straight on.
            if plan[j].kind == .media { goLive(plan[j]) } else { open(plan[j]) }
            return true
        }
        if let c = s.cues.last { planItemID = plan[c].id; return true }   // so → at the end doesn't fire it again
        return false
    }

    /// Plan rows picked with ⌘/⇧-click; Delete removes them all.
    @Published var planSelection: Set<UUID> = []
    func removeSelectedPlanItems() {
        let gone = planSelection.union(planItemID.map { [$0] } ?? [])
        let before = plan
        plan.removeAll { gone.contains($0.id) }
        registerUndo(gone.count == 1 ? "Delete Item" : "Delete Items") { $0.plan = before }
        planSelection = []
        if let id = planItemID, gone.contains(id) { planItemID = nil }
    }

    /// Puts an operator's removal on Edit › Undo (⌘Z).
    func registerUndo(_ name: String, _ restore: @escaping (AppState) -> Void) {
        guard let um = NSApp.mainWindow?.undoManager ?? NSApp.keyWindow?.undoManager else { return }
        um.registerUndo(withTarget: self) { s in MainActor.assumeIsolated { restore(s) } }
        um.setActionName(name)
    }

    func clearQueue() {
        let before = queue
        queue.removeAll()
        registerUndo("Clear Queue") { $0.queue = before }
    }

    func clearSuggestions() {
        let before = detections
        detections.removeAll()
        registerUndo("Clear Suggestions") { $0.detections = before }
    }

    /// The item after (or before) the selected one, for "Up next".
    func planNeighbour(_ delta: Int) -> ServiceItem? {
        let items = plan
        guard let i = items.firstIndex(where: { $0.id == planItemID }), let j = ServicePlan.step(from: i, delta, in: items).to else { return nil }
        return items[j]
    }
    @Published var backgroundOverride: URL? {   // a Media file replacing the theme background on audience outputs
        didSet { if let old = oldValue, old != backgroundOverride, VideoBackgrounds.isVideo(old) { VideoBackgrounds.shared.release(old.path) } }
    }
    // The sermon timer on the confidence screen; kept across a relaunch so a crash or restart mid-sermon doesn't reset it.
    // A start older than 6 hours is a timer left running last week, not this sermon.
    @Published var timerStart: Date? = (UserDefaults.standard.object(forKey: "timerStart") as? Date).flatMap { Date().timeIntervalSince($0) < 6 * 3600 ? $0 : nil } {
        didSet {
            if timerStart == nil { timerLength = nil }
            if DebugSnapshot.path == nil { UserDefaults.standard.set(timerStart, forKey: "timerStart") }
        }
    }
    /// Set by a Start-timer cue: the stage timer counts down this many seconds from `timerStart`, then over time.
    @Published var timerLength: TimeInterval? = (UserDefaults.standard.object(forKey: "timerStart") as? Date)
        .flatMap { Date().timeIntervalSince($0) < 6 * 3600 ? UserDefaults.standard.object(forKey: "timerLength") as? TimeInterval : nil } {
        didSet { if DebugSnapshot.path == nil { UserDefaults.standard.set(timerLength, forKey: "timerLength") } }
    }
    @Published var blackout = false            // the BLACK button
    @Published var alert: String?
    /// The screens watched next to Program (Other screens, and the small previews under Program): the operator's pick,
    /// else every output in use plus a Stream / ATEM screen set up while switched off.
    var watchedOutputs: [String] {
        settings.watchedOutputs?.filter { AppState.outputIDs.contains($0) && $0 != "main" }
            ?? AppState.outputIDs.filter { $0 != "main" && (outputConfig($0).enabled || screenKind($0) == .stream) }
    }
    func setWatched(_ id: String, _ on: Bool) {
        var w = watchedOutputs
        if on { if !w.contains(id) { w.append(id) } } else { w.removeAll { $0 == id } }
        settings.watchedOutputs = AppState.outputIDs.filter(w.contains)
    }
    @Published var detections: [Detection] = []
    @Published var queue: [QueueItem] = []

    // Scripture browser
    @Published var browseBook = 1
    @Published var browseChapter = 1
    @Published var selStart: Int? = 1
    @Published var selEnd: Int? = 1

    // Slides + songs being presented
    @Published var activeSlides: [Slide] = []
    @Published var activeSlideIndex = 0
    @Published var slideSuggestion: Int?

    // Semantic search
    @Published var quotes: QuoteMatcher?
    /// The Telugu Bible by its letters, for following what a Telugu preacher reads aloud (nil without a Telugu Bible).
    @Published var teluguIndex: TeluguVerseIndex?
    @Published var index: SemanticIndex?
    @Published var indexProgress = 0.0
    @Published var indexBuilding = false

    // Sermons
    @Published var sessions: [SermonSession] = []
    @Published var currentID: UUID
    @Published var notesStatus = ""
    @Published var notesBusy = false

    let speech = SpeechEngine()
    let themes = ThemeStore()
    var library = LibraryStore()
    let ndi = NDIBroadcaster()
    let link = LinkService()
    let remote = RemoteControl()
    private let padMIDI = PadMIDI()
    /// "builtin" and "files" pads play inside Anthem; the other modes send MIDI to a DAW.
    private let padPlayer = PadPlayer()
    private var padPlaysHere: Bool { settings.padMode == "builtin" || settings.padMode == "files" }
    @Published var padStatus = "Nothing sent yet"
    private var padKey: Int?, padSent: Int?
    private var padFlip: Task<Void, Never>?
    let sync = SyncService()
    /// A .anthem file opened and waiting for the operator to pick what to bring in (the Import sheet).
    @Published var importing: AnthemPackage?
    /// A linked Mac switched to a translation this Mac doesn't have; keep reporting it rather than overriding theirs.
    private var linkedTranslationMissing: String?
    private let windows = OutputWindows()
    /// Outputs aimed at a projector that isn't connected right now (shown to the operator as a warning).
    @Published var outputsWaiting: [String] = []
    private var cancellables: [AnyCancellable] = []
    private var pending: Task<Void, Never>?
    private var suggestTask: Task<Void, Never>?
    private var consumed = 0
    private var lastRef: (ref: VerseRef, at: Date)?
    private var lastSuggestWords = 0
    private var lastSuggestAt = Date.distantPast
    private var wordSeen: [String: Date] = [:]
    private var autosave: Timer?
    private var alertTask: Task<Void, Never>?

    // MARK: Accessors

    var translation: Translation? { translations.first { $0.id == selectedID } ?? translations.first }
    /// What the real screens show.
    var displayed: LiveContent? { outputsLive ? (cleared ? nil : live) : (heldCleared ? nil : heldLive) }
    /// What the monitors in this window show: always the current Program, On Air or not.
    var monitored: LiveContent? { cleared ? nil : live }
    /// The stage screen keeps words on Clear, so it follows `live` (or the held picture while in Preview).
    var stageContent: LiveContent? { outputsLive ? live : heldLive }

    func outputConfig(_ id: String) -> OutputConfig { outputs[id] ?? OutputConfig() }

    // MARK: Pro

    @Published var licence: Licence? = Licence.saved.flatMap { Licence.verify($0) } {
        didSet { applyOutputs(); if DebugSnapshot.path == nil { settings.link && isPro ? link.start() : link.stop() } }
    }
    /// Pro is built but not switched on yet: everything is free until there is a way to buy it (then set to true).
    static let proEnforced = false
    var isPro: Bool { !Self.proEnforced || licence != nil }

    /// Saves and applies a pasted key; false if it isn't a valid Anthem Pro key.
    func enterLicence(_ key: String) -> Bool {
        guard let l = Licence.verify(key) else { return false }
        Licence.saved = key.trimmingCharacters(in: .whitespacesAndNewlines); licence = l
        return true
    }

    /// What an output actually does: Free drives one screen (Main Output, not NDI); the other outputs keep their
    /// settings and come back with Pro.
    func effectiveOutput(_ id: String) -> OutputConfig {
        var c = outputConfig(id)
        if !isPro, id != "main" || c.target == "ndi" { c.enabled = false }
        return c
    }
    /// The background picked for the service song/deck on air ("Motion background" in the plan), while its slides are up.
    /// A verse on air takes the background of the plan's scripture item it belongs to (same chapter; the selected item first).
    var liveItemBackground: URL? {
        let path: String?
        switch live {
        case .slide?:
            path = livePlanItemID.flatMap { id in plan.first { $0.id == id }?.background }
        case .verse(let r)?:
            let items = plan.filter { $0.kind == .scripture && $0.background != nil && $0.verses.map { $0.book == r.book && $0.chapter == r.chapter } == true }
            path = (items.first { $0.id == planItemID } ?? items.first)?.background
        case nil:
            path = nil
        }
        guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    func outputTheme(_ id: String) -> Theme {
        var t = themes.theme(outputConfig(id).themeID)
        if let key = outputConfig(id).keyColor {
            // Stream / ATEM: the key colour fills everything behind the words; the switcher keys it out.
            t.background = .solid; t.color1 = key; t.fullMedia = true; t.keyed = true
            return t
        }
        if let url = liveItemBackground ?? backgroundOverride, mediaBackgroundsOn(id) {
            if VideoBackgrounds.isVideo(url) { t.background = .video; t.videoFile = url.path } else { t.background = .image; t.imageFile = url.path }
            t.color1 = .black    // behind a transparent picture or a video that is still loading: black, not the theme's colour
        }
        return t
    }
    /// Whether a Media-panel or per-song background replaces this output's theme background. The output's switch wins;
    /// left unset, it is on except for keyed feeds: a lower-third panel, or a transparent theme sent over NDI with alpha.
    /// (A transparent theme on a projector used to refuse media silently, while Outputs showed the switch on.)
    func mediaBackgroundsOn(_ id: String) -> Bool {
        let cfg = outputConfig(id)
        guard cfg.layout == .audience else { return false }
        if let set = cfg.mediaBackgrounds { return set }
        let t = themes.theme(cfg.themeID)
        return t.panel == nil && !(t.background == .transparent && cfg.target == "ndi")
    }
    /// Whether alerts go to this output: the operator's choice in Alerts, else confidence screens only.
    func alertsOn(_ id: String) -> Bool { outputConfig(id).alerts ?? (outputConfig(id).layout == .confidence) }
    /// The alert this output shows, if any.
    func alert(for id: String) -> String? { alertsOn(id) ? alert : nil }
    func outputTranslation(_ id: String) -> Translation? {
        outputConfig(id).translationID.flatMap { t in translations.first { $0.id == t } } ?? translation
    }
    static func defaultOutputTitle(_ id: String) -> String { id == "main" ? "Main Output" : "Output " + id.dropFirst(3) }
    /// The name the operator gave the output, else the display it is on (as Proclaim does), else "Main Output" / "Output 2".
    func outputTitle(_ id: String) -> String {
        let n = outputs[id]?.name?.trimmingCharacters(in: .whitespaces) ?? ""
        if !n.isEmpty { return n }
        return displayName(of: id) ?? Self.defaultOutputTitle(id)
    }
    /// The connected display an output is set to, by its own name ("DELL U2720Q"), or nil.
    func displayName(of id: String) -> String? {
        let target = outputConfig(id).target
        guard target.hasPrefix("display:"), let n = UInt32(target.dropFirst(8)) else { return nil }
        return OutputWindows.displays().first { $0.id == n }.map { $0.name.replacingOccurrences(of: " (this screen)", with: "") }
    }
    func screenKind(_ id: String) -> ScreenKind {
        let c = outputConfig(id)
        return c.layout == .confidence ? .stage : c.keyColor != nil ? .stream : .audience
    }
    func setScreenKind(_ id: String, _ kind: ScreenKind) {
        var c = outputConfig(id)
        switch kind {
        case .audience: c.layout = .audience; c.keyColor = nil
        case .stage: c.layout = .confidence; c.keyColor = nil
        case .stream:
            c.layout = .audience; c.keyColor = c.keyColor ?? RGBA(0, 1, 0); c.mediaBackgrounds = false
            if themes.theme(c.themeID).panel == nil { c.themeID = "lowerthird" }   // words as a lower third unless a lower-third theme is already picked
        }
        outputs[id] = c
    }

    var currentSession: SermonSession {
        get { sessions.first { $0.id == currentID } ?? SermonSession(title: "Untitled") }
        set { if let i = sessions.firstIndex(where: { $0.id == currentID }) { sessions[i] = newValue } }
    }

    var preview: VerseRef? {
        guard let s = selStart else { return nil }
        return VerseRef(book: browseBook, chapter: browseChapter, start: min(s, selEnd ?? s), end: max(s, selEnd ?? s))
    }

    // MARK: Init

    init() {
        let fresh = SermonSession(title: Self.defaultTitle())
        currentID = fresh.id
        sessions = [fresh] + SessionStore.loadAll()
        if let data = UserDefaults.standard.data(forKey: "settings-v2") {
            if let s = Self.decodeOrKeep(AppSettings.self, data, key: "settings-v2") { settings = s }
        }
        // Once, on upgrade to 0.8: Parakeet beat Apple on every voice in the many-voice test (88/90 vs 87/90 on six accents,
        // 13/15 vs 6/15 on a distorted voice) and shows verses about a second sooner. Apple stays as the fallback.
        if !UserDefaults.standard.bool(forKey: "engineMovedToParakeet") {
            settings.speech.engine = .parakeet
            UserDefaults.standard.set(true, forKey: "engineMovedToParakeet")
        }
        // Settings assigned in init don't trigger didSet, so save once (after the migration above): a freshly made remote
        // key must survive a relaunch (the phone link and Companion buttons depend on it).
        // Snapshot/test runs share the real app's defaults and must not save what their hooks changed.
        if DebugSnapshot.path == nil, let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "settings-v2") }
        if let data = UserDefaults.standard.data(forKey: "outputs-v2"),
           let o = Self.decodeOrKeep([String: Lenient<OutputConfig>].self, data, key: "outputs-v2") {
            // Outputs added in a later version start switched off; one this version can't read keeps its default.
            outputs = Self.defaultOutputs.merging(o.compactMapValues(\.value)) { $1 }
        }
        // A floating test window never pops up on its own at launch; pick it again in Outputs to see it.
        for (id, c) in outputs where c.target == "window" { outputs[id]?.target = "none" }
        selectedID = settings.primaryTranslation
        speech.settings = settings.speech
        ndi.customLibraryPath = UserDefaults.standard.string(forKey: "ndiPath") ?? ""

        // Only listening on/off and problems from the speech engine: its transcript changes several times a second, and
        // forwarding those redrew every view and projector. The transcript views observe `speech` directly.
        let speechState = speech.$isListening.removeDuplicates().map { _ in () }.merge(with: speech.$problem.removeDuplicates().map { _ in () })
        cancellables.append(speechState.dropFirst(2).sink { [weak self] _ in self?.objectWillChange.send() })
        for pub in [themes.objectWillChange, ndi.objectWillChange, library.objectWillChange, link.objectWillChange, remote.objectWillChange, sync.objectWillChange] {
            cancellables.append(pub.sink { [weak self] _ in self?.objectWillChange.send() })
        }
        cancellables.append(objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.pushNDI(); self?.publishLink() } })
        link.onReceive = { [weak self] s in self?.applyLinked(s) }
        sync.snapshot = { [weak self] in self?.syncSnapshot() }
        sync.apply = { [weak self] in self?.applySync($0) }
        if DebugSnapshot.path == nil { sync.start() }            // test runs never touch the shared folder
        NotificationCenter.default.addObserver(forName: AppDelegate.openFiles, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openPendingFiles() }
        }
        link.code = settings.linkCode
        if settings.link, isPro, DebugSnapshot.path == nil { link.start() }      // test runs never join the real Macs
        remote.perform = { [weak self] action, value in
            guard let self else { return "not ready" }
            return self.remoteAction(action, value)
        }
        remote.status = { [weak self] in self?.remoteStatus() ?? [:] }
        remote.data = { [weak self] path, query in self?.remoteData(path, query) }
        remote.picture = { [weak self] path, query in self?.remotePicture(path, query) }
        remote.ai = { [weak self] body, done in
            guard let self else { return done(["ok": false, "error": "not ready"]) }
            self.aiRequest(body, done: done)
        }
        remote.configure(enabled: settings.remoteControl, oscPort: settings.oscPort, httpPort: settings.httpPort, key: settings.remoteKey, trusted: settings.oscTrusted)
        speech.onUpdate = { [weak self] text, isFinal in self?.ingest(text, isFinal: isFinal) }
        speech.onParakeetWindow = { [weak self] words, end in self?.ingestParakeet(words, windowEnd: end) }
        speech.onTelugu = { [weak self] words in self?.ingestTelugu(words) }
        speech.onTeluguPause = { [weak self] in self?.finishTeluguUtterance() }
        // Times below run on the audio clock, which starts again at 0 for every session and recovery restart.
        speech.onSessionStart = { [weak self] in
            guard let self else { return }
            pkLastAction = 0; pkPrev = []; pkLastTail = ""; teUtter = []
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.persistCurrent(); self?.library.flush(); self?.releasePad() }
        }
        // Displays come and go, and the operator window may move to another screen: outputs follow in both cases.
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if name == NSWindow.didChangeScreenNotification, (note.object as? NSWindow)?.title != "Anthem" { return }
                MainActor.assumeIsolated { self?.applyOutputs() }
            }
        }
        // The "Anthem" MIDI input exists from launch, so a DAW opened afterwards lists it straight away.
        if settings.padMIDI, !padPlaysHere, DebugSnapshot.path == nil { padMIDI.prepare() }
        windows.onWaiting = { [weak self] titles in if self?.outputsWaiting != titles { self?.outputsWaiting = titles } }
        installKeyMonitor()
        if DebugSnapshot.path == nil { Task { await speech.prepareModel() } }
        reload()
        applyOutputs()
        openPendingFiles()      // a .anthem file double-clicked while Anthem wasn't running
    }

    /// Decodes saved settings; when they can't be read at all, the raw data is kept under `<key>-unreadable-<time>` before
    /// defaults are used, so an upgrade or a damaged file never silently throws away the operator's setup.
    static func decodeOrKeep<T: Decodable>(_ type: T.Type, _ data: Data, key: String) -> T? {
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            if DebugSnapshot.path == nil { UserDefaults.standard.set(data, forKey: "\(key)-unreadable-\(Int(Date().timeIntervalSince1970))") }
            Log.write("\(key) could not be read (\(error)); kept a copy and started from defaults")
            return nil
        }
    }

    static func defaultTitle() -> String { "Sermon · " + Date().formatted(date: .abbreviated, time: .shortened) }

    private func settingsChanged(old: AppSettings) {
        // Snapshot/test runs share the real app's defaults and must not save what their hooks changed.
        if DebugSnapshot.path == nil, let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "settings-v2") }
        speech.settings = settings.speech
        if settings.speech.gainDB != old.speech.gainDB { speech.setGain(settings.speech.gainDB) }
        if settings.primaryTranslation != old.primaryTranslation { selectedID = settings.primaryTranslation }
        // Pads switched off, or their message type, controller or octave changed: release the old pad first.
        padPlayer.volume = Float(settings.padVolume)
        if settings.padMIDI != old.padMIDI || settings.padMode != old.padMode || settings.padCC != old.padCC || settings.padOctave != old.padOctave
            || settings.padFolder != old.padFolder || settings.padOutputUID != old.padOutputUID || settings.padChannel != old.padChannel {
            releasePad(using: old)
            if settings.padMIDI { sendPad() }
        }
        link.code = settings.linkCode
        if settings.link != old.link, DebugSnapshot.path == nil { settings.link && isPro ? link.start() : link.stop() }
        remote.configure(enabled: settings.remoteControl, oscPort: settings.oscPort, httpPort: settings.httpPort, key: settings.remoteKey, trusted: settings.oscTrusted)
    }

    private func outputsChanged() {
        if DebugSnapshot.path == nil, let data = try? JSONEncoder().encode(outputs) { UserDefaults.standard.set(data, forKey: "outputs-v2") }
        applyOutputs()
    }

    // MARK: Bibles + index

    func reload() {
        loading = true
        let folder = self.folder
        Task.detached {
            let (loaded, failed) = BibleLoader.loadAll(in: folder)
            await MainActor.run {
                self.translations = loaded
                self.unreadableBibles = failed
                self.speech.vocabulary = SpeechEngine.vocabulary(translationIDs: loaded.map(\.id))
                // A fresh install starts on KJV, not on whichever bundled Bible sorts first.
                if !loaded.contains(where: { $0.id == self.selectedID }), let first = loaded.first(where: { $0.id == "KJV" }) ?? loaded.first { self.selectedID = first.id }
                self.loading = false
                self.buildIndex()
                self.buildQuotes()
                if self.preview == nil { self.goTo(VerseRef(book: 1, chapter: 1, start: 1)) }
            }
        }
    }

    func buildIndex() {
        // Any translation's index serves all of them (hits are references): prefer ESV, but one that is
        // already built or shipped beats building a new one.
        let ordered = translations.filter { $0.id == "ESV" } + translations.filter { $0.id != "ESV" }
        guard !indexBuilding, let base = ordered.first(where: SemanticIndex.isAvailable) ?? ordered.first else { return }
        indexBuilding = true
        indexProgress = 0
        // Loading a ready index is quick; only a first-time embedding build drops to background priority (efficiency
        // cores), away from speech and typing. Background for everything starved the load for minutes.
        Task.detached(priority: SemanticIndex.isAvailable(for: base) ? .userInitiated : .background) {
            let built = SemanticIndex.build(from: base) { p in Task { @MainActor in self.indexProgress = p } }
            await MainActor.run { self.index = built; self.indexBuilding = false }
        }
    }

    /// Word-for-word quote finder across every English translation (a few seconds, in the background).
    func buildQuotes() {
        let all = translations
        quotes = nil
        Task.detached(priority: .utility) {
            let built = QuoteMatcher.build(from: all)
            await MainActor.run { self.quotes = built }
        }
        Task.detached(priority: .utility) {
            let telugu = TeluguVerseIndex(all)
            await MainActor.run { self.teluguIndex = telugu }
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a folder of Bible files."
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            UserDefaults.standard.set(url.path, forKey: "folder")
            index = nil
            reload()
        }
    }

    func meaningSearch(_ query: String) -> [VerseHit] { index?.search(query, limit: 15) ?? [] }

    // MARK: Speech

    func toggleListening() {
        Task {
            if speech.isStopping { return }                  // already shutting down: a click now would only race it
            if speech.isStarting { await speech.stop(); return }   // second click while starting = cancel
            if speech.isListening {
                await speech.stop()
                persistCurrent()
                autosave?.invalidate()
            } else {
                speech.reset(with: currentSession.transcript)
                await speech.start()
                if speech.isListening {
                    autosave = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                        MainActor.assumeIsolated { self?.persistCurrent() }
                    }
                }
            }
        }
    }

    // MARK: Detection pipeline

    private var pendingSlow: Task<Void, Never>?
    private var lastRefToken: Int?

    private func ingest(_ text: String, isFinal: Bool) {
        pending?.cancel(); pendingSlow?.cancel()
        if isFinal {
            process(text, final: true)
            consumed = 0; lastRefToken = nil
            return
        }
        // Act quickly on complete references; a bare chapter ("John 3") waits a little longer for "verse N".
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            self?.process(text, final: false, allowChapterOnly: false)
        }
        pendingSlow = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2000))
            guard !Task.isCancelled else { return }
            self?.process(text, final: false, allowChapterOnly: true)
        }
    }

    /// Telugu: the last words of a finished utterance, carried into the next, so a book named before a pause still meets
    /// its numbers after it ("…యెహోషువా | గ్రంథం 24 15లో").
    private var carry = ""
    /// Telugu: what was heard lately (finished utterances), for `followReading`.
    private var heardLog: [(at: Date, text: String)] = []
    static let traceReading = ProcessInfo.processInfo.environment["VC_TRACE_READING"] != nil

    /// Telugu: the verse being read aloud settles what the numbers left open.
    /// 1. A chapter waiting for its verse takes the verse being read from it.
    /// 2. Soon after a spoken reference, a clearly different verse of that book being read means the number was misheard.
    /// 3. A long, clear reading of a verse nobody named puts it up.
    private var lastReadCheck = Date.distantPast
    /// Telugu: chapter and verse were said but the book name came out garbled ("ఏ స్కేల్ గ్రంథం 22 30"). The verse read
    /// next, among the verses numbered so in every book, tells the book.
    private var orphan: (chapter: Int, verse: Int, at: Date)?
    private func followReading(_ text: String, final: Bool) {
        guard let idx = teluguIndex else { return }
        let now = clock()
        if final { heardLog.append((now, text)) }
        heardLog.removeAll { now.timeIntervalSince($0.at) > 30 }
        // Mid-utterance too (a long reading has no pause), but not on every word.
        guard final || now.timeIntervalSince(lastReadCheck) >= (orphan == nil ? 3 : 1) else { return }
        lastReadCheck = now
        let heard = (heardLog.map(\.text) + (final ? [] : [text])).joined(separator: " ")
        if Self.traceReading, let (b, second) = idx.best(heard) {
            print("trace\t\(Int(now.timeIntervalSince1970) % 100000)\tbest \(b.ref.label) \(String(format: "%.2f/%.2f", b.score, second)) held=\(heldChapter?.ref.label ?? "-") lastAge=\(lastRef.map { Int(now.timeIntervalSince($0.at)) } ?? -1) live=\(live.map(\.key) ?? "-")")
        }
        func take(_ ref: VerseRef, _ why: String, _ score: Double) {
            Log.write("reading: \(why) \(ref.label) score=\(String(format: "%.2f", score))")
            heldChapter = nil
            lastRef = (ref, now)
            if voiceMayMove { goTo(ref); show(ref) }
        }
        if let o = orphan {
            if now.timeIntervalSince(o.at) > 25 { orphan = nil }
            else {
                let since = (heardLog.filter { $0.at >= o.at.addingTimeInterval(-1) }.map(\.text) + (final ? [] : [text])).joined(separator: " ")
                if let (b, second) = idx.best(since, chapter: o.chapter, verse: o.verse), b.score >= 0.4, b.score - second >= 0.12, b.matched >= 6 {
                    Log.write("reading: numbers \(o.chapter):\(o.verse), book from the verse read")
                    orphan = nil; take(b.ref, "book from the reading", b.score); return
                }
            }
        }
        if let h = heldChapter, let (b, second) = idx.best(heard, book: h.ref.book, chapter: h.ref.chapter), b.score >= 0.45, b.score - second >= 0.15 {
            take(b.ref, "verse of a bare chapter", b.score); return
        }
        if let last = lastRef, now.timeIntervalSince(last.at) < 40, case .verse(let on)? = live, on.book == last.ref.book {
            let own = (on.start...on.end).map { idx.score(heard, VerseRef(book: on.book, chapter: on.chapter, start: $0)) }.max() ?? 0
            if own >= 0.5 { return }   // the verse on screen is the one being read
            if own < 0.3, let (b, second) = idx.best(heard, book: on.book), b.score >= 0.55, b.score - second >= 0.15,
               b.ref.chapter != on.chapter || !(on.start...on.end).contains(b.ref.start) {
                take(b.ref, "corrects \(on.label)", b.score); return
            }
        }
        if let (b, second) = idx.best(heard), b.score >= 0.7, b.matched >= 40, b.score - second >= 0.2 {
            if case .verse(let on)? = live, on.book == b.ref.book, on.chapter == b.ref.chapter, (on.start...on.end).contains(b.ref.start) { return }
            take(b.ref, "read aloud", b.score)
        }
    }

    func process(_ text: String, final: Bool, allowChapterOnly: Bool = true) {
        flushHeldChapter()
        let raw = text
        let text = carry.isEmpty ? text : carry + " " + text
        defer {
            if speech.settings.speaksIndian { followReading(raw, final: final) }
            if final, speech.settings.speaksIndian {
                // shortcut: carries any 3 number-free words, not only book names; matching a book here would be stricter
                let tail = raw.split(separator: " ").suffix(3)
                carry = tail.contains(where: { $0.contains(where: \.isNumber) }) ? "" : tail.joined(separator: " ")
            } else if final { carry = "" }
        }
        // Apple's recogniser in an Indian language (Telugu): its romanized words become the English tokens the parser reads.
        let tokens = IndicSpeech.lexicon(for: speech.settings.localeID).map { IndicSpeech.map(ReferenceParser.tokenize(text), $0, growing: !final) }
            ?? ReferenceParser.tokenize(text)
        if consumed > tokens.count { consumed = 0 }
        // "Hosea 2 … 18": a number opening the next breath after a waiting chapter is its verse.
        if let h = heldChapter, consumed == 0, tokens.count >= 2 || final, let v = tokens.first.flatMap({ Int($0) }),
           translation?.hasVerse(h.ref.book, h.ref.chapter, v) ?? false {
            handleSpoken(VerseRef(book: h.ref.book, chapter: h.ref.chapter, start: v), tokenStart: 0)
            consumed = 1
        }
        let found = ReferenceParser.scan(tokens, from: consumed, translation: translation,
                                         aliases: ReferenceParser.translationAliases(translations),
                                         custom: settings.custom, commands: settings.voiceCommands, context: verseContext)
        // Telugu: "chapter 22 verse 30" with no book that parsed (the name came out garbled): the verse read next names it.
        if speech.settings.speaksIndian, teluguIndex != nil {
            let isRef = found.contains { if case .reference = $0.kind { true } else { false } }
            if !isRef, let c = tokens.lastIndex(of: "chapter"), c + 2 < tokens.count, let ch = Int(tokens[c + 1]) {
                // One stray word may sit between ("అధ్యాయం ఆ నాలుగు").
                let k = (Int(tokens[c + 2]) == nil && tokens[c + 2] != "verse" && c + 3 < tokens.count) ? c + 3 : c + 2
                let v = tokens[k] == "verse" ? (k + 1 < tokens.count ? Int(tokens[k + 1]) : nil) : Int(tokens[k])
                if let v, !(orphan.map { $0.chapter == ch && $0.verse == v && clock().timeIntervalSince($0.at) < 25 } ?? false) {
                    orphan = (ch, v, clock())
                }
            }
        }
        // "…John 3:5 in NIV": the translation applies to the verse, so switch first.
        for f in found {
            if case .command(let c) = f.kind, case .switchTranslation = c {
                if speech.settings.engine == .apple || claim("cmd:\(c)", time: commandTime(f, tokens), source: .apple, within: appleCommandWindow) { run(c) }
                consumed = max(consumed, f.end)
            }
        }
        for f in found {
            switch f.kind {
            case .reference(let ref):
                // The reference ends the partial, or only a half-typed word follows it ("Habakkuk 2 ver"): still being said.
                let trailing = f.end >= tokens.count - 1 && tokens.last != ReferenceParser.boundary
                if f.chapterOnly, !final, !allowChapterOnly, trailing { consumed = min(consumed, f.start); continue }
                // "…verse 1" may still become "verse 13" (and "verse 10" "verse 15"); wait unless no such verse exists.
                if !final, !allowChapterOnly, trailing, let tr = translation, ref.end < 100 || ref.end % 10 == 0,
                   (ref.end < 100 && (ref.end * 10...ref.end * 10 + 9).contains(where: { tr.hasVerse(ref.book, ref.chapter, $0) }))
                   || (ref.end % 10 == 0 && (ref.end + 1...ref.end + 9).contains(where: { tr.hasVerse(ref.book, ref.chapter, $0) })) {
                    consumed = min(consumed, f.start); continue
                }
                handleSpoken(ref, tokenStart: f.start, chapterOnly: f.chapterOnly)
                // A reference at the very end of the text may still grow ("3:1" → "3:16"), so re-read it next time.
                consumed = (f.end >= tokens.count - 1 && !final) ? f.start : f.end
            case .command(let c):
                if case .switchTranslation = c { continue }
                // A command waits for its sentence to end: "Next…" may still become "Next week we will meet…".
                if !final, !tokens[f.end...].contains(ReferenceParser.boundary) { consumed = min(consumed, f.start); continue }
                if speech.settings.engine == .apple || claim("cmd:\(c)", time: commandTime(f, tokens), source: .apple, within: appleCommandWindow) { run(c) }
                consumed = max(consumed, f.end)
            }
        }
        if found.isEmpty { readAlong(text) }
        if found.isEmpty || final {
            suggestByMeaning(from: text)
            if final { detectWords(in: text); followService(text) }
        }
    }

    /// Testing only: forget everything heard and shown, so one suite case can't influence the next.
    /// What a final result does after processing (see `ingest`): the next utterance is read from its start.
    func endUtteranceForTest() { consumed = 0; lastRefToken = nil }

    func resetForTest() {
        lastSpoken = nil; heldChapter = nil; orphan = nil; chapterMentions = [:]; carry = ""; heardLog = []; lastReadCheck = .distantPast
        live = nil; detections = []; ledger = []; lastRef = nil; consumed = 0; lastRefToken = nil; pkLastAction = 0; pkPrev = []; pkLastTail = ""
        shownAt = .distantPast
        speech.committed = ""; speech.volatile = ""; speech.pkCommitted = ""; speech.pkTail = ""
    }

    /// The chapter on screen (or, failing that, the last one mentioned a moment ago).
    var verseContext: VerseContext? {
        if let h = heldChapter { return VerseContext(book: h.ref.book, chapter: h.ref.chapter) }   // "…30th chapter", then "21st verse"
        // "Colossians chapter one… verse 9 to 10" with Philippians 4:7 still up (Manual, 26 Nov): the passage just named wins.
        if let s = lastSpoken, s.at > shownAt, clock().timeIntervalSince(s.at) < 15 { return VerseContext(book: s.ref.book, chapter: s.ref.chapter) }
        if case .verse(let r)? = live {
            // A preacher returns to the sermon's passage after a cross-reference: "verse 17" a while after John 17:21 is
            // Hosea 2:17 when Hosea 2 is the passage being preached (named 3+ times).
            if let main = mainPassage, main.book != r.book || main.chapter != r.chapter, clock().timeIntervalSince(shownAt) > 20 { return main }
            return VerseContext(book: r.book, chapter: r.chapter)
        }
        if let last = lastRef, clock().timeIntervalSince(last.at) < 180 { return VerseContext(book: last.ref.book, chapter: last.ref.chapter) }
        return nil
    }

    /// When the preacher reads a verse out of the chapter on screen without saying its number, find it by its words.
    private func readAlong(_ text: String) {
        guard settings.followChapter, settings.verseMode == .auto, let ctx = verseContext, let tr = translation,
              let chapter = tr.verses[ctx.book]?[ctx.chapter] else { return }
        let heard = Set(SemanticIndex.terms(text.split(separator: " ").suffix(18).joined(separator: " ")))
        guard heard.count >= 3 else { return }
        var scored: [(verse: Int, score: Double, shared: Int)] = []
        for (n, verse) in chapter {
            let terms = Set(SemanticIndex.terms(verse))
            guard terms.count >= 2 else { continue }
            let shared = heard.intersection(terms).count
            guard shared >= 3 || (shared >= 2 && terms.count <= 4) else { continue }
            let covered = Double(shared) / Double(heard.count)          // how much of what was said is in the verse
            let coverage = Double(shared) / Double(terms.count)         // how much of the verse has been said
            scored.append((n, covered * 0.65 + coverage * 0.35, shared))
        }
        scored.sort { $0.score > $1.score }
        guard let best = scored.first, best.score >= 0.5, scored.count < 2 || best.score - scored[1].score >= 0.08 else { return }
        let ref = VerseRef(book: ctx.book, chapter: ctx.chapter, start: best.verse)
        if case .verse(let live)? = live, live.start <= ref.start, live.end >= ref.start, live.chapter == ref.chapter { return }
        // Reading moves forward. Words shared by neighbouring verses flipped the screen back and forth (127:3 → 127:2 → 127:3);
        // going back is the operator's call (←).
        if case .verse(let live)? = live, live.book == ref.book, live.chapter == ref.chapter, ref.start < live.start { return }
        if let last = lastRef, last.ref == ref, clock().timeIntervalSince(last.at) < 8 { return }
        lastRef = (ref, Date())
        addDetection(Detection(kind: .quote, ref: ref, title: ref.label, subtitle: "Reading along", score: best.score))
        if settledOnScreen { show(ref) }
    }

    // MARK: Two recognisers, one set of events

    private enum Source { case apple, parakeet }
    private struct LedgerEntry { let key: String; let time: Double; let source: Source; let ref: VerseRef?; var chapterOnly = false }
    /// Everything either recogniser has acted on, timed on the shared audio clock, so one utterance acts once.
    private var ledger: [LedgerEntry] = []
    private var pkLastAction = 0.0           // audio-clock time of the last thing Parakeet acted on
    private struct PkRef { let ref: VerseRef; let chapterOnly: Bool; let end: Double }
    private var pkPrev: [PkRef] = []          // the previous decode's references, for the agreement check
    private var pkLastTail = ""
    private static let pkDump = ProcessInfo.processInfo.environment["VC_PKDUMP"] != nil
    private var pkDumpLast = ""

    /// When a command was said: words after it in the text, at roughly 0.35 s each, before the audio clock. Gives each
    /// of "Next verse. Next verse." its own moment, so a repeat is not mistaken for the same command heard twice.
    /// How close Apple's command must be to Parakeet's to be the same one. Its time is estimated from the words after it,
    /// which in an Indian language (mapped, fewer tokens) is rough, so there it matches Parakeet's own 3 s.
    private var appleCommandWindow: Double { speech.settings.speaksIndian ? 3 : 0.5 }

    private func commandTime(_ f: Found, _ tokens: [String]) -> Double { speech.audioClock - 0.3 - Double(tokens.count - f.end) * 0.35 }

    private func claim(_ key: String, time: Double, source: Source, ref: VerseRef? = nil, chapterOnly: Bool = false, within: Double = 4) -> Bool {
        let now = speech.audioClock
        ledger.removeAll { now - $0.time > 90 }
        if ledger.contains(where: { $0.key == key && abs($0.time - time) < within }) { return false }
        ledger.append(LedgerEntry(key: key, time: time, source: source, ref: ref, chapterOnly: chapterOnly))
        return true
    }

    /// Parakeet re-reads the last ~10 s every ~0.3 s. An event counts once its words have stopped changing.
    // MARK: Telugu (on-device model)

    private var teUtter: [String] = []
    private var teLast = 0.0

    /// Settled Telugu words, as the recogniser's partials would arrive: each word grows the utterance; a gap of 1.5 s,
    /// a pause, or 60 words ends it.
    func ingestTelugu(_ words: [TeluguListener.Word]) {
        for w in words {
            if !teUtter.isEmpty, w.time - teLast >= 1.5 { finishTeluguUtterance() }
            teUtter.append(w.text); teLast = w.time
            process(teUtter.joined(separator: " "), final: false, allowChapterOnly: false)
            if teUtter.count >= 60 { finishTeluguUtterance() }
        }
    }

    func finishTeluguUtterance() {
        guard !teUtter.isEmpty else { return }
        process(teUtter.joined(separator: " "), final: true)
        consumed = 0; lastRefToken = nil
        teUtter = []
    }

    func ingestParakeet(_ words: [ParakeetEngine.Word], windowEnd: Double) {
        guard speech.settings.engine != .apple else { return }
        var (tokens, times) = ReferenceParser.tokenizeTimed(words)
        // Parakeet writes Telugu speech phonetically ("Mudava Adhyayamu Padaharava Vachanamu"), often faster than Apple.
        // With the Telugu model listening, Parakeet's phonetic Telugu ("Roma patrika naalugu iravai") is not read: it
        // wavered between readings every decode ("Romans 4:20", "Romans 4:4"…) while the model already had it right.
        if !speech.teluguListening, let lex = IndicSpeech.lexicon(for: speech.settings.localeID) { (tokens, times) = IndicSpeech.mapTimed(tokens, times, lex) }
        guard !tokens.isEmpty else { return }
        let found = ReferenceParser.scan(tokens, translation: translation, aliases: ReferenceParser.translationAliases(translations),
                                         custom: settings.custom, commands: settings.voiceCommands, context: verseContext)
        func endTime(_ f: Found) -> Double { times[max(0, min(f.end, times.count) - 1)] }
        if Self.pkDump, tokens.joined(separator: " ") != pkDumpLast {      // VC_PKDUMP=1: every new reading and what it parses to
            pkDumpLast = tokens.joined(separator: " ")
            print(String(format: "pk %.1f| %@ ⇒ %@", windowEnd, pkDumpLast, found.map { f -> String in
                if case .reference(let r) = f.kind { return r.label + (f.chapterOnly ? "(ch)" : "") + String(format: "@%.1f", endTime(f)) } else { return "cmd" }
            }.joined(separator: ", "))); fflush(stdout)
        }
        // "…John 3:5 in NIV": the translation applies to the verse, so switch first.
        for f in found {
            if case .command(let c) = f.kind, case .switchTranslation = c, endTime(f) <= windowEnd - 0.5,
               claim("cmd:\(c)", time: endTime(f), source: .parakeet, within: 3) { run(c) }
        }
        var acted = false
        for f in found {
            guard case .command(let c) = f.kind else { continue }
            if case .switchTranslation = c { pkLastAction = max(pkLastAction, endTime(f)); continue }
            if endTime(f) <= windowEnd - 0.5, claim("cmd:\(c)", time: endTime(f), source: .parakeet, within: 3) {
                run(c); acted = true; pkLastAction = max(pkLastAction, endTime(f))
            }
        }
        // Each decode is a fresh guess; acting on every guess put "James 5:4", "1 Chronicles 5:4", "1 Corinthians 5:4"
        // up one after another. A reading counts once the next decode agrees with it, or at least doesn't contradict it
        // (no other reference at that moment): Parakeet often wavers ("13", "30", "13") and then stops on silence.
        let now = found.compactMap { f -> PkRef? in if case .reference(let r) = f.kind { PkRef(ref: r, chapterOnly: f.chapterOnly, end: endTime(f)) } else { nil } }
        let agreed = now.filter { n in pkPrev.contains { $0.ref == n.ref } }
        let unchallenged = pkPrev.filter { p in !now.contains { $0.ref == p.ref } && !now.contains { abs($0.end - p.end) < 1.5 } }
        pkPrev = now
        for r in (agreed + unchallenged).sorted(by: { $0.end < $1.end }) {
            // A bare chapter waits longer: after a pause the verse number may still be coming. And it never counts
            // beside a verse of the same chapter in the same reading.
            guard r.end <= windowEnd - (r.chapterOnly ? 2.5 : 0.6) else { continue }
            if r.chapterOnly, now.contains(where: { !$0.chapterOnly && $0.ref.book == r.ref.book && $0.ref.chapter == r.ref.chapter }) { continue }
            if applyParakeetRef(r.ref, at: r.end, chapterOnly: r.chapterOnly) { acted = true }
            pkLastAction = max(pkLastAction, r.end)
        }
        // Parakeet-only mode has no Apple stream, so the other detectors run on its text — but only on words
        // spoken since the last action, or stale words from the rolling window would pull the display backwards.
        // With the Telugu model listening, Parakeet only looks for references said in English: its phonetic Telugu
        // would otherwise drive read-along and meaning suggestions with nonsense.
        if speech.settings.engine == .parakeet, !acted, !speech.teluguListening {
            let fresh = words.filter { $0.time > pkLastAction }
            // Most decodes re-read the same words; searching them again only costs time on a slower Mac.
            if fresh.count >= 5, fresh.suffix(24).map(\.text).joined(separator: " ") != pkLastTail {
                let tail = fresh.suffix(24).map(\.text).joined(separator: " ")
                pkLastTail = tail
                readAlong(tail)
                suggestByMeaning(from: tail)
            }
            detectWords(in: fresh.suffix(10).map(\.text).joined(separator: " "))
        }
    }

    /// The preacher repeating the chapter that is already up ("Mark chapter 4. Mark chapter 4." with 4:26 on) — not a move to verse 1.
    private func repeatsLiveChapter(_ ref: VerseRef, _ chapterOnly: Bool) -> Bool {
        guard chapterOnly, case .verse(let l)? = live else { return false }
        return l.book == ref.book && l.chapter == ref.chapter
    }

    private func applyParakeetRef(_ ref: VerseRef, at time: Double, chapterOnly: Bool = false) -> Bool {
        if repeatsLiveChapter(ref, chapterOnly) { return true }
        // Apple already acted on this very reference around now: nothing to add.
        if ledger.contains(where: { $0.key == "ref:\(ref.label)" && abs($0.time - time) < 4 }) { return false }
        // A bare chapter never overrides a verse either recogniser already found in it ("James 5" must not undo "James 5:9").
        if chapterOnly, ledger.contains(where: { !$0.chapterOnly && $0.ref?.book == ref.book && $0.ref?.chapter == ref.chapter && abs($0.time - time) < 8 }) { return false }
        // Apple heard something different at the same moment: Parakeet's reading is the correction.
        let earlier = ledger.last { $0.source == .apple && $0.ref != nil && $0.ref != ref && abs($0.time - time) < 2.5 }
        _ = claim("ref:\(ref.label)", time: time, source: .parakeet, ref: ref, chapterOnly: chapterOnly)
        if let old = earlier?.ref, let i = detections.firstIndex(where: { $0.ref == old && $0.kind == .spoken }) { detections.remove(at: i) }
        addSpoken(Detection(kind: .spoken, ref: ref, title: ref.label, subtitle: earlier != nil ? "Corrected" : "Spoken"))
        lastRef = (ref, Date()); lastSpoken = (ref, clock())
        if voiceMayMove { goTo(ref) }
        // A bare chapter ("Mark 5", or "Mark 5 minutes" misheard) never goes on screen as verse 1 by itself: it waits for a
        // verse number or a verse read aloud from it, as Telugu always has. The browser already shows the chapter.
        if chapterOnly, settings.verseMode == .auto { heardLog = []; heldChapter = (ref, clock()); return true }
        heldChapter = nil
        if voiceMayMove { show(ref) }
        return true
    }

    /// Telugu: a bare chapter ("ముప్పైవ అధ్యాయం") usually has its verse a breath later ("ఇరవై ఒకటవ వచనం"), so it waits
    /// 4 s before going on screen; a verse said meanwhile shows instead, and the chapter never flashes up as verse 1.
    private var heldChapter: (ref: VerseRef, at: Date)?
    /// The last reference the preacher named aloud (not a quote or a reading), for follow-ups like "verse 9".
    private var lastSpoken: (ref: VerseRef, at: Date)?
    /// How often each chapter has been referred to this sermon; the most-named (3+) is the passage being preached.
    private var chapterMentions: [String: Int] = [:]
    private var mainPassage: VerseContext? {
        guard let (k, n) = chapterMentions.max(by: { $0.value < $1.value }), n >= 3 else { return nil }
        let p = k.split(separator: ":").compactMap { Int($0) }
        return VerseContext(book: p[0], chapter: p[1])
    }
    /// The replay harness runs on caption time; the app on the wall clock.
    var clock: () -> Date = Date.init
    /// A bare chapter (English or Telugu) never goes on screen by itself: preachers name the passage in passing ("హోషియా రెండవ
    /// అధ్యాయం") and verse 1 was wrong far more often than right. It stays the context for 30 s, for a verse number or
    /// a verse read aloud from it; the browser already shows the chapter for the operator.
    func flushHeldChapter() {
        guard let h = heldChapter, clock().timeIntervalSince(h.at) >= 30 else { return }
        heldChapter = nil
    }

    private func handleSpoken(_ ref: VerseRef, tokenStart: Int, chapterOnly: Bool = false) {
        if repeatsLiveChapter(ref, chapterOnly) { return }
        if let last = lastRef, last.ref == ref, Date().timeIntervalSince(last.at) < 8 { return }
        // Parakeet is the more accurate reader: once it has acted on this moment, Apple's version is ignored.
        let moment = speech.audioClock - 0.3
        // Apple's Telugu partials trail the speech further than its English ones, so the moment is wider there.
        if ledger.contains(where: { $0.source == .parakeet && $0.ref != nil && abs($0.time - moment) < (speech.settings.speaksIndian ? 4 : 2.5) }) { return }
        let refining = lastRefToken == tokenStart
        _ = claim("ref:\(ref.label)", time: speech.audioClock - 0.3, source: .apple, ref: ref, chapterOnly: chapterOnly)
        let card = Detection(kind: .spoken, ref: ref, title: ref.label, subtitle: "Spoken")
        if refining, let i = detections.firstIndex(where: { $0.kind == .spoken }) { detections[i] = card } else { addSpoken(card) }
        lastRef = (ref, clock()); lastSpoken = (ref, clock())
        lastRefToken = tokenStart
        if !refining { chapterMentions["\(ref.book):\(ref.chapter)", default: 0] += 1 }
        if voiceMayMove { goTo(ref) }
        if chapterOnly, settings.verseMode == .auto {
            heardLog = []
            heldChapter = (ref, clock())
            return
        }
        heldChapter = nil; orphan = nil
        heardLog = []   // what was read before a new reference belongs to the verse before it
        if voiceMayMove { show(ref) }
    }

    /// "Colossians chapter one." then "verse 9 to 10.": the verse replaces the chapter's card instead of a stray "1:1" card.
    private func addSpoken(_ d: Detection) {
        if let r = d.ref, let s = lastSpoken, clock().timeIntervalSince(s.at) < 10, s.ref.book == r.book, s.ref.chapter == r.chapter,
           s.ref.start == 1, s.ref.end == 1, r != s.ref,
           let i = detections.firstIndex(where: { $0.kind == .spoken && $0.ref == s.ref }) { detections.remove(at: i) }
        addDetection(d)
    }

    private func addDetection(_ d: Detection) {
        detections.insert(d, at: 0)
        if detections.count > 40 { detections.removeLast(detections.count - 40) }
    }

    /// Quotes and paraphrases with no explicit reference.
    private func suggestByMeaning(from text: String) {
        guard settings.meaningSuggestions else { return }
        let words = text.split(separator: " ")
        // Word-for-word quotes first: cheap, exact, and in whatever translation the preacher reads from.
        if let quotes, let top = quotes.search(words.suffix(28).joined(separator: " "), context: verseContext).first,
           top.score >= 0.45 { suggestQuote(top); return }
        guard let index, index.isReady else { return }
        guard words.count >= 6, words.count - lastSuggestWords >= 4 || words.count < lastSuggestWords,
              Date().timeIntervalSince(lastSuggestAt) > 1.5 else { return }
        lastSuggestWords = words.count
        lastSuggestAt = Date()
        let tail = words.suffix(28).joined(separator: " ")
        suggestTask?.cancel()
        suggestTask = Task.detached(priority: .userInitiated) { [weak self] in
            // Paraphrases at 64–75% were noise all through the 26 Nov talk (Job 28:20, Proverbs 6:20); quotes keep the lower bar.
            let good = index.search(tail, limit: 4).filter { $0.score >= ($0.kind == .quote ? 0.62 : 0.76) && $0.keyword >= 0.25 }
            guard !Task.isCancelled, !good.isEmpty, let owner = self else { return }
            await MainActor.run {
                for hit in good.reversed() where !owner.detections.contains(where: { $0.ref == hit.ref && $0.kind != .spoken }) {
                    owner.addDetection(Detection(kind: hit.kind == .quote ? .quote : .paraphrase, ref: hit.ref, title: hit.ref.label,
                                                 subtitle: hit.kind == .quote ? "Quote" : "Paraphrase", score: hit.score))
                }
                // Never shown automatically: a sermon sentence can resemble a verse without quoting it ("I don't want…"
                // put Romans 7:19 up). Word-for-word quotes go through QuoteMatcher, which needs a long exact match.
            }
        }
    }

    private func suggestQuote(_ hit: QuoteMatcher.Hit) {
        let ref = hit.ref
        if case .verse(let l)? = live, l.book == ref.book, l.chapter == ref.chapter, ref.start >= l.start, ref.start <= l.end { return }
        // Heard a moment ago with fewer words: no second card, but more of the verse may now justify showing it.
        let again = lastRef.map { $0.ref == ref && Date().timeIntervalSince($0.at) < 20 } ?? false
        lastRef = (ref, Date())
        if !again, !detections.prefix(6).contains(where: { $0.ref == ref }) {
            addDetection(Detection(kind: .quote, ref: ref, title: ref.label, subtitle: "Quoted", score: hit.score))
            Log.write("quote: \(ref.label) matched=\(hit.matched) score=\(String(format: "%.2f", hit.score))")
        }
        // A long, clean match is unmistakable; shorter ones stay as a card for the operator.
        if settings.autoQuotes, settings.verseMode == .auto, settledOnScreen, hit.score >= 0.6, hit.matched >= 6 { show(ref) }
    }

    private func detectWords(in text: String) {
        guard settings.wordStudy else { return }
        let spoken = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)).intersection(Lexicon.notable)
        guard !spoken.isEmpty else { return }
        for e in Lexicon.entries(in: text, limit: 6) where !spoken.isDisjoint(with: e.english) {
            if let seen = wordSeen[e.strongs], Date().timeIntervalSince(seen) < 300 { continue }
            wordSeen[e.strongs] = Date()
            addDetection(Detection(kind: .word, entry: e, title: "\(e.original) · \(e.translit)", subtitle: "\(e.language.rawValue) \(e.strongs) — \(e.meaning)"))
        }
    }

    // MARK: Voice commands

    /// Manual means the operator alone moves the selection and the screen; the voice only fills Suggestions.
    var voiceMayMove: Bool { settings.verseMode == .auto }

    func run(_ command: Command) {
        guard voiceMayMove else {
            let title: String
            switch command { case .switchTranslation(let id): title = "Switch to \(id)"; case .action(let a): title = a.rawValue }
            addDetection(Detection(kind: .command, title: title, subtitle: "Heard · Manual mode"))
            return
        }
        switch command {
        case .switchTranslation(var id):
            if id == ReferenceParser.primaryTranslation { id = settings.primaryTranslation }
            guard translations.contains(where: { $0.id == id }), selectedID != id else { return }
            selectedID = id
            addDetection(Detection(kind: .command, title: "Switched to \(id)", subtitle: "Voice command"))
        case .action(let a):
            addDetection(Detection(kind: .command, title: a.rawValue, subtitle: "Voice command"))
            switch a {
            case .nextVerse: step(1)
            case .previousVerse: step(-1)
            case .nextChapter: stepChapter(1, showIt: true)
            case .previousChapter: stepChapter(-1, showIt: true)
            case .clearScreen: clear()
            case .blackScreen: blackout = true
            case .nextSlide: stepSlide(1)
            case .previousSlide: stepSlide(-1)
            }
        }
    }

    // MARK: Scripture browser

    func goTo(_ ref: VerseRef) {
        browseBook = ref.book; browseChapter = ref.chapter
        selStart = ref.start; selEnd = ref.end
    }

    func selectVerse(_ n: Int, extend: Bool) {
        if extend, let s = selStart { selEnd = n; selStart = min(s, n); if n < s { selEnd = s } } else { selStart = n; selEnd = n }
    }

    /// Typed reference ("john 3:16", "gen 1"). Returns false when it isn't a reference.
    @discardableResult
    func goToTyped(_ text: String) -> Bool {
        if let ref = ReferenceParser.find(in: text, translation: translation).first { goTo(ref); return true }
        // Follow the typing before the book name is finished: "joh" → John 1, "joh 3" → John 3, "joh 3 16" → John 3:16.
        guard let (book, rest) = Canon.completeBook(in: text) else { return false }
        if rest.isEmpty { goTo(VerseRef(book: book, chapter: 1, start: 1)); return true }
        guard let ref = ReferenceParser.find(in: Canon.name(book) + " " + rest, translation: translation).first else { return false }
        goTo(ref)
        return true
    }

    func stepChapter(_ delta: Int, showIt: Bool = false) {
        guard let tr = translation else { return }
        var book = browseBook, chapter = browseChapter + min(max(delta, -1), 1)
        if chapter < 1 {
            guard book > 1, tr.lastChapter(book - 1) > 0 else { return }
            book -= 1; chapter = tr.lastChapter(book)
        } else if chapter > tr.lastChapter(book) {
            guard tr.hasChapter(book + 1, 1) else { return }
            book += 1; chapter = 1
        }
        browseBook = book; browseChapter = chapter; selStart = 1; selEnd = 1
        if showIt, let p = preview { show(p) }
    }

    // MARK: Display control

    /// When a verse last went on screen. Auto mode lets a verse sit for a moment before a quote or read-along
    /// replaces it, so the screen doesn't flicker between near-matches. Spoken references always go straight up.
    private var shownAt = Date.distantPast
    var settledOnScreen: Bool { clock().timeIntervalSince(shownAt) > 4 }

    /// `caller` is filled in at the call site, so the log says what put each verse up (arrow, voice, read-along…).
    func show(_ ref: VerseRef, caller: String = #function) {
        goTo(ref)
        // Never put a reference over an empty slide: if this translation has no text for the verse (a missing verse,
        // different versification, Bibles still loading), keep what is on screen.
        guard translation?.verses(for: ref).contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) == true else {
            Log.write("not shown: \(ref.label) has no text in \(selectedID)")
            return
        }
        blackout = false
        if live != .verse(ref) { shownAt = clock() }
        if live != .verse(ref) { Log.write("shown: \(ref.label) [\(selectedID)] by \(caller)") }
        live = .verse(ref)
        if currentSession.references.last?.ref != ref { currentSession.references.append(.init(ref: ref, at: Date())) }
    }

    /// Set while the Songs or Slides tab is open: Return and the toolbar's Live take that tab's Preview instead of the verse.
    @Published var takePreviewSlide: (() -> Void)?
    func showPreview() {
        // On Scriptures, Show / Return / double-click always mean the verse, even with a song still on Program.
        if tab != .scriptures, let take = takePreviewSlide { take(); return }
        if let p = preview { show(p) }
    }

    func show(_ item: QueueItem) {
        switch item.content {
        case .verse(let r): show(r)
        case .slide(let s): blackout = false; live = .slide(s)
        }
    }

    func clear() { cleared = true; blackout = false }
    /// ⌘C and the toolbar button: a second press puts the words back.
    func toggleClear() { if cleared { cleared = false } else { clear() } }

    /// Puts a word-study card on screen.
    func showWord(_ e: LexiconEntry) {
        blackout = false
        live = .slide(Slide(kind: .word, title: "\(e.original)  \(e.translit)", body: "\(e.language.rawValue) · \(e.strongs)\n\(e.meaning)"))
    }

    func step(_ delta: Int) {
        if case .slide? = live, !activeSlides.isEmpty { stepSlide(delta); return }   // a song or deck is on: its next slide
        guard let tr = translation else { return }
        var base: VerseRef?
        if case .verse(let r)? = live { base = r } else { base = preview }
        guard let base, let next = tr.step(base, by: delta) else { return }
        show(next)
    }

    /// Moves the highlighted verse in the browser (used when nothing is live yet).
    func stepPreview(_ delta: Int) {
        guard let tr = translation, let base = preview, let next = tr.step(base, by: delta) else { return }
        goTo(VerseRef(book: next.book, chapter: next.chapter, start: next.start))
    }

    /// Arrow keys: next/previous verse (or slide) — live if something is on screen, otherwise the highlighted verse.
    func arrow(_ delta: Int) {
        switch live {
        case .verse: step(delta)
        case .slide: stepSlide(delta)
        case nil: stepPreview(delta)
        }
    }

    /// Decides what an unmodified key does. Returns true when it was handled (and should be swallowed).
    /// `textEditing`: a text field has text the arrows could move through; `inField`: a text field has focus at all.
    func handleKey(code: UInt16, chars: String = "", textEditing: Bool, inField: Bool = false) -> Bool {
        switch code {
        case 124, 125: if textEditing { return false }; arrow(1)       // → ↓
        case 123, 126: if textEditing { return false }; arrow(-1)      // ← ↑
        case 36, 76: if textEditing { return false }; showPreview()    // return
        case 53: clear()                                               // escape
        case 48: searchByTopic.toggle(); focusSearch += 1               // tab: reference ⇄ topic search
        case 51, 117:                                                  // delete: the plan rows picked in the sidebar
            if inField || planSelection.isEmpty { return false }; removeSelectedPlanItems()
        default:
            if inField { return false }
            // A lone L used to switch to Preview, and the screens stopped following without anyone noticing. ⌘L only now.
            if tab == .songs, chars.count == 1, let c = chars.first, jumpToSection(c) { return true }
            if let d = Int(chars), chars.count == 1 { typeVerseDigit(d); return true }
            return false
        }
        return true
    }

    private var sectionKey: (letter: Character, at: Date)?

    /// Songs: V verse, C chorus, P pre-chorus, B bridge, I intro, N interlude, T tag, O/E outro jump to the next such section and put it on;
    /// a digit straight after the letter picks that one ("V" then "2" = Verse 2).
    func jumpToSection(_ c: Character) -> Bool {
        guard let song = library.songs.first(where: { $0.id == songID }) else { return false }
        let slides = song.slides
        func kind(_ s: String?) -> Character? {
            let n = (s ?? "").lowercased()
            if n.contains("pre") { return "p" }
            if n.contains("chorus") || n.contains("refrain") { return "c" }
            for (k, words) in [("v", ["verse"]), ("b", ["bridge"]), ("i", ["intro"]), ("t", ["tag"]), ("o", ["outro", "ending"]),
                               ("n", ["interlude", "instrumental", "turnaround", "vamp"])] where words.contains(where: n.contains) { return Character(k) }
            return nil
        }
        // Section starts: where the label changes.
        let starts = slides.indices.filter { $0 == 0 || slides[$0 - 1].section != slides[$0].section }
        var target: Int?
        if let d = c.wholeNumberValue, let k = sectionKey, Date().timeIntervalSince(k.at) < 1.5 {
            target = starts.first { kind(slides[$0].section) == k.letter && slides[$0].section?.split(separator: " ").last.flatMap { Int($0) } == d }
            sectionKey = nil
        } else if "vcpbiton".contains(c) || c == "e" {
            let current = SlideMonitors.presenting(slides, self) ? activeSlideIndex : -1
            let want: Character = c == "e" ? "o" : c   // E (ending) and O (outro) are the same key
            let matches = starts.filter { kind(slides[$0].section) == want }
            target = matches.first { $0 > current } ?? matches.first
            sectionKey = (want, Date())
        } else { return false }
        if let t = target { present(slides: slides, at: t) }
        return true
    }

    /// Search box mode, toggled with Tab: a reference ("John 3:16") or a topic ("do not worry about tomorrow").
    @Published var searchByTopic = false
    /// Bumped to ask the search box to take keyboard focus.
    @Published var focusSearch = 0

    private var verseDigits = ""
    private var verseDigitsAt = Date.distantPast

    /// Number keys jump to a verse of the open chapter: "1" then "2" quickly selects verse 12.
    private func typeVerseDigit(_ d: Int) {
        if Date().timeIntervalSince(verseDigitsAt) > 1 { verseDigits = "" }
        verseDigitsAt = Date()
        verseDigits += String(d)
        guard let tr = translation else { return }
        if let n = Int(verseDigits), tr.hasVerse(browseBook, browseChapter, n) { selStart = n; selEnd = n }
        else if d > 0, tr.hasVerse(browseBook, browseChapter, d) { verseDigits = String(d); selStart = d; selEnd = d }
    }

    private var keyMonitor: Any?

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // Only the operator window: Studio, Theme Designer and Settings are ordinary windows now, and Esc there must not clear the projector.
            guard let window = event.window ?? NSApp.keyWindow, window.title == "Anthem", !window.isSheet, window.attachedSheet == nil, NSApp.modalWindow == nil else { return event }
            // ⌘C clears the words (background stays) unless a text field or editor has focus, where it copies as usual.
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, event.charactersIgnoringModifiers == "c",
               !(window.firstResponder is NSText) {
                MainActor.assumeIsolated { self.toggleClear() }
                return nil
            }
            guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
            // Arrow keys move a text cursor only when there is text to move through.
            var typing = false, inField = false
            if let editor = window.firstResponder as? NSText { typing = !editor.string.isEmpty; inField = true }
            // Escape in a text field just leaves the field, rather than clearing the screen mid-search.
            if event.keyCode == 53, inField { window.makeFirstResponder(nil); return nil }
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            return MainActor.assumeIsolated { self.handleKey(code: event.keyCode, chars: chars, textEditing: typing, inField: inField) } ? nil : event
        }
    }

    /// The Logo quick screen: one click puts the church logo on Program (asks for the picture the first time).
    func showLogo() {
        if settings.logoFile == nil, let url = MediaPanel.choosePicture() { settings.logoFile = SlideImport.adopt(url).path }
        guard let file = settings.logoFile else { return }
        present(slides: [Slide(id: Self.logoSlideID, kind: .media, title: "Logo", media: file)], at: 0)
        cleared = false   // the same logo again after taking it off
    }
    static let logoSlideID = UUID()

    /// One of the operator's quick screens ("Please silence your phones", a welcome picture): straight to Program.
    func showQuickScreen(_ slide: Slide) { present(slides: [slide], at: 0); cleared = false }
    func addQuickScreen(_ slide: Slide) { var s = slide; s.id = UUID(); settings.quickScreens.append(s) }

    func addToQueue(_ ref: VerseRef) { queue.append(QueueItem(content: .verse(ref), title: ref.label)) }

    /// A song going live notes its key; a song with no key leaves the pad as it was.
    private func notePadKey(for owner: UUID) {
        guard let item = plan.first(where: { $0.id == owner }), item.kind == .song,
              let song = library.songs.first(where: { $0.id == item.refID }),
              // No key typed in: the song's chords say which key it's in.
              let k = PadMIDI.program(forKey: song.key) ?? PadPlayer.key(fromChords: song.lyrics) else { return }
        padKey = k
        sendPad()
    }

    private func emitPad(_ k: Int) {
        if padPlaysHere {
            let source: PadPlayer.Source = settings.padMode == "files" ? .files(settings.padFolder.map { URL(fileURLWithPath: $0) }) : .builtIn
            padPlayer.volume = Float(settings.padVolume)
            if let problem = padPlayer.play(key: k, source: source, outputUID: settings.padOutputUID, firstChannel: settings.padChannel) {
                padStatus = problem; Log.write("pad: \(problem)"); return
            }
            padSent = k
            padStatus = "Playing \(PadPlayer.names[k])"
            return
        }
        switch settings.padMode {
        case "note": padMIDI.play(key: k, octave: settings.padOctave, replacing: padSent)
        case "program": padMIDI.send(program: k)
        default: padMIDI.solo(key: k, base: settings.padCC, replacing: padSent)
        }
        padSent = k
        if let e = padMIDI.setupError { padStatus = e; return }
        padStatus = "Sent \(settings.padMode == "cc" ? "CC \(settings.padCC + k) = 127" : settings.padMode == "note" ? "note on" : "Program \(k)") · IAC Driver \(padMIDI.hasIAC ? "found, sent" : "not found")"
    }

    /// Settings → Pad test buttons: sends a key now, so Logic can learn it or the pad can be checked without a song.
    /// In Logic mode the key keeps flipping off/on for 8 s (ending on), so Logic can learn it after the operator switches windows.
    func padTest(_ k: Int) {
        emitPad(k)
        padFlip?.cancel()
        guard settings.padMode == "cc" else { return }
        let n = settings.padCC + k
        padFlip = Task { [padMIDI] in
            for i in 0..<16 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
                padMIDI.cc(n, i % 2 == 0 ? 0 : 127)
            }
        }
    }

    /// Output › Stop Pad: fades the pad out until the next song with a key goes live.
    func stopPad() { releasePad(); padKey = nil }
    var padIsOn: Bool { padSent != nil }

    /// Lets go of whatever the pad is holding (note or Logic Solo), using the settings it was sent with.
    func releasePad(using s: AppSettings? = nil) {
        let s = s ?? settings
        guard let k = padSent else { return }
        padFlip?.cancel()
        switch s.padMode {
        case "builtin", "files": padPlayer.stop(); padStatus = "Stopped"
        case "note": padMIDI.release(key: k, octave: s.padOctave)
        case "cc": padMIDI.cc(s.padCC + k, 0)
        default: break                                   // a Program Change holds nothing
        }
        padSent = nil
    }

    /// Sends the key once per change (not per verse). Runs on the Mac that has MainStage, whether the song went live here or on a linked Mac.
    private func sendPad() {
        guard settings.padMIDI, let k = padKey, k != padSent else { return }
        emitPad(k)
    }

    /// `owner`: the plan item these slides come from, when the caller knows it (double-click, the section loop).
    func present(slides: [Slide], at index: Int, owner: UUID? = nil) {
        // New slides belong to the selected plan item only if its song or deck is the one open; stepping keeps the owner.
        if let owner {
            if slides.map(\.body) != activeSlides.map(\.body) || owner != livePlanItemID { itemStart = Date() }
            livePlanItemID = owner
            notePadKey(for: owner)
        } else if slides != activeSlides {
            if slides.map(\.body) != activeSlides.map(\.body) { itemStart = Date() }   // song order copies get new ids; same words = same item
            let item = plan.first { $0.id == planItemID }
            livePlanItemID = item.flatMap { ($0.kind == .song && tab == .songs && $0.refID == songID) || ($0.kind == .deck && tab == .slides && $0.refID == deckID)
                || ($0.kind == .countdown && slides.first?.kind == .countdown)
                || ($0.kind == .media && slides.count == 1 && slides.first?.media == $0.media) ? $0.id : nil }
            // Take, double-click and slide clicks in Songs reach here without an owner: the pad still follows the song.
            if let id = livePlanItemID { notePadKey(for: id) }
        }
        loopTask?.cancel()
        if let i = plan.firstIndex(where: { $0.id == livePlanItemID }) {
            let sectionLoop = ServicePlan.loopNext(after: i, in: plan) != nil
            let section = ServicePlan.sectionIndex(of: i, in: plan).flatMap { plan[$0].seconds }
            // A deck keeps its own pace; inside a looping section everything else takes the section's.
            if let s = plan[i].seconds ?? (sectionLoop ? section : nil), s > 0, slides.count > 1 || sectionLoop { scheduleLoop(s) }
        }
        activeSlides = slides
        if slides.indices.contains(index + 1), let next = slides[index + 1].media { BackgroundImages.prefetch(next) }   // decoded before the deck gets there
        activeSlideIndex = min(max(index, 0), max(slides.count - 1, 0))
        guard slides.indices.contains(activeSlideIndex) else { return }
        blackout = false
        live = .slide(slides[activeSlideIndex])
        slideSuggestion = nil
    }

    func stepSlide(_ delta: Int) {
        guard !activeSlides.isEmpty else { return }
        let n = activeSlideIndex + delta
        // Past the end of a live plan item: open the next one, its first slide waiting in Next. The following → puts it on.
        if !activeSlides.indices.contains(n), livePlanItemID != nil, livePlanItemID == planItemID,
           let i = plan.firstIndex(where: { $0.id == planItemID }), passCues(from: i, delta) {
            return
        }
        if delta > 0, livePlanItemID != nil, livePlanItemID != planItemID, let take = takePreviewSlide,
           let item = plan.first(where: { $0.id == planItemID }), item.kind == .song || item.kind == .deck {
            take(); return
        }
        present(slides: activeSlides, at: n)
    }

    /// Announcement loop: the next slide every `seconds`, wrapping, for as long as these slides stay on air.
    private func scheduleLoop(_ seconds: Int) {
        loopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, activeSlides.indices.contains(activeSlideIndex),
                  live == .slide(activeSlides[activeSlideIndex]) else { return }
            if blackout || cleared { scheduleLoop(seconds); return }   // hold while blanked, carry on after
            if MediaPlayer.shared.playing { scheduleLoop(1); return }    // a video in the loop plays to its end first
            let n = activeSlideIndex + 1
            // Last slide of an item in a looping section: on to the section's next picture, video or deck.
            if n >= activeSlides.count, let i = plan.firstIndex(where: { $0.id == self.livePlanItemID }),
               let j = ServicePlan.loopNext(after: i, in: plan), let next = slides(for: plan[j]), !next.isEmpty {
                planItemID = plan[j].id
                present(slides: next, at: 0, owner: plan[j].id)
                return
            }
            present(slides: activeSlides, at: n % activeSlides.count)
        }
    }

    // MARK: Alerts

    func showAlert(_ text: String, seconds: Double = 10) {
        alert = text
        alertTask?.cancel()
        guard seconds > 0 else { return }
        alertTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.alert = nil }
        }
    }

    func hideAlert() { alertTask?.cancel(); alert = nil }

    // MARK: Follow the service

    private func followService(_ text: String) {
        guard settings.follow != .off, activeSlides.count > 1 else { return }
        let words = SemanticIndex.terms(text)
        guard words.count >= 4 else { return }
        let heard = Set(words)
        var best: (Int, Double)?
        for (i, slide) in activeSlides.enumerated() where i != activeSlideIndex && slide.kind != .verse {
            let terms = Set(SemanticIndex.terms(slide.title + " " + slide.body))
            guard terms.count >= 2 else { continue }
            let overlap = Double(heard.intersection(terms).count)
            let score = overlap / Double(terms.count).squareRoot()
            if overlap >= 2, score > (best?.1 ?? 1.2) { best = (i, score) }
        }
        guard let (i, _) = best else { return }
        // Manual mode is hands-off: the voice only ever suggests the slide.
        if settings.follow == .auto, voiceMayMove { present(slides: activeSlides, at: i) } else { slideSuggestion = i }
    }

    // MARK: Remote control

    /// One action from OSC or the web remote. Returns an error message, or nil when it worked.
    func remoteAction(_ action: String, _ value: String?) -> String? {
        let v = value?.trimmingCharacters(in: .whitespaces) ?? ""
        func flag(_ current: Bool) -> Bool {
            switch v.lowercased() {
            case "1", "true", "on", "yes": true
            case "0", "false", "off", "no": false
            // OSC numbers arrive as "1.0" / "0.0"; a Companion button release must switch off, not toggle again.
            default: Double(v).map { $0 > 0.5 } ?? !current
            }
        }
        switch action {
        case "next": arrow(1)
        case "prev", "previous": arrow(-1)
        case "nextslide": stepSlide(1)
        case "prevslide": stepSlide(-1)
        case "show": outputsLive = true; if live == nil { showPreview() }
        case "hide", "clear": clear()
        case "black": blackout = flag(blackout)
        case "live", "on_air": outputsLive = flag(outputsLive)
        case "mode":
            guard let m = VerseMode.allCases.first(where: { $0.rawValue.lowercased() == v.lowercased() }) else { return "mode must be auto or manual" }
            settings.verseMode = m
        case "theme":
            guard let t = themes.all.first(where: { $0.name.lowercased() == v.lowercased() || $0.id == v }) else { return "no theme named “\(v)”" }
            var c = outputConfig("main"); c.themeID = t.id; outputs["main"] = c
        case "goto", "verse":
            guard let ref = ReferenceParser.find(in: v, translation: translation).first else { return "not a reference: “\(v)”" }
            show(ref)
        case "translation":
            guard let tr = translations.first(where: { $0.id.lowercased() == v.lowercased() }) else { return "no translation “\(v)”" }
            selectedID = tr.id
        case "plan":
            guard let item = plan.first(where: { $0.id.uuidString == v }) else { return "that item isn't in this service" }
            planItemID = item.id; goLive(item)
        case "slide":
            // "<song or deck id>:<slide number from 0>"
            // "<song or deck id>:<slide number from 0>[:<service item id>]" — the item, when opened from the service.
            let parts = v.split(separator: ":"), id = parts.first.map(String.init) ?? "", i = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            guard let slides = library.songs.first(where: { $0.id.uuidString == id })?.slides ?? library.decks.first(where: { $0.id.uuidString == id })?.slides
            else { return "no song or deck with that id" }
            let item = parts.count > 2 ? plan.first { $0.id.uuidString == parts[2] } : nil
            if let item { planItemID = item.id }
            present(slides: slides, at: i, owner: item?.id)
        case "browse": if !goToTyped(v) { return "not a reference: “\(v)”" }
        case "select":
            let ns = v.split(separator: "-").compactMap { Int($0) }
            guard let a = ns.first else { return "select needs a verse number" }
            selStart = min(a, ns.last ?? a); selEnd = max(a, ns.last ?? a)
        case "chapter": stepChapter(min(max(Int(v) ?? 1, -1), 1))      // one chapter either way; a huge number can't overflow
        case "showselected":
            guard let p = preview else { return "pick a verse first" }
            show(p)
        case "toggleclear": toggleClear()
        case "alert": if v.isEmpty { hideAlert() } else { showAlert(v) }
        case "hidealert": hideAlert()
        default: return "unknown action “\(action)” — try: " + RemoteControl.actions.joined(separator: ", ")
        }
        return nil
    }

    private func remoteStatus() -> [String: Any] {
        var label: String?
        switch live {
        case .verse(let r)?: label = r.label
        case .slide(let s)?: label = s.title.isEmpty ? "Slide" : s.title
        case nil: label = nil
        }
        return ["live": label ?? NSNull(), "outputsLive": outputsLive, "blackout": blackout, "mode": settings.verseMode.rawValue,
                "translation": selectedID, "theme": outputTheme("main").name, "listening": speech.isListening,
                "themes": themes.all.map(\.name), "translations": translations.map(\.id),
                // For the phone remote: when these change, it reloads the pictures and highlights.
                "screenKey": "\(displayed?.key ?? "none")|\(blackout)|\(outputTheme("main").id)|\(selectedID)",
                "previewKey": "\(preview?.label ?? "none")|\(outputTheme("main").id)|\(selectedID)",
                "cleared": cleared, "selected": preview?.label ?? NSNull(),
                "browse": "\(Canon.name(browseBook)) \(browseChapter)", "livePlanItem": livePlanItemID?.uuidString ?? NSNull(),
                "liveSlide": { if case .slide(let s)? = live { return s.body } else { return NSNull() } }() as Any,
                "liveIndex": activeSlideIndex]
    }

    // MARK: Linked Macs

    private func publishLink() {
        guard link.running else { return }
        link.publish(LinkState(live: live, outputsLive: outputsLive, blackout: blackout, cleared: cleared, alert: alert,
                               padKey: padKey, translation: linkedTranslationMissing ?? selectedID), listening: speech.isListening)
    }

    private func applyLinked(_ s: LinkState) {
        if s.live != live {
            live = s.live
            if case .verse(let r)? = s.live { goTo(r); Log.write("linked: \(r.label) [\(s.translation)]") }
        }
        if let k = s.padKey, k != padKey { padKey = k; sendPad() }
        if outputsLive != s.outputsLive { outputsLive = s.outputsLive }
        if blackout != s.blackout { blackout = s.blackout }
        if cleared != (s.cleared ?? false) { cleared = s.cleared ?? false }
        if alert != s.alert { alert = s.alert }
        if s.translation != selectedID {
            if translations.contains(where: { $0.id == s.translation }) { selectedID = s.translation }
            else { linkedTranslationMissing = s.translation }
        }
    }

    // MARK: Outputs + NDI

    func applyOutputs() {
        for id in Self.outputIDs {
            let cfg = effectiveOutput(id)
            ndi.configure(channel: id, enabled: cfg.enabled && cfg.target == "ndi", name: cfg.ndiName, format: cfg.format)
        }
        if uiReady { windows.sync(outputs: Self.outputIDs.map { ($0, outputTitle($0), effectiveOutput($0)) }, state: self) }
        pushNDI()
    }

    /// Output windows are created only once the operator window is on screen, so they never pre-empt it.
    private var uiReady = false
    func uiAppeared() {
        guard !uiReady else { return }
        uiReady = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.applyOutputs() }
    }

    func setNDIPath(_ path: String) {
        UserDefaults.standard.set(path, forKey: "ndiPath")
        ndi.customLibraryPath = path
        applyOutputs()
    }

    private func pushNDI() {
        guard ndi.isRunning else { return }
        for id in Self.outputIDs {
            ndi.update(channel: id, content: displayed, translation: outputTranslation(id), theme: outputTheme(id), alert: alert(for: id), blackout: blackout)
        }
    }

    // MARK: Sermons

    func newSession(keepingCurrent: Bool = true) {
        if keepingCurrent { persistCurrent() }
        if speech.isListening { toggleListening() }
        let fresh = SermonSession(title: Self.defaultTitle())
        sessions.insert(fresh, at: 0)
        currentID = fresh.id
        speech.reset(with: "")
        detections = []
    }

    func persistCurrent() {
        var s = currentSession
        let heard = speech.bestTranscript
        if !heard.isEmpty { s.transcript = heard }
        currentSession = s
        if !s.transcript.isEmpty || s.notes != nil || !s.references.isEmpty { SessionStore.save(s) }
    }

    func update(_ id: UUID, _ edit: (inout SermonSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        edit(&sessions[i])
        SessionStore.save(sessions[i])
    }

    func delete(_ id: UUID) {
        guard let s = sessions.first(where: { $0.id == id }) else { return }
        SessionStore.delete(s)
        sessions.removeAll { $0.id == id }
        if id == currentID { newSession(keepingCurrent: false) }     // the deleted sermon must not be saved again as "Untitled"
    }

    func generateNotes(for id: UUID) {
        if id == currentID { persistCurrent() }
        guard isPro, let s = sessions.first(where: { $0.id == id }), !notesBusy else { return }
        notesBusy = true
        notesStatus = "Starting…"
        let transcript = s.transcript
        let refs = s.references.map(\.ref)
        Task {
            let notes = await NotesGenerator.generate(transcript: transcript, references: refs) { msg in
                Task { @MainActor in self.notesStatus = msg }
            }
            update(id) { session in
                session.notes = notes
                if !notes.title.isEmpty, session.title.hasPrefix("Sermon ·") { session.title = notes.title }
            }
            notesBusy = false
            notesStatus = notes.generatedByAI ? "Notes written with on-device AI." : "Notes written."
        }
    }

    /// Builds slides from the notes and saves them as a deck in the Slides tab.
    func buildSlides(for id: UUID) {
        guard let s = sessions.first(where: { $0.id == id }), let notes = s.notes else { return }
        let slides = SlideBuilder.build(from: notes, references: s.references.map(\.ref))
        update(id) { $0.slides = slides }
        let title = notes.title.isEmpty ? s.title : notes.title
        if let i = library.decks.firstIndex(where: { $0.title == title }) { library.decks[i].slides = slides }
        else { library.decks.insert(Deck(title: title, slides: slides), at: 0) }
    }
}
