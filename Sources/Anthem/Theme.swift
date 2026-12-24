import AppKit
import SwiftUI

struct RGBA: Codable, Equatable {
    var r: Double, g: Double, b: Double, a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    static let white = RGBA(1, 1, 1)
    static let black = RGBA(0, 0, 0)
}

struct Box: Codable, Equatable {
    var x: Double, y: Double, w: Double, h: Double
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

struct Theme: Codable, Identifiable, Equatable {
    enum Background: String, Codable, CaseIterable, Identifiable {
        case solid = "Solid", gradient = "Gradient", image = "Image", video = "Video", transparent = "Transparent"
        var id: String { rawValue }
    }
    enum HAlign: String, Codable, CaseIterable { case leading, center, trailing }
    enum VAlign: String, Codable, CaseIterable { case top, middle, bottom }
    enum RefPosition: String, Codable, CaseIterable, Identifiable {
        case below = "Below verse", above = "Above verse", hidden = "Hidden"
        var id: String { rawValue }
    }
    enum Weight: String, Codable, CaseIterable, Identifiable {
        case regular = "Regular", medium = "Medium", semibold = "Semibold", bold = "Bold", heavy = "Heavy", black = "Black"
        var id: String { rawValue }
        var swiftUI: Font.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            case .heavy: .heavy
            case .black: .black
            }
        }
        var ns: NSFont.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            case .heavy: .heavy
            case .black: .black
            }
        }
    }
    enum Transition: String, Codable, CaseIterable, Identifiable {
        case fade = "Fade", slide = "Slide up", zoom = "Zoom", cut = "Cut"
        var id: String { rawValue }
    }

    var id = UUID().uuidString
    var name = "Custom"
    var builtIn = false

    // Background
    var background: Background = .solid
    var color1 = RGBA.black
    var color2 = RGBA(0.1, 0.1, 0.3)
    var gradientAngle = 160.0
    var imageFile: String?
    var videoFile: String?              // looping, muted (mp4/mov), in the Backgrounds folder
    var imageDim = 0.35                 // darkens an image or video so the text stays readable

    // Layout: the verse and its reference are one group inside `box` (design space 1920×1080).
    var box = Box(x: 91, y: 90, w: 1738, h: 900)
    var hAlign: HAlign = .center
    var vAlign: VAlign = .middle
    var refGap = 48.0

    // Scripture text
    var fontName = "New York"
    var weight: Weight = .medium
    var autoSize = true
    var fontSize = 84.0
    var lineHeight = 1.25
    var letterSpacing = 0.0
    var textColor = RGBA.white
    var uppercase = false
    var shadow = true
    var showVerseNumbers = true

    // Reference
    var refPosition: RefPosition = .below
    var refFontName = "SF Pro"
    var refWeight: Weight = .semibold
    var refSize = 40.0
    var refColor = RGBA(1, 1, 1, 0.7)
    var showTranslation = true

    // Optional panel behind the text (lower-thirds)
    var panel: Box?
    var panelColor = RGBA(0, 0, 0, 0.75)
    var panelRadius = 0.0
    /// Artwork shown instead of the plain panel: a full-frame picture or looping video, see-through around its bar.
    /// Named like `imageFile`. Optional so themes saved before it still load.
    var panelFile: String?

    // Optional coloured box hugging the words themselves (optionals so themes saved before it still load)
    var textBox: RGBA?                  // nil = no box
    var textBoxPadding: Double?         // design pixels around the words; nil = 32
    var textBoxRadius: Double?          // nil = 16
    var boxPad: Double { textBox == nil ? 0 : textBoxPadding ?? 32 }
    /// Set per output, never saved by the designer: a keyed stream output still shows pictures and videos full screen.
    var fullMedia: Bool?
    /// Set per output, never saved: this output feeds a keyer (Stream · Key), so a slide's lower-third twin wins.
    var keyed: Bool?

    var transition: Transition = .fade
    var transitionDuration = 0.4

    // MARK: Fonts (SwiftUI and AppKit versions stay in step so auto-fit measures what is drawn)

    func swiftUIFont(_ name: String, size: Double, weight: Weight) -> Font {
        switch name {
        case "New York": return .system(size: size, weight: weight.swiftUI, design: .serif)
        case "SF Pro": return .system(size: size, weight: weight.swiftUI)
        case "SF Rounded": return .system(size: size, weight: weight.swiftUI, design: .rounded)
        default: return .custom(name, size: size).weight(weight.swiftUI)
        }
    }

    func nsFont(_ name: String, size: Double, weight: Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight.ns)
        switch name {
        case "New York": return NSFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: size) ?? base
        case "SF Pro": return base
        case "SF Rounded": return NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
        default: return NSFont(name: name, size: size) ?? NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size) ?? base
        }
    }

    // MARK: Presets

    static func preset(_ id: String, _ name: String, _ edit: (inout Theme) -> Void) -> Theme {
        var t = Theme(); t.id = id; t.name = name; t.builtIn = true; edit(&t); return t
    }

    static let presets: [Theme] = [
        preset("azure", "Azure") {
            $0.background = .solid; $0.color1 = RGBA(0.06, 0.18, 0.74)
            $0.fontName = "SF Pro"; $0.weight = .bold; $0.box = Box(x: 91, y: 40, w: 1738, h: 720); $0.vAlign = .top
            $0.refSize = 64; $0.refWeight = .bold; $0.refColor = .white; $0.refGap = 40
        },
        preset("meadow", "Meadow") {
            $0.background = .solid; $0.color1 = RGBA(0.18, 0.40, 0.31)
            $0.fontName = "SF Pro"; $0.weight = .bold; $0.fontSize = 70; $0.autoSize = false; $0.refSize = 28
        },
        preset("lowerthird", "Lower Third") {
            $0.background = .transparent; $0.fontName = "SF Pro"; $0.weight = .bold; $0.uppercase = true
            $0.box = Box(x: 60, y: 840, w: 1800, h: 190); $0.vAlign = .middle; $0.hAlign = .leading
            $0.fontSize = 46; $0.autoSize = true; $0.refGap = 14; $0.refSize = 26; $0.refPosition = .above
            $0.panel = Box(x: 40, y: 830, w: 1840, h: 210); $0.panelColor = RGBA(0.95, 0.42, 0.17, 1); $0.panelRadius = 8
            $0.textColor = .white; $0.shadow = false; $0.transition = .slide; $0.showVerseNumbers = false
        },
        preset("greenkey", "Lower Third · Green Key") {
            // For an ATEM or vMix over HDMI: pure green behind the lower third, keyed out by the switcher.
            $0.background = .solid; $0.color1 = RGBA(0, 1, 0); $0.fontName = "SF Pro"; $0.weight = .bold; $0.uppercase = true
            $0.box = Box(x: 60, y: 840, w: 1800, h: 190); $0.vAlign = .middle; $0.hAlign = .leading
            $0.fontSize = 46; $0.autoSize = true; $0.refGap = 14; $0.refSize = 26; $0.refPosition = .above
            $0.panel = Box(x: 40, y: 830, w: 1840, h: 210); $0.panelColor = RGBA(0.95, 0.42, 0.17, 1); $0.panelRadius = 8
            $0.textColor = .white; $0.shadow = false; $0.transition = .cut; $0.showVerseNumbers = false   // no blended edges for the keyer
        },
        preset("blackkey", "Lower Third · Black Key") {
            // For an ATEM luma key over HDMI: pure black behind the lower third; the switcher keys the black out.
            $0.background = .solid; $0.color1 = RGBA(0, 0, 0); $0.fontName = "SF Pro"; $0.weight = .bold; $0.uppercase = true
            $0.box = Box(x: 60, y: 840, w: 1800, h: 190); $0.vAlign = .middle; $0.hAlign = .leading
            $0.fontSize = 46; $0.autoSize = true; $0.refGap = 14; $0.refSize = 26; $0.refPosition = .above
            $0.panel = Box(x: 40, y: 830, w: 1840, h: 210); $0.panelColor = RGBA(0.95, 0.42, 0.17, 1); $0.panelRadius = 8
            $0.textColor = .white; $0.shadow = false; $0.transition = .cut; $0.showVerseNumbers = false
        },
        preset("classic", "Classic Black") { _ in },
        preset("midnight", "Midnight") {
            $0.background = .gradient; $0.color1 = RGBA(0.04, 0.06, 0.18); $0.color2 = RGBA(0.16, 0.10, 0.34)
            $0.fontName = "SF Pro"
        },
        preset("sunrise", "Sunrise") {
            $0.background = .gradient; $0.color1 = RGBA(0.98, 0.55, 0.25); $0.color2 = RGBA(0.62, 0.15, 0.35)
            $0.fontName = "SF Pro"; $0.weight = .bold
        },
        preset("parchment", "Parchment") {
            $0.background = .solid; $0.color1 = RGBA(0.96, 0.92, 0.82); $0.textColor = RGBA(0.20, 0.13, 0.07)
            $0.refColor = RGBA(0.45, 0.30, 0.15); $0.shadow = false
        },
        preset("minimal", "Minimal White") {
            $0.background = .solid; $0.color1 = .white; $0.textColor = RGBA(0.1, 0.1, 0.1)
            $0.refColor = RGBA(0.4, 0.4, 0.4); $0.fontName = "SF Pro"; $0.shadow = false; $0.hAlign = .leading
        },
    ]
}

