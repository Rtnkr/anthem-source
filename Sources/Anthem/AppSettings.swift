import Foundation
import SwiftUI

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
    var link = true                     // share the live picture with other Anthem Macs on this network
    /// Linked Macs must share this code; a new install makes its own, so nothing links until the operator pairs them.
    var linkCode = AppSettings.newCode()
    static func newCode() -> String { String((0..<6).map { _ in "ABCDEFGHJKMNPQRSTUVWXYZ23456789".randomElement()! }) }
    /// OSC carries no key, so it's accepted from this Mac and from these addresses only (comma-separated IPs, e.g. a lighting desk).
    var oscTrusted = ""
    var padMode = "builtin"             // "builtin" Anthem's own warm pad · "files" the operator's recordings · "note" held note to any DAW · "program" patches · "cc" Logic drone tracks (Solo per key)
    var padCC = 20                      // first controller number: C = 20 … B = 31
    var padOctave = 2                   // C2 = MIDI note 36
    var padMIDI = false                 // pads follow the live song's key (by MIDI to Logic/MainStage, or Anthem plays them)
    var padFolder: String?              // "files" mode: a folder of pad recordings, one per key ("C.wav", "Pad C#.m4a"…)
    var padVolume = 0.8
    var padOutputUID: String?           // where Anthem plays the pads (nil = the Mac's sound output)
    var padChannel = 0                  // first of the two output channels (0 = 1-2, 2 = 3-4…), e.g. a mixer's USB return
    var remoteControl = false           // OSC + web remote on the local network
    var oscPort = 8000
    var httpPort = 8080
    /// The web remote needs this key (it's in the phone link shown in Settings), so a stranger on the network can't drive the screen.
    var remoteKey = AppSettings.newKey()
    static func newKey() -> String { String((0..<16).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! }) }
    var mediaFolder: String?           // images and videos offered as live backgrounds (Media panel)
    var stage = StageStyle()           // how the confidence (stage) screen looks
    var logoFile: String?              // the Logo quick screen (a copy in Application Support/Anthem/Media)
    var quickScreens: [Slide] = []
    var watchedOutputs: [String]?      // which outputs are watched beside Program; nil = the ones in use     // Proclaim-style quick screens: one click puts them on Program (text, picture or video)
    var alertPresets = ["Parents of the child in the nursery — please go to the nursery.", "Please silence your phones.", "Welcome! Please take a seat."]

    init() {}

    // Settings saved by an older version keep their values and take defaults for anything new. A value this version
    // can't read (a newer version's option, a damaged entry) falls back to its default on its own: it never resets the rest.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = AppSettings()
        verseMode = c.lenient(.verseMode) as VerseMode? ?? d.verseMode
        primaryTranslation = c.lenient(.primaryTranslation) as String? ?? d.primaryTranslation
        wordStudy = c.lenient(.wordStudy) as Bool? ?? d.wordStudy
        autoQuotes = c.lenient(.autoQuotes) as Bool? ?? d.autoQuotes
        followChapter = c.lenient(.followChapter) as Bool? ?? d.followChapter
        meaningSuggestions = c.lenient(.meaningSuggestions) as Bool? ?? d.meaningSuggestions
        follow = c.lenient(.follow) as FollowMode? ?? d.follow
        speech = c.lenient(.speech) as SpeechSettings? ?? d.speech
        voiceCommands = c.lenient(.voiceCommands) as Bool? ?? d.voiceCommands
        custom = c.lenientArray(.custom) as [CustomCommand]? ?? d.custom
        alertPresets = c.lenient(.alertPresets) as [String]? ?? d.alertPresets
        link = c.lenient(.link) as Bool? ?? d.link
        padMode = c.lenient(.padMode) as String? ?? d.padMode
        padCC = c.lenient(.padCC) as Int? ?? d.padCC
        padOctave = c.lenient(.padOctave) as Int? ?? d.padOctave
        padMIDI = c.lenient(.padMIDI) as Bool? ?? d.padMIDI
        remoteControl = c.lenient(.remoteControl) as Bool? ?? d.remoteControl
        oscPort = c.lenient(.oscPort) as Int? ?? d.oscPort
        httpPort = c.lenient(.httpPort) as Int? ?? d.httpPort
        remoteKey = c.lenient(.remoteKey) as String? ?? d.remoteKey
        mediaFolder = c.lenient(.mediaFolder) as String?
        stage = c.lenient(.stage) as StageStyle? ?? StageStyle()
        logoFile = c.lenient(.logoFile) as String?
        quickScreens = c.lenientArray(.quickScreens) as [Slide]? ?? []
        watchedOutputs = c.lenient(.watchedOutputs) as [String]?
        linkCode = c.lenient(.linkCode) as String? ?? d.linkCode
        padFolder = c.lenient(.padFolder) as String?
        padVolume = c.lenient(.padVolume) as Double? ?? d.padVolume
        padOutputUID = c.lenient(.padOutputUID) as String?
        padChannel = c.lenient(.padChannel) as Int? ?? d.padChannel
        oscTrusted = c.lenient(.oscTrusted) as String? ?? d.oscTrusted
    }
    private enum Keys: String, CodingKey {
        case verseMode, primaryTranslation, wordStudy, autoQuotes, followChapter, meaningSuggestions, follow, speech, voiceCommands, custom, alertPresets, link, padMode, padCC, padOctave, padMIDI, remoteControl, oscPort, httpPort, remoteKey, mediaFolder, stage, logoFile, quickScreens, watchedOutputs, linkCode, oscTrusted, padFolder, padVolume, padOutputUID, padChannel
    }
}

