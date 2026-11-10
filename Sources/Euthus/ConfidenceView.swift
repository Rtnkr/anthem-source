import SwiftUI

/// The stage screen: what the audience sees, as large as the screen allows, with the next verse, a timer and the clock.
/// It deliberately ignores themes so it stays readable from the pulpit whatever the projector looks like.
struct ConfidenceView: View {
    @EnvironmentObject var state: AppState
    let output: String

    /// Plain system type for fitting text; the fitter needs a Theme for its font metrics.
    private static let fit: Theme = { var t = Theme(); t.fontName = "SF Pro"; t.weight = .medium; t.lineHeight = 1.32; t.letterSpacing = 0; return t }()   // lineHeight matches the 0.12·size line spacing below

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / 1920, geo.size.height / 1080)
            let pad = 56 * s
            VStack(alignment: .leading, spacing: 20 * s) {
                header(s)
                current(s, width: geo.size.width - 2 * pad)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                next(s, width: geo.size.width - 2 * pad)
                if let alert = state.alert, !alert.isEmpty {
                    Text(alert).font(.system(size: 40 * s, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 28 * s).padding(.vertical, 16 * s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.yellow, in: RoundedRectangle(cornerRadius: 14 * s))
                }
            }
            .padding(pad)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(Color.black)
        .foregroundStyle(.white)
    }

    private var translation: Translation? { state.outputTranslation(output) }

    // MARK: Header: reference, state, timer, clock

    private func header(_ s: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24 * s) {
            Text(title).font(.system(size: 60 * s, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.8, blue: 0.3))
                .lineLimit(1).minimumScaleFactor(0.5)
            if !state.outputsLive || state.blackout || state.cleared {
                Text(!state.outputsLive ? "NOT LIVE" : state.blackout ? "AUDIENCE: BLANK" : "AUDIENCE: CLEARED")
                    .font(.system(size: 30 * s, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 16 * s).padding(.vertical, 6 * s)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 10 * s))
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if let start = state.timerStart {
                    Text(Self.elapsed(from: start, to: ctx.date))
                        .font(.system(size: 60 * s, weight: .semibold).monospacedDigit()).foregroundStyle(Color(red: 0.45, green: 0.9, blue: 0.5))
                        .padding(.trailing, 24 * s)
                }
                Text(ctx.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 60 * s, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    /// "12:05" under an hour, "1:02:05" past it.
    static func elapsed(from start: Date, to now: Date) -> String {
        let t = max(0, Int(now.timeIntervalSince(start)))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
    }

    private var title: String {
        switch state.live {
        case .verse(let r)?: return (translation?.label(r) ?? r.label) + (translation.map { "  ·  \($0.id)" } ?? "")
        case .slide(let sl)?: return sl.title + (sl.section.map { "  ·  \($0)" } ?? "")
        case nil: return "—"
        }
    }

    /// Chord rows over lyric rows, when the live slide is a song with chords.
    private var chordChart: [(chords: String, lyric: String)]? {
        guard case .slide(let sl)? = state.live, let cp = sl.chords, cp.contains("[") else { return nil }
        return cp.components(separatedBy: "\n").map(ChordPro.chordRows).filter { !$0.lyric.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // MARK: Current: fills whatever height is left

    private var currentText: String? {
        switch state.live {
        case .verse(let r)?: return translation?.verses(for: r).map { r.end > r.start ? "\($0.number) \($0.text)" : $0.text }.joined(separator: " ")
        case .slide(let sl)?: return sl.body.isEmpty ? sl.title : sl.body
        case nil: return nil
        }
    }

    private func current(_ s: CGFloat, width: CGFloat) -> some View {
        GeometryReader { box in
            if let chart = chordChart {
                // Menlo is fixed-width (0.6 em a letter): the longest row must fit across, and every row down.
                let longest = chart.flatMap { [$0.chords.count, $0.lyric.count] }.max() ?? 1
                let rows = chart.reduce(0.0) { $0 + ($1.chords.isEmpty ? 1.2 : 2.4) } + Double(chart.count) * 0.25
                let size = min(box.size.width / (0.61 * Double(max(longest, 1))), box.size.height * 0.94 / rows, 120 * s)
                VStack(alignment: .leading, spacing: size * 0.25) {
                    ForEach(Array(chart.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 0) {
                            if !row.chords.isEmpty {
                                Text(row.chords).font(.custom("Menlo-Bold", size: size)).foregroundStyle(Color(red: 1, green: 0.8, blue: 0.3))
                            }
                            Text(row.lyric).font(.custom("Menlo", size: size))
                        }
                        .lineLimit(1).fixedSize()
                    }
                }
                .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
            } else if let text = currentText {
                let size = TextFitter.fit(text: text, theme: Self.fit, width: box.size.width, height: box.size.height * 0.94, maxSize: 190 * s)
                Text(text).font(.system(size: size, weight: .medium)).lineSpacing(size * 0.12).minimumScaleFactor(0.7)
                    .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
            } else {
                Text("Nothing on screen").font(.system(size: 64 * s)).foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    // MARK: Next: a quarter of the screen, as big as it fits

    /// The next verse, or the next slide of what's being presented.
    private var upNext: (label: String, text: String)? {
        switch state.live {
        case .verse(let r)?:
            guard let tr = translation, let n = tr.step(r, by: 1) else { return nil }
            return (tr.label(n), tr.text(for: n))
        case .slide?:
            let i = state.activeSlideIndex + 1
            guard state.activeSlides.indices.contains(i) else { return nil }
            let n = state.activeSlides[i]
            return (n.section ?? n.title, n.body.isEmpty ? n.title : n.body)
        case nil: return nil
        }
    }

    @ViewBuilder private func next(_ s: CGFloat, width: CGFloat) -> some View {
        if let (label, text) = upNext {
            let boxH = 250 * s
            VStack(alignment: .leading, spacing: 10 * s) {
                HStack(spacing: 14 * s) {
                    Text("NEXT").font(.system(size: 26 * s, weight: .heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 12 * s).padding(.vertical, 3 * s)
                        .background(Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 6 * s))
                    Text(label).font(.system(size: 30 * s, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                }
                let size = TextFitter.fit(text: text, theme: Self.fit, width: width, height: (boxH - 56 * s) * 0.94, maxSize: 72 * s)
                Text(text).font(.system(size: size, weight: .regular)).lineSpacing(size * 0.12).minimumScaleFactor(0.7).foregroundStyle(.white.opacity(0.6))
                    .frame(width: width, height: boxH - 56 * s, alignment: .topLeading)
            }
            .frame(height: boxH, alignment: .topLeading)
            .padding(.top, 16 * s)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.15)).frame(height: 2 * s) }
        }
    }
}