/// Built-in presets plus the user's own, persisted as JSON.
@MainActor
final class ThemeStore: ObservableObject {
    @Published var custom: [Theme] = []

    static var backgroundsDir: URL { AppPaths.backgroundsDir }
    private var file: URL { AppPaths.supportDir.appendingPathComponent("themes-v2.json") }

    var all: [Theme] { Theme.presets + custom }

    init() {
        custom = AppPaths.loadJSON([Theme].self, from: file) ?? []
    }

    func theme(_ id: String) -> Theme { all.first { $0.id == id } ?? Theme.presets[0] }

    func save(_ theme: Theme) {
        var t = theme; t.builtIn = false
        if let i = custom.firstIndex(where: { $0.id == t.id }) { custom[i] = t } else { custom.append(t) }
        persist()
    }

    @discardableResult
    func duplicate(_ theme: Theme, name: String? = nil) -> Theme {
        var t = theme; t.id = UUID().uuidString; t.name = name ?? theme.name + " copy"; t.builtIn = false
        custom.append(t); persist(); return t
    }

    func delete(_ id: String) { custom.removeAll { $0.id == id }; persist() }

    func importBackground(_ url: URL) -> String? {
        let name = UUID().uuidString + "." + url.pathExtension
        do { try FileManager.default.copyItem(at: url, to: Self.backgroundsDir.appendingPathComponent(name)); return name }
        catch { return nil }
    }

