import AppKit
import SwiftUI

/// Picks the largest font size at which `text` fits the box (the "Auto" size option).
enum TextFitter {
    static func fit(text: String, theme: Theme, width: Double, height: Double, maxSize: Double) -> Double {
        guard !text.isEmpty, width > 0, height > 0 else { return maxSize }
        var size = maxSize
        let minSize = 14.0
        while size > minSize {
            let font = theme.nsFont(theme.fontName, size: size, weight: theme.weight)
            let para = NSMutableParagraphStyle()
            para.lineSpacing = max(0, (theme.lineHeight - 1.2)) * size
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para, .kern: theme.letterSpacing]
            let rect = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                       options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
            if rect.height <= height { return size }
            size *= 0.94
        }
        return minSize
    }
}

/// The one view every output renders: projector windows, previews, NDI frames and PDF export.
/// Laid out at a fixed 1920×1080 design size; wrap in `ScaledCanvas` to fit a window.
struct OutputCanvas: View {
    static let size = CGSize(width: 1920, height: 1080)

    let content: LiveContent?
    let translation: Translation?
    let theme: Theme
    var animated = true
    var alert: String?
    var blackout = false

    var body: some View {
        ZStack {
            ThemeBackground(theme: theme)
            if let panel = theme.panel, content != nil, !isMedia, !isBlank {
                panelView(panel).transition(.opacity)
            }
            if let content {
                Group {
                    switch content {
                    case .verse(let ref): verseView(ref)
                    case .slide(let slide): slideView(slide)
                    }
                }
                .id(content.key)
                .transition(animated ? transition : .identity)
            }
            if let alert, !alert.isEmpty { alertBanner(alert) }
            // A lower-third (keyed) output blanks to its own backdrop so the switcher keeps keying; full-frame themes go black.
            if blackout { if theme.panel != nil { ThemeBackground(theme: theme) } else { Color.black } }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .animation(animated ? .easeInOut(duration: theme.transitionDuration) : nil, value: content?.key)
    }

    /// The bar behind a lower third: the theme's artwork, or the plain colour when it has none or the file can't be shown.
    @ViewBuilder
    private func panelView(_ panel: Box) -> some View {
        if let file = theme.panelFile, VideoBackgrounds.isVideo(AppPaths.backgroundURL(file)), VideoBackgrounds.shared.clip(file) != nil {
            if animated { VideoLayerView(file: file) }
            // shortcut: off-screen renders (NDI, phone) show one still of the video, or the plain bar until it has a frame; draw it in NDIOutput.pump if NDI needs it moving
            else if let still = VideoBackgrounds.shared.frame(file) { Image(decorative: still, scale: 1).resizable() }
            else { plainPanel(panel) }
        } else if let file = theme.panelFile, let image = BackgroundImages.image(file) {
            Image(nsImage: image).resizable()
        } else { plainPanel(panel) }
    }

    private func plainPanel(_ panel: Box) -> some View {
        RoundedRectangle(cornerRadius: theme.panelRadius)
            .fill(theme.panelColor.color)
            .frame(width: panel.w, height: panel.h)
            .position(x: panel.x + panel.w / 2, y: panel.y + panel.h / 2)
    }

    private var transition: AnyTransition {
        switch theme.transition {
        case .fade: return .opacity
        case .slide: return .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity)
        case .zoom: return .scale(scale: 0.92).combined(with: .opacity)
        case .cut: return .identity
        }
    }

    // MARK: Verse

    private func verseView(_ ref: VerseRef) -> some View {
        let verses = translation?.verses(for: ref) ?? []
        let multi = verses.count > 1
        let plain = verses.map { theme.showVerseNumbers && multi ? "\($0.number) \($0.text)" : $0.text }.joined(separator: " ")
        var label = translation?.label(ref) ?? ref.label
        if theme.showTranslation, let id = translation?.id { label += " (\(id))" }
        return textGroup(verses: verses, plain: plain, showNumbers: theme.showVerseNumbers, reference: label)
    }

