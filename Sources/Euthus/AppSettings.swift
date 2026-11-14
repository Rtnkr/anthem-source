import Foundation

struct OutputFormat: Hashable, Codable, Identifiable {
    var width: Int
    var height: Int
    var fps: Int
    var id: String { label }
    var label: String { "\(width) x \(height) / \(fps)Hz" }

    static let hd60 = OutputFormat(width: 1920, height: 1080, fps: 60)
    static let all = [hd60, OutputFormat(width: 1920, height: 1080, fps: 30), OutputFormat(width: 1280, height: 720, fps: 60),
                      OutputFormat(width: 1280, height: 720, fps: 30), OutputFormat(width: 3840, height: 2160, fps: 30)]
}

enum VerseMode: String, Codable, CaseIterable, Identifiable { case auto = "Auto", manual = "Manual"; var id: String { rawValue } }
enum FollowMode: String, Codable, CaseIterable, Identifiable { case off = "Off", suggest = "Suggest", auto = "Auto"; var id: String { rawValue } }

struct AppSettings: Codable, Equatable {
    var verseMode: VerseMode = .auto
    var primaryTranslation = "NKJV"
    var wordStudy = true
    var autoQuotes = false
    var followChapter = true
    var meaningSuggestions = true
    var follow: FollowMode = .suggest
    var speech = SpeechSettings()
    var voiceCommands = true
    var custom: [CustomCommand] = []
    var link = true                     // share the live picture with other Euthus Macs on this network
    var remoteControl = false           // OSC + web remote on the local network
    var oscPort = 8000
    var httpPort = 8080
    /// The web remote needs this key (it's in the phone link shown in Settings), so a stranger on the network can't drive the screen.
    var remoteKey = AppSettings.newKey()
    static func newKey() -> String { String((0..<16).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! }) }
    var mediaFolder: String?           // images and videos offered as live backgrounds (Media panel)
    var stage = StageStyle()           // how the confidence (stage) screen looks
    var logoFile: String?              // the Logo quick screen (a copy in Application Support/Euthus/Media)
    var alertPresets = ["Parents of the child in the nursery — please go to the nursery.", "Please silence your phones.", "Welcome! Please take a seat."]

    init() {}

    // Settings saved by an older version keep their values and take defaults for anything new.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = AppSettings()
        verseMode = try c.decodeIfPresent(VerseMode.self, forKey: .verseMode) ?? d.verseMode
        primaryTranslation = try c.decodeIfPresent(String.self, forKey: .primaryTranslation) ?? d.primaryTranslation
        wordStudy = try c.decodeIfPresent(Bool.self, forKey: .wordStudy) ?? d.wordStudy
        autoQuotes = try c.decodeIfPresent(Bool.self, forKey: .autoQuotes) ?? d.autoQuotes
        followChapter = try c.decodeIfPresent(Bool.self, forKey: .followChapter) ?? d.followChapter
        meaningSuggestions = try c.decodeIfPresent(Bool.self, forKey: .meaningSuggestions) ?? d.meaningSuggestions
        follow = try c.decodeIfPresent(FollowMode.self, forKey: .follow) ?? d.follow
        speech = try c.decodeIfPresent(SpeechSettings.self, forKey: .speech) ?? d.speech
        voiceCommands = try c.decodeIfPresent(Bool.self, forKey: .voiceCommands) ?? d.voiceCommands
        custom = try c.decodeIfPresent([CustomCommand].self, forKey: .custom) ?? d.custom
        alertPresets = try c.decodeIfPresent([String].self, forKey: .alertPresets) ?? d.alertPresets
        link = try c.decodeIfPresent(Bool.self, forKey: .link) ?? d.link
        remoteControl = try c.decodeIfPresent(Bool.self, forKey: .remoteControl) ?? d.remoteControl
        oscPort = try c.decodeIfPresent(Int.self, forKey: .oscPort) ?? d.oscPort
        httpPort = try c.decodeIfPresent(Int.self, forKey: .httpPort) ?? d.httpPort
        remoteKey = try c.decodeIfPresent(String.self, forKey: .remoteKey) ?? d.remoteKey
        mediaFolder = try c.decodeIfPresent(String.self, forKey: .mediaFolder)
        stage = try c.decodeIfPresent(StageStyle.self, forKey: .stage) ?? StageStyle()
        logoFile = try c.decodeIfPresent(String.self, forKey: .logoFile)
    }
    private enum Keys: String, CodingKey {
        case verseMode, primaryTranslation, wordStudy, autoQuotes, followChapter, meaningSuggestions, follow, speech, voiceCommands, custom, alertPresets, link, remoteControl, oscPort, httpPort, remoteKey, mediaFolder, stage, logoFile
    }
}

