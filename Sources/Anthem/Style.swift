import SwiftUI

/// Semantic colours: every one of these follows the system appearance and the user's accent colour.
enum UI {
    static let bg = Color(nsColor: .windowBackgroundColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let raised = Color.primary.opacity(0.06)
    static let stroke = Color(nsColor: .separatorColor)
    /// Fixed blue rather than the system accent: on a Mac with a red accent, selection would look "on air".
    static let accent = Color.blue
    static let live = Color.red
    static let dim = Color.secondary
    static let selected = Color.primary.opacity(0.10)

    /// Our own row highlight: List selection uses the system accent, which is red on this church's Mac and reads as "on air".
    struct SelectedRow: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View {
            content.listRowBackground(RoundedRectangle(cornerRadius: 6).fill(on ? UI.accent.opacity(0.28) : .clear).padding(.horizontal, 6))
        }
    }

    /// "Verse 1" → "V1", "Chorus" → "C", "Pre-Chorus" → "PC", as on Proclaim's slide badges.
    static func sectionBadge(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return "•" }
        let words = name.split { $0 == " " || $0 == "-" }
        return words.map { w in w.allSatisfy(\.isNumber) ? String(w) : String(w.prefix(1)).uppercased() }.joined()
    }

    /// Song section colours, as on Proclaim's slide bars: verse blue, chorus green, pre-chorus orange, bridge purple.
    static func section(_ name: String?) -> Color {
        let n = name?.lowercased() ?? ""
        if n.contains("pre") { return .orange }
        if n.contains("chorus") { return .green }
        if n.contains("bridge") { return .purple }
        if n.contains("verse") { return .blue }
        return .gray
    }
}

struct Panel<Content: View, Trailing: View>: View {
    let title: String
    /// When set, the whole header folds the panel away (just the title bar is left).
    var collapsed: Binding<Bool>?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, collapsed: Binding<Bool>? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title; self.collapsed = collapsed; self.trailing = trailing(); self.content = content()
    }

    private var isCollapsed: Bool { collapsed?.wrappedValue ?? false }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if collapsed != nil {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(UI.dim)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                }
                Text(title).font(.headline)
                Spacer()
                if !isCollapsed { trailing }
            }
            .padding(.horizontal, 14).frame(height: 44)
            .contentShape(Rectangle())
            .onTapGesture { if let c = collapsed { withAnimation(.easeOut(duration: 0.15)) { c.wrappedValue.toggle() } } }
            .help(collapsed == nil ? "" : isCollapsed ? "Show \(title.lowercased())" : "Hide \(title.lowercased())")
            .accessibilityAddTraits(collapsed == nil ? [] : .isButton)
            if !isCollapsed {
                Divider().overlay(UI.stroke)
                content
            }
        }
        .background(UI.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
        .fixedSize(horizontal: false, vertical: isCollapsed)
    }
}

/// Capsules on macOS 26+ to sit with the system's Liquid Glass controls; the rounded rectangles of earlier systems before.
func controlShape(radius: CGFloat) -> AnyShape {
    if #available(macOS 26, *) { AnyShape(Capsule()) } else { AnyShape(RoundedRectangle(cornerRadius: radius)) }
}

struct PillButtonStyle: ButtonStyle {
    var fill: Color = UI.raised
    var foreground: Color = .primary
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(fill.opacity(configuration.isPressed ? 0.7 : 1), in: controlShape(radius: 9))
    }
}

struct IconButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(active ? UI.accent : .primary)
            .frame(width: 34, height: 34)
            .background(UI.raised.opacity(configuration.isPressed ? 0.6 : 1), in: controlShape(radius: 8))
    }
}

/// Segmented choice used across the settings screens.
struct SegmentedChoice<T: Hashable & Identifiable>: View where T: RawRepresentable, T.RawValue == String {
    let options: [T]
    @Binding var selection: T
    var body: some View {
        Picker("", selection: $selection) { ForEach(options) { Text($0.rawValue).tag($0) } }
            .pickerStyle(.segmented).labelsHidden()
    }
}

struct LevelMeter: View {
    let level: Float
    var bars = 16
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<bars, id: \.self) { i in
                let on = Float(i) / Float(bars) < level
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(on ? (i > bars * 3 / 4 ? UI.live : i > bars / 2 ? UI.accent : Color.green) : Color.primary.opacity(0.12))
                    .frame(width: 4, height: 16)
            }
        }
    }
}

/// A meter that follows the live mic level without making its parent redraw.
struct LiveLevelMeter: View {
    @ObservedObject var meter: AudioLevel
    var bars = 16
    var body: some View { LevelMeter(level: meter.value, bars: bars) }
}

struct SettingRow<Control: View>: View {
    let title: String
    var detail = ""
    /// How-to detail shown behind a "?" button rather than inline.
    var info: String? = nil
    @ViewBuilder var control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title).font(.body.weight(.semibold))
                    if let info { InfoButton(text: info) }
                }
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(UI.dim) }
            }
            Spacer(minLength: 20)
            control
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .overlay(alignment: .bottom) { Divider().overlay(UI.stroke) }
    }
}

/// A small "?" that shows how-to detail in a popover instead of a paragraph on the page.
struct InfoButton: View {
    let text: String
    var mono = false
    @State private var shown = false
    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "questionmark.circle") }
            .buttonStyle(.plain).foregroundStyle(UI.dim).accessibilityLabel("More Info")
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                Text(text).font(mono ? .callout.monospaced() : .callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(width: mono ? 460 : 320, alignment: .leading).padding(14)
            }
    }
}

struct ModalFrame<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.title2.weight(.semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.body.weight(.medium)) }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24).frame(height: 64)
            Divider().overlay(UI.stroke)
            content
        }
        .background(UI.panel)
    }
}

/// A panel without the title bar, for panels that put their own controls in the header.
struct PanelBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(UI.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
    }
}
