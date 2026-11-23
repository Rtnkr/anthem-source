import SwiftUI

/// The stage screen, laid out like Proclaim's: title and timer along the top, what the audience sees in the middle
/// (the picture or video itself, or the words, with song chords in yellow over the syllable they fall on), and the
/// next line and the clock along the bottom. It ignores themes so it stays readable from the stage.
struct ConfidenceView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var media = MediaPlayer.shared
    let output: String
    /// A monitor inside Euthus (always current); the real stage screen holds its picture while in Preview.
    var monitor = false
    /// Theme Designer: show the current/next boxes with handles to move and resize them.
    var editBoxes = false

    private var style: StageStyle { state.settings.stage }
    private var shown: LiveContent? { monitor ? state.live : state.stageContent }
    /// Next-slide info only describes the current Program.
    private var current: Bool { monitor || state.outputsLive }
    /// Plain system type for fitting text; the fitter needs a Theme for its font metrics.
    private static let fit: Theme = { var t = Theme(); t.fontName = "SF Pro"; t.weight = .bold; t.lineHeight = 1.2; t.letterSpacing = 0; return t }()

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / 1920, geo.size.height / 1080)
            let pad = 40 * s
            let size = geo.size
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 14 * s) {
                    // The alert takes the title line at the top, above the words, so it never covers what is being read.
                    if let alert = state.alert(for: output), !alert.isEmpty {
                        Text(alert).font(.system(size: 40 * s, weight: .semibold)).foregroundStyle(.black)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .padding(.horizontal, 28 * s).padding(.vertical, 10 * s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 14 * s))
                    } else {
                        header(s)
                    }
                    Spacer(minLength: 0)
                    HStack { Spacer(); clock(s) }
                }
                .padding(pad)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                place(style.currentBox, size) {
                    current(s).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isMedia || style.centered ? .center : .leading)
                }
                if style.showNext && current {
                    place(style.nextBox, size) { upNext(s, height: style.nextBox.h * size.height).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
                }
                if editBoxes {
                    StageBoxHandle(box: $state.settings.stage.currentBox, label: "Current slide", size: size)
                    StageBoxHandle(box: $state.settings.stage.nextBox, label: "Next slide", size: size)
                }
            }
        }
        .background(style.background.color)
        .foregroundStyle(style.text.color)
    }

    private var translation: Translation? { state.outputTranslation(output) }
    private var liveSlide: Slide? { if case .slide(let s)? = shown { return s } else { return nil } }
    /// Pictures, videos and designed slides (announcements, welcome) are shown as the audience sees them.
    private var isMedia: Bool { liveSlide.map { $0.kind == .media || Self.isDesigned($0) } ?? false }
    static func isDesigned(_ s: Slide) -> Bool { [.title, .point, .text].contains(s.kind) && s.chords == nil }

    // MARK: Top: title · audience state · timer

    private func header(_ s: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 20 * s) {
            Text(style.showTitle ? title : " ").font(.system(size: 44 * s, weight: .bold)).foregroundStyle(style.title.color)
                .lineLimit(1).minimumScaleFactor(0.5)
            if !state.outputsLive || state.blackout || state.cleared {
                Text(!state.outputsLive ? "NOT LIVE" : state.blackout ? "AUDIENCE: BLANK" : "AUDIENCE: CLEARED")
                    .font(.system(size: 28 * s, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 14 * s).padding(.vertical, 5 * s)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 10 * s))
            }
            Spacer()
            if style.showTimer {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(timer(ctx.date)).font(.system(size: 64 * s, weight: .semibold).monospacedDigit())
                        .foregroundStyle(media.file != nil ? (media.remaining < 10 ? .red : style.text.color) : overTime(ctx.date) ? .red : style.text.color)
                }
            }
        }
    }

    /// A video counts down what's left; the sermon timer when it runs (a cue's countdown, then "+" over time);
    /// otherwise how long this item has been up.
    private func timer(_ now: Date) -> String {
        if media.file != nil { return "−" + VideoTransport.clock(media.remaining) }
        if let end = timerEnd { return now < end ? ServicePlan.countdown(to: end, now: now) : "+" + Self.elapsed(from: end, to: now) }
        if let start = state.timerStart { return Self.elapsed(from: start, to: now) }
        if liveSlide != nil { return Self.elapsed(from: state.itemStart, to: now) }
        return ""
    }

    private var timerEnd: Date? { state.timerLength.flatMap { len in state.timerStart?.addingTimeInterval(len) } }
    private func overTime(_ now: Date) -> Bool { timerEnd.map { now >= $0 } ?? false }

    /// "12:05" under an hour, "1:02:05" past it.
    static func elapsed(from start: Date, to now: Date) -> String {
        let t = max(0, Int(now.timeIntervalSince(start)))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    private var title: String {
        switch shown {
        case .verse(let r)?: return (translation?.label(r) ?? r.label) + (translation.map { "  ·  \($0.id)" } ?? "")
        case .slide(let sl)?: return sl.title + (sl.section.map { "  ·  \($0)" } ?? "")
        case nil: return " "
        }
    }

    // MARK: Middle: what the audience sees

    @ViewBuilder
    private func current(_ s: CGFloat) -> some View {
        if let slide = liveSlide, slide.kind == .media, let path = slide.media {
            if VideoBackgrounds.isVideo(URL(fileURLWithPath: path)) {
                MediaVideoView()
            } else if let image = BackgroundImages.image(path) {
                Image(nsImage: image).resizable().scaledToFit()
            }
        } else if let slide = liveSlide, Self.isDesigned(slide) {
            ScaledCanvas(content: .slide(slide), translation: translation, theme: state.outputTheme("main"), animated: false)
                .aspectRatio(16 / 9, contentMode: .fit)
        } else if let slide = liveSlide, slide.kind == .countdown {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(ServicePlan.countdown(to: slide.until, now: ctx.date)).font(.system(size: 260 * s, weight: .bold).monospacedDigit())
            }
        } else if let slide = liveSlide, let chords = slide.chords, chords.contains("[") {
            GeometryReader { box in
                let lines = chords.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                let size = ChordLineView.fitSize(lines, width: box.size.width, height: box.size.height, max: 150 * s * style.textScale)
                VStack(alignment: style.centered ? .center : .leading, spacing: size * 0.18) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        ChordLineView(line: line, size: size, chordColor: style.chords.color, chordScale: style.chordScale, style: style)
                    }
                }
                .frame(width: box.size.width, height: box.size.height, alignment: style.centered ? .center : .leading)
            }
        } else if let text = currentText {
            GeometryReader { box in
                let size = TextFitter.fit(text: text, theme: Self.fit, width: box.size.width, height: box.size.height * 0.94, maxSize: 170 * s * style.textScale)
                Text(text).font(style.font(size)).lineSpacing(size * 0.08).minimumScaleFactor(0.7)
                    .multilineTextAlignment(style.centered ? .center : .leading)
                    .frame(width: box.size.width, height: box.size.height, alignment: style.centered ? .center : .leading)
            }
        } else {
            Text(liveSlide != nil ? (liveSlide?.section ?? "") : "Nothing on screen")
                .font(.system(size: 64 * s, weight: .bold)).foregroundStyle(.white.opacity(0.35))
        }
    }

    private var currentText: String? {
        switch shown {
        case .verse(let r)?: return translation?.verses(for: r).map { r.end > r.start ? "\($0.number) \($0.text)" : $0.text }.joined(separator: " ")
        case .slide(let sl)?: return sl.body.isEmpty ? nil : sl.body
        case nil: return nil
        }
    }

    private func place<C: View>(_ box: StageStyle.Box, _ size: CGSize, @ViewBuilder _ content: () -> C) -> some View {
        let r = box.rect(in: size)
        return content().frame(width: r.width, height: r.height).clipped().offset(x: r.minX, y: r.minY)
    }

    // MARK: Bottom: clock

    @ViewBuilder
    private func clock(_ s: CGFloat) -> some View {
        if style.showClock {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(ctx.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 56 * s, weight: .semibold).monospacedDigit())
            }
        }
    }

    /// The next verse, or the whole next slide (every line, with its chords for a song).
    @ViewBuilder
    private func upNext(_ s: CGFloat, height: CGFloat) -> some View {
        let size = height / 5 * style.nextScale   // a bigger box, bigger words (two chord lines fit at 1×)
        switch shown {
        case .verse(let r)?:
            if let tr = translation, let n = tr.step(r, by: 1) {
                Text(tr.label(n) + "  " + tr.text(for: n)).font(style.font(size, .regular)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
            }
        case .slide?:
            let i = state.activeSlideIndex + 1
            if state.activeSlides.indices.contains(i) {
                let n = state.activeSlides[i]
                let lines = (n.chords ?? "").components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if lines.contains(where: { $0.contains("[") }) {
                    VStack(alignment: .leading, spacing: 2 * s) {
                        ForEach(Array(lines.prefix(3).enumerated()), id: \.offset) { _, line in
                            ChordLineView(line: line, size: size, chordColor: style.chords.color, chordScale: style.chordScale, style: style)
                        }
                    }
                    .opacity(0.75).minimumScaleFactor(0.5)
                } else {
                    Text(n.kind == .media || Self.isDesigned(n) ? "Next: \(n.body.isEmpty ? n.title : n.title + " · " + n.body)" : (n.body.isEmpty ? n.section ?? n.title : n.body))
                        .font(style.font(size, .regular)).foregroundStyle(.white.opacity(0.55)).lineLimit(3)
                }
            }
        case nil: EmptyView()
        }
    }
}