/// Audience outputs use a theme; the confidence layout is a fixed, readable view for the stage.
enum OutputLayout: String, Codable, CaseIterable, Identifiable {
    case audience = "Audience", confidence = "Confidence monitor"
    var id: String { rawValue }
}

/// The confidence (stage) screen's look, set in Theme Designer › Stage screen.
struct StageStyle: Codable, Equatable {
    var background = RGBA.black
    var text = RGBA.white
    var chords = RGBA(1, 0.9, 0.2)
    var title = RGBA(1, 1, 1, 0.55)
    var textScale = 1.0
    var chordScale = 0.8
    var showTitle = true
    var showTimer = true
    var showNext = true
    var showClock = true

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = StageStyle()
        background = try c.decodeIfPresent(RGBA.self, forKey: .background) ?? d.background
        text = try c.decodeIfPresent(RGBA.self, forKey: .text) ?? d.text
        chords = try c.decodeIfPresent(RGBA.self, forKey: .chords) ?? d.chords
        title = try c.decodeIfPresent(RGBA.self, forKey: .title) ?? d.title
        textScale = try c.decodeIfPresent(Double.self, forKey: .textScale) ?? d.textScale
        chordScale = try c.decodeIfPresent(Double.self, forKey: .chordScale) ?? d.chordScale
        showTitle = try c.decodeIfPresent(Bool.self, forKey: .showTitle) ?? true
        showTimer = try c.decodeIfPresent(Bool.self, forKey: .showTimer) ?? true
        showNext = try c.decodeIfPresent(Bool.self, forKey: .showNext) ?? true
        showClock = try c.decodeIfPresent(Bool.self, forKey: .showClock) ?? true
    }
    private enum Keys: String, CodingKey { case background, text, chords, title, textScale, chordScale, showTitle, showTimer, showNext, showClock }
}

struct OutputConfig: Codable, Equatable {
    var enabled = true
    var themeID = "azure"
    var translationID: String?          // nil = same as the scripture panel
    var target = "window"               // "window", "ndi", or "display:<id>"
    var format = OutputFormat.hd60
    var ndiName = "Euthus"
    var layout = OutputLayout.audience
    var mediaBackgrounds: Bool?         // nil = yes; off for a keyed livestream output whose green must stay green
    var name: String?                   // the operator's name for it ("Projector", "Confidence", "ATEM")

    init(enabled: Bool = true, themeID: String = "azure", translationID: String? = nil, target: String = "window",
         format: OutputFormat = .hd60, ndiName: String = "Euthus") {
        self.enabled = enabled; self.themeID = themeID; self.translationID = translationID
        self.target = target; self.format = format; self.ndiName = ndiName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        themeID = try c.decodeIfPresent(String.self, forKey: .themeID) ?? "azure"
        translationID = try c.decodeIfPresent(String.self, forKey: .translationID)
        target = try c.decodeIfPresent(String.self, forKey: .target) ?? "window"
        format = try c.decodeIfPresent(OutputFormat.self, forKey: .format) ?? .hd60
        ndiName = try c.decodeIfPresent(String.self, forKey: .ndiName) ?? "Euthus"
        layout = try c.decodeIfPresent(OutputLayout.self, forKey: .layout) ?? .audience
        mediaBackgrounds = try c.decodeIfPresent(Bool.self, forKey: .mediaBackgrounds)
        name = try c.decodeIfPresent(String.self, forKey: .name)
    }
    private enum Keys: String, CodingKey { case enabled, themeID, translationID, target, format, ndiName, layout, mediaBackgrounds, name }
}

struct Detection: Identifiable {
    enum Kind { case spoken, quote, paraphrase, word, command }
    let id = UUID()
    let kind: Kind
    var ref: VerseRef?
    var entry: LexiconEntry?
    var title: String
    var subtitle = ""
    var score: Double?
    let date = Date()
}

struct QueueItem: Identifiable, Equatable {
    let id = UUID()
    var content: LiveContent
    var title: String
}