/// Audience outputs use a theme; the confidence layout is a fixed, readable view for the stage.
/// What an output is for, as the operator picks it in Outputs (Proclaim's virtual screens). Stored as layout + keyColor.
enum ScreenKind: String, CaseIterable, Identifiable {
    case audience = "Audience", stage = "Stage", stream = "Stream / ATEM"
    var id: String { rawValue }
    var detail: String {
        switch self {
        case .audience: "Projector or TV for the congregation."
        case .stage: "Confidence screen with next line, timer and clock."
        case .stream: "Lower third on a key colour for ATEM or stream."
        }
    }
}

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
    /// Formatting: the font family ("SF Pro" = the system font), centred words, and the size of the next-slide line.
    var fontName = "SF Pro"
    var centered = false
    var nextScale = 1.0
    /// Where the current slide and the next slide sit, as fractions of the screen (dragged in Theme Designer › Stage screen).
    var currentBox = Box(x: 0.02, y: 0.13, w: 0.96, h: 0.62)
    var nextBox = Box(x: 0.02, y: 0.78, w: 0.72, h: 0.19)

    struct Box: Codable, Equatable {
        var x, y, w, h: Double
        func rect(in size: CGSize) -> CGRect { CGRect(x: x * size.width, y: y * size.height, width: w * size.width, height: h * size.height) }
        /// Kept on screen and at least a tenth of it in each direction.
        func clamped() -> Box {
            let w = min(max(self.w, 0.1), 1), h = min(max(self.h, 0.1), 1)
            return Box(x: min(max(x, 0), 1 - w), y: min(max(y, 0), 1 - h), w: w, h: h)
        }
    }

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
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName) ?? d.fontName
        centered = try c.decodeIfPresent(Bool.self, forKey: .centered) ?? false
        nextScale = try c.decodeIfPresent(Double.self, forKey: .nextScale) ?? d.nextScale
        currentBox = try c.decodeIfPresent(Box.self, forKey: .currentBox) ?? d.currentBox
        nextBox = try c.decodeIfPresent(Box.self, forKey: .nextBox) ?? d.nextBox
    }

    func font(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        switch fontName {
        case "SF Pro": .system(size: size, weight: weight)
        case "SF Rounded": .system(size: size, weight: weight, design: .rounded)
        case "New York": .system(size: size, weight: weight, design: .serif)
        default: .custom(fontName, size: size).weight(weight)
        }
    }
    private enum Keys: String, CodingKey { case background, text, chords, title, textScale, chordScale, showTitle, showTimer, showNext, showClock, fontName, centered, nextScale, currentBox, nextBox }
}

struct OutputConfig: Codable, Equatable {
    var enabled = true
    var themeID = "azure"
    var translationID: String?          // nil = same as the scripture panel
    var target = "window"               // "window", "ndi", or "display:<id>"
    var format = OutputFormat.hd60
    var ndiName = "Anthem"
    var layout = OutputLayout.audience
    var mediaBackgrounds: Bool?         // nil = yes; off for a keyed livestream output whose green must stay green
    var name: String?                   // the operator's name for it ("Projector", "Confidence", "ATEM")
    var alerts: Bool?                   // nil = alerts show on confidence screens only (they're for the people on stage)
    /// Proclaim's "output transparency colour": a stream/ATEM feed fills everything behind the words with this colour
    /// (green for a chroma key), while pictures and videos still go full screen. nil = an ordinary screen.
    var keyColor: RGBA?

    init(enabled: Bool = true, themeID: String = "azure", translationID: String? = nil, target: String = "window",
         format: OutputFormat = .hd60, ndiName: String = "Anthem") {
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
        ndiName = try c.decodeIfPresent(String.self, forKey: .ndiName) ?? "Anthem"
        layout = try c.decodeIfPresent(OutputLayout.self, forKey: .layout) ?? .audience
        mediaBackgrounds = try c.decodeIfPresent(Bool.self, forKey: .mediaBackgrounds)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        alerts = try c.decodeIfPresent(Bool.self, forKey: .alerts)
        keyColor = try c.decodeIfPresent(RGBA.self, forKey: .keyColor)
    }
    private enum Keys: String, CodingKey { case enabled, themeID, translationID, target, format, ndiName, layout, mediaBackgrounds, name, alerts, keyColor }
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

/// Decodes a value, or nil when it's missing or unreadable, without failing the container around it.
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ key: Key) -> T? { ((try? decodeIfPresent(Lenient<T>.self, forKey: key)) ?? nil)?.value }
    /// The readable elements of a list; one unreadable element (say an action from a newer version) drops only itself.
    func lenientArray<T: Decodable>(_ key: Key) -> [T]? { ((try? decodeIfPresent([Lenient<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) }
}
