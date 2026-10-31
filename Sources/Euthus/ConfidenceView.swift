import SwiftUI

/// The stage screen: what the audience sees, large and plain, with the next verse and a clock.
/// It deliberately ignores themes so it stays readable from the pulpit whatever the projector looks like.
struct ConfidenceView: View {
    @EnvironmentObject var state: AppState
    let output: String

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / 1920, geo.size.height / 1080)
            VStack(alignment: .leading, spacing: 28 * s) {
                header(s)
                content(s).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if let alert = state.alert, !alert.isEmpty {
                    Text(alert).font(.system(size: 40 * s, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 28 * s).padding(.vertical, 16 * s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.yellow, in: RoundedRectangle(cornerRadius: 14 * s))
                }
            }
            .padding(60 * s)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(Color.black)
        .foregroundStyle(.white)
    }

    private var translation: Translation? { state.outputTranslation(output) }

    private func header(_ s: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24 * s) {
            Text(title).font(.system(size: 56 * s, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.8, blue: 0.3))
                .lineLimit(1).minimumScaleFactor(0.5)
            if !state.outputsLive || state.blackout {
                Text(state.blackout ? "AUDIENCE: BLACK" : "NOT LIVE")
                    .font(.system(size: 30 * s, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 16 * s).padding(.vertical, 6 * s)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 10 * s))
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if let start = state.timerStart {
                    Text(Self.elapsed(from: start, to: ctx.date))
                        .font(.system(size: 56 * s, weight: .semibold).monospacedDigit()).foregroundStyle(Color(red: 0.45, green: 0.9, blue: 0.5))
                        .padding(.trailing, 24 * s)
                }
                Text(ctx.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 56 * s, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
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
        case .slide(let sl)?: return sl.title
        case nil: return "—"
        }
    }

    @ViewBuilder private func content(_ s: CGFloat) -> some View {
        switch state.live {
        case .verse(let r)?:
            let text = translation?.verses(for: r).map { r.end > r.start ? "\($0.number) \($0.text)" : $0.text }.joined(separator: " ") ?? ""
            VStack(alignment: .leading, spacing: 36 * s) {
                Text(text).font(.system(size: 72 * s, weight: .medium)).lineSpacing(10 * s)
                    .minimumScaleFactor(0.35).frame(maxHeight: .infinity, alignment: .topLeading)
                if let tr = translation, let next = tr.step(r, by: 1) {
                    VStack(alignment: .leading, spacing: 8 * s) {
                        Text("NEXT  ·  " + tr.label(next)).font(.system(size: 28 * s, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                        Text(tr.text(for: next)).font(.system(size: 36 * s)).foregroundStyle(.white.opacity(0.5))
                            .lineLimit(3).minimumScaleFactor(0.6)
                    }
                    .frame(maxHeight: 260 * s, alignment: .topLeading)
                }
            }
        case .slide(let sl)?:
            Text(sl.body).font(.system(size: 64 * s, weight: .medium)).minimumScaleFactor(0.35)
        case nil:
            Text("Nothing on screen").font(.system(size: 48 * s)).foregroundStyle(.white.opacity(0.35))
        }
    }
}