    private func textGroup(verses: [(number: Int, text: String)], plain: String, showNumbers: Bool, reference: String) -> some View {
        let box = theme.box
        let refHeight = theme.refPosition == .hidden ? 0 : theme.refSize * 1.35 + theme.refGap
        let pad = theme.boxPad
        let size = theme.autoSize
            ? TextFitter.fit(text: theme.uppercase ? plain.uppercased() : plain, theme: theme,
                             width: box.w - 2 * pad, height: max(box.h - refHeight - 2 * pad, 40), maxSize: 150)
            : theme.fontSize
        let align: Alignment = {
            switch (theme.hAlign, theme.vAlign) {
            case (.leading, .top): .topLeading
            case (.center, .top): .top
            case (.trailing, .top): .topTrailing
            case (.leading, .middle): .leading
            case (.center, .middle): .center
            case (.trailing, .middle): .trailing
            case (.leading, .bottom): .bottomLeading
            case (.center, .bottom): .bottom
            case (.trailing, .bottom): .bottomTrailing
            }
        }()
        let textAlign: TextAlignment = theme.hAlign == .leading ? .leading : theme.hAlign == .trailing ? .trailing : .center
        let stackAlign: HorizontalAlignment = theme.hAlign == .leading ? .leading : theme.hAlign == .trailing ? .trailing : .center

        let refView = Text(theme.uppercase ? reference.uppercased() : reference)
            .font(theme.swiftUIFont(theme.refFontName, size: theme.refSize, weight: theme.refWeight))
            .foregroundStyle(theme.refColor.color)
            .multilineTextAlignment(textAlign)

        return VStack(alignment: stackAlign, spacing: theme.refGap) {
            if theme.refPosition == .above { refView }
            verseText(verses: verses, size: size, showNumbers: showNumbers && verses.count > 0, textAlign: textAlign)
            if theme.refPosition == .below { refView }
        }
        .shadow(color: theme.shadow ? .black.opacity(0.5) : .clear, radius: 8, x: 0, y: 3)
        .modifier(TextBoxBackground(theme: theme))
        .frame(width: box.w, height: box.h, alignment: align)
        .position(x: box.x + box.w / 2, y: box.y + box.h / 2)
    }

    private func verseText(verses: [(number: Int, text: String)], size: Double, showNumbers: Bool, textAlign: TextAlignment) -> some View {
        var text = Text("")
        for (i, v) in verses.enumerated() {
            let body = theme.uppercase ? v.text.uppercased() : v.text
            if showNumbers {
                text = text + Text("\(v.number)")
                    .font(theme.swiftUIFont(theme.fontName, size: size * 0.5, weight: theme.weight))
                    .baselineOffset(size * 0.45) + Text(" ")
            }
            text = text + Text(body + (i < verses.count - 1 ? " " : ""))
        }
        return text
            .font(theme.swiftUIFont(theme.fontName, size: size, weight: theme.weight))
            .foregroundStyle(theme.textColor.color)
            .lineSpacing(max(0, theme.lineHeight - 1.2) * size)
            .tracking(theme.letterSpacing)
            .multilineTextAlignment(textAlign)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Slides

    @ViewBuilder
    private func slideView(_ slide: Slide) -> some View {
        switch slide.kind {
        case .verse:
            if let ref = slide.ref { verseView(ref) } else { generic(title: slide.title, body: slide.body, titleScale: 0.8, bodyScale: 0.72) }
        case .title:
            generic(title: slide.title, body: slide.body, titleScale: 1.25, bodyScale: 0.5, bodyDim: true)
        case .lyric:
            generic(title: "", body: slide.body, titleScale: 0, bodyScale: 1.0)
        case .word:
            generic(title: slide.title, body: slide.body, titleScale: 1.0, bodyScale: 0.55)
        case .point, .text:
            generic(title: slide.title, body: slide.body, titleScale: 0.8, bodyScale: 0.72)
        case .media:
            mediaView(slide)
        case .countdown:
            // shortcut: NDI renders a still, so its countdown only moves when something else redraws; tick NDI if needed
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                generic(title: slide.title, body: ServicePlan.countdown(to: slide.until, now: ctx.date), titleScale: 0.45, bodyScale: 1.3)
            }
        }
    }