/// One ChordPro line with each chord sitting over the syllable it is written before, in an ordinary proportional font.
struct ChordLineView: View {
    let line: String
    let size: CGFloat
    var chordColor: Color = .yellow
    var chordScale = 0.8
    var style = StageStyle()

    /// "[A]Lord, I [D]come" → [("A", "Lord, I "), ("D", "come")]; text before the first chord has no chord.
    static func segments(_ line: String) -> [(chord: String, text: String)] {
        var out: [(String, String)] = [], chord = "", text = ""
        var i = line.startIndex
        while i < line.endIndex {
            if line[i] == "[", let close = line[i...].firstIndex(of: "]") {
                if !chord.isEmpty || !text.isEmpty { out.append((chord, text)) }
                chord = String(line[line.index(after: i)..<close]); text = ""
                i = line.index(after: close)
            } else { text.append(line[i]); i = line.index(after: i) }
        }
        if !chord.isEmpty || !text.isEmpty { out.append((chord, text)) }
        return out
    }

    /// The largest size at which every line (and its chord row) fits; bold type averages about 0.56 em a character.
    static func fitSize(_ lines: [String], width: CGFloat, height: CGFloat, max: CGFloat) -> CGFloat {
        let widest = lines.map { l in segments(l).reduce(0) { $0 + Swift.max($1.text.count, $1.chord.count + 1) } }.max() ?? 1
        let rows = lines.reduce(0.0) { $0 + ($1.contains("[") ? 2.0 : 1.2) } + Double(lines.count) * 0.18
        return Swift.min(width / (0.56 * CGFloat(Swift.max(widest, 1))), height / rows, max)
    }