    func exportData(_ theme: Theme) -> Data? {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? enc.encode(theme)
    }

    @discardableResult
    func importTheme(_ data: Data) -> Theme? {
        guard var t = try? JSONDecoder().decode(Theme.self, from: data) else { return nil }
        t.id = UUID().uuidString; t.builtIn = false
        // An imported file may only name a file in the Backgrounds folder, never a path elsewhere on the Mac.
        func unsafe(_ f: String?) -> Bool { f.map { $0.contains("/") || $0.hasPrefix(".") } ?? false }
        if unsafe(t.imageFile) { t.imageFile = nil }
        if unsafe(t.videoFile) { t.videoFile = nil }
        if unsafe(t.panelFile) { t.panelFile = nil }
        custom.append(t); persist(); return t
    }

    func persist() {
        if let data = try? JSONEncoder().encode(custom) { try? data.write(to: file, options: .atomic) }
    }
}

enum AppPaths {
    /// The app's data folder. It used to be called "Euthus" (and before that "VerseCast"): the first time, the newest old
    /// one is copied across (and left alone, so a copy of the old version still finds its data).
    static let supportDir: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Anthem", isDirectory: true)
        if !fm.fileExists(atPath: dir.path),
           let old = ["Euthus", "VerseCast"].map({ base.appendingPathComponent($0, isDirectory: true) }).first(where: { fm.fileExists(atPath: $0.path) }) {
            do { try fm.copyItem(at: old, to: dir); Log.write("copied the old \(old.lastPathComponent) data folder to Anthem") }
            catch { Log.write("couldn't copy the old \(old.lastPathComponent) data folder: \(error.localizedDescription)") }
        }
        // The Telugu model's folder had the old name too.
        let model = dir.appendingPathComponent("Models/anthem-te"), oldModel = dir.appendingPathComponent("Models/euthus-te")
        if !fm.fileExists(atPath: model.path), fm.fileExists(atPath: oldModel.path) { try? fm.moveItem(at: oldModel, to: model) }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    /// Reads one of the app's JSON files. A file that exists but can't be read (damaged, or from a newer version) is
    /// renamed aside and kept, so the next save can't overwrite the operator's songs or themes.
    static func loadJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            Log.write("\(url.lastPathComponent) could not be read (\(error)); kept as \(aside.lastPathComponent)")
            return nil
        }
    }

    /// A theme background: a file name in the Backgrounds folder, or an absolute path picked from the Media folder.
    static func backgroundURL(_ file: String) -> URL { file.hasPrefix("/") ? URL(fileURLWithPath: file) : backgroundsDir.appendingPathComponent(file) }

    static var backgroundsDir: URL {
        let dir = supportDir.appendingPathComponent("Backgrounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