    /// A wordless song slide (Intro, Interlude): the lower-third bar would be an empty box, so it is left off.
    private var isBlank: Bool { if case .slide(let s)? = content { return s.kind == .lyric && s.body.isEmpty } else { return false } }

    private var isMedia: Bool { if case .slide(let s)? = content { return s.kind == .media } else { return false } }

    /// A picture or video, fitted on black. A keyed lower third shows nothing: media never goes into the switcher's key.
    /// Live windows play the shared video; thumbnails and previews show a still.
    @ViewBuilder
    private func mediaView(_ slide: Slide) -> some View {
        let keyed = theme.keyed == true || (theme.panel != nil && theme.fullMedia != true)
        if keyed, let key = slide.keyMedia, let image = BackgroundImages.image(key) {
            // Keyed feed: the slide's lower-third twin over the key colour, never the full-screen picture.
            Image(nsImage: image).resizable().scaledToFit()
        } else if theme.panel == nil || theme.fullMedia == true, let path = slide.media {
            ZStack {
                Color.black
                if VideoBackgrounds.isVideo(URL(fileURLWithPath: path)) {
                    if animated { MediaVideoView() } else { MediaThumb(url: URL(fileURLWithPath: path), fit: true, synchronous: true) }
                } else if let image = BackgroundImages.image(path) {
                    Image(nsImage: image).resizable().scaledToFit()
                }
            }
        }
    }

    private func generic(title: String, body: String, titleScale: Double, bodyScale: Double, bodyDim: Bool = false) -> some View {
        let box = theme.box
        let textAlign: TextAlignment = theme.hAlign == .leading ? .leading : theme.hAlign == .trailing ? .trailing : .center
        let stack: HorizontalAlignment = theme.hAlign == .leading ? .leading : theme.hAlign == .trailing ? .trailing : .center
        let bodyColor = bodyDim ? theme.refColor.color : theme.textColor.color
        let combined = (title.isEmpty ? "" : title + "\n") + body
        let pad = theme.boxPad
        let size = TextFitter.fit(text: combined, theme: theme, width: box.w - 2 * pad, height: box.h - 2 * pad, maxSize: theme.fontSize * 1.4)
        return VStack(alignment: stack, spacing: theme.refGap * 0.6) {
            if !title.isEmpty {
                Text(theme.uppercase ? title.uppercased() : title)
                    .font(theme.swiftUIFont(theme.fontName, size: size * titleScale, weight: .bold))
                    .foregroundStyle(theme.textColor.color)
            }
            if !body.isEmpty {
                Text(theme.uppercase ? body.uppercased() : body)
                    .font(theme.swiftUIFont(theme.fontName, size: size * bodyScale, weight: titleScale == 0 ? theme.weight : .regular))
                    .foregroundStyle(bodyColor)
                    .lineSpacing(max(0, theme.lineHeight - 1.2) * size)
            }
        }
        .multilineTextAlignment(textAlign)
        .shadow(color: theme.shadow ? .black.opacity(0.5) : .clear, radius: 8, x: 0, y: 3)
        .modifier(TextBoxBackground(theme: theme))
        .frame(width: box.w, height: box.h, alignment: theme.hAlign == .center ? .center : theme.hAlign == .leading ? .leading : .trailing)
        .position(x: box.x + box.w / 2, y: box.y + box.h / 2)
    }

    // MARK: Alerts

