import SwiftUI

/// Voice commands and word studies are not things to put on air, so they pass by as a brief toast
/// instead of taking a Suggestions slot. The newest one wins and restarts the 3 s clock.
struct DetectionToast: View {
    @EnvironmentObject var state: AppState
    @State private var shown: Detection?
    @State private var hide: Task<Void, Never>?

    var body: some View {
        Group {
            if let d = shown {
                HStack(spacing: 10) {
                    Image(systemName: d.kind == .word ? "character.book.closed.fill" : "waveform").foregroundStyle(UI.dim)
                    Text(d.title).font(.callout.weight(.semibold))
                    if !d.subtitle.isEmpty { Text(d.subtitle).font(.caption).foregroundStyle(UI.dim).lineLimit(1) }
                    if d.kind == .word, let e = d.entry {
                        Button("Show") { state.showWord(e); shown = nil }.buttonStyle(PillButtonStyle()).controlSize(.small)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .modifier(ToastBackground())
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: shown?.id)
        .allowsHitTesting(shown != nil)
        // Several detections can land in one pass (a command plus a verse, or six word studies);
        // watch the newest command/word, not whatever happens to be at index 0.
        .onChange(of: state.detections.first(where: { $0.kind == .command || $0.kind == .word })?.id) { _, _ in
            guard let d = state.detections.first(where: { $0.kind == .command || $0.kind == .word }) else { return }
            shown = d
            hide?.cancel()
            hide = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled, shown?.id == d.id { shown = nil }
            }
        }
    }
}

/// Readable over any slide: Liquid Glass on macOS 26+, a material before (a 6% fill was near-transparent over the canvas).
private struct ToastBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule()).overlay(Capsule().stroke(UI.stroke))
        }
    }
}