    var body: some View {
        let segs = Self.segments(line)
        let hasChords = segs.contains { !$0.chord.isEmpty }
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
                VStack(alignment: .leading, spacing: 0) {
                    if hasChords {
                        Text(seg.chord.isEmpty ? " " : seg.chord + " ").font(style.font(size * chordScale, .heavy)).foregroundStyle(chordColor)
                    }
                    Text(seg.text.isEmpty ? " " : seg.text).font(style.font(size))
                }
            }
        }
        .lineLimit(1).fixedSize()
    }
}

/// A dashed box in the stage designer: drag it to move, drag the corner square to resize.
struct StageBoxHandle: View {
    @Binding var box: StageStyle.Box
    let label: String
    let size: CGSize
    @State private var start: StageStyle.Box?

    var body: some View {
        let r = box.rect(in: size)
        Rectangle()
            .strokeBorder(UI.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
            .background(UI.accent.opacity(0.08))
            .overlay(alignment: .topLeading) {
                Text(label).font(.caption.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(UI.accent)
            }
            .contentShape(Rectangle())
            .gesture(drag { b, t in StageStyle.Box(x: b.x + t.width, y: b.y + t.height, w: b.w, h: b.h) })
            .overlay(alignment: .bottomTrailing) {
                Rectangle().fill(UI.accent).frame(width: 16, height: 16)
                    .gesture(drag { b, t in StageStyle.Box(x: b.x, y: b.y, w: b.w + t.width, h: b.h + t.height) })
                    .help("Drag to resize")
            }
            .frame(width: r.width, height: r.height)
            .offset(x: r.minX, y: r.minY)
            .help("Drag to move")
    }

    /// `change` gets the box at the start of the drag and the drag distance as fractions of the screen.
    private func drag(_ change: @escaping (StageStyle.Box, CGSize) -> StageStyle.Box) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { g in
                let b = start ?? box
                start = b
                box = change(b, CGSize(width: g.translation.width / size.width, height: g.translation.height / size.height)).clamped()
            }
            .onEnded { _ in start = nil }
    }
}