    private func alertBanner(_ text: String) -> some View {
        VStack {
            Text(text)
                .font(.system(size: 54, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 48).padding(.vertical, 22)
                .background(Color(red: 0.88, green: 0.18, blue: 0.14), in: RoundedRectangle(cornerRadius: 18))
                .padding(.top, 40)
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// The theme's coloured box right behind the words (not the whole text area), when it has one.
struct TextBoxBackground: ViewModifier {
    let theme: Theme
    func body(content: Content) -> some View {
        if let color = theme.textBox {
            content.padding(theme.boxPad).background(color.color, in: RoundedRectangle(cornerRadius: theme.textBoxRadius ?? 16))
        } else {
            content
        }
    }
}

struct ThemeBackground: View {
    let theme: Theme

    var body: some View {
        switch theme.background {
        case .transparent:
            Color.clear
        case .solid:
            theme.color1.color
        case .gradient:
            let a = theme.gradientAngle * .pi / 180
            LinearGradient(colors: [theme.color1.color, theme.color2.color],
                           startPoint: UnitPoint(x: 0.5 - 0.5 * sin(a), y: 0.5 + 0.5 * cos(a)),
                           endPoint: UnitPoint(x: 0.5 + 0.5 * sin(a), y: 0.5 - 0.5 * cos(a)))
        case .image:
            ZStack {
                theme.color1.color
                if let file = theme.imageFile, let image = BackgroundImages.image(file) {
                    Image(nsImage: image).resizable().scaledToFill()
                    Color.black.opacity(theme.imageDim)
                }
            }
        case .video:
            // Off-screen renders (NDI, PDF) can't show a player, so they get the colour; NDI adds the video itself.
            ZStack {
                theme.color1.color
                if let file = theme.videoFile {
                    VideoLayerView(file: file)
                    Color.black.opacity(theme.imageDim)
                }
            }
        }
    }
}

/// Picture backgrounds, decoded once at output size. Camera photos from the Media folder can be 20+ MP, and the
/// previews redraw on every keystroke, so decoding them on each draw would stutter the projector.
@MainActor
enum BackgroundImages {
    private static var cache: [String: NSImage] = [:]

    private static var loading: Set<String> = []

    static func image(_ file: String) -> NSImage? {
        if let hit = cache[file] { return hit }
        guard let cg = decode(AppPaths.backgroundURL(file)) else { return nil }
        return store(file, cg)
    }

    /// Decodes a picture off the main thread before it's needed (pointer over a Media tile, the next slide of a deck),
    /// so taking it live doesn't stall the projector, which shares the main thread.
    static func prefetch(_ file: String) {
        guard cache[file] == nil, !loading.contains(file), !VideoBackgrounds.isVideo(URL(fileURLWithPath: file)) else { return }
        loading.insert(file)
        let url = AppPaths.backgroundURL(file)
        Task.detached(priority: .userInitiated) {
            let cg = decode(url)
            await MainActor.run { loading.remove(file); if let cg, cache[file] == nil { _ = store(file, cg) } }
        }
    }

    private static func store(_ file: String, _ cg: CGImage) -> NSImage {
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        if cache.count > 24 { cache.removeAll() }   // shortcut: whole-cache flush, fine for a folder of backgrounds; revisit if galleries grow large
        cache[file] = image
        return image
    }

    nonisolated private static func decode(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1920,
                                     kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Scales the fixed-size canvas to whatever space it's given.
struct ScaledCanvas: View {
    let content: LiveContent?
    let translation: Translation?
    let theme: Theme
    var animated = true
    var alert: String?
    var blackout = false

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / OutputCanvas.size.width, geo.size.height / OutputCanvas.size.height)
            OutputCanvas(content: content, translation: translation, theme: theme, animated: animated, alert: alert, blackout: blackout)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: OutputCanvas.size.width * scale, height: OutputCanvas.size.height * scale, alignment: .topLeading)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(OutputCanvas.size, contentMode: .fit)
    }
}
