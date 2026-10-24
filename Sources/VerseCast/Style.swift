import SwiftUI

enum UI {
    static let bg = Color(red: 0.055, green: 0.055, blue: 0.058)
    static let panel = Color(red: 0.082, green: 0.082, blue: 0.086)
    static let raised = Color(red: 0.125, green: 0.125, blue: 0.13)
    static let stroke = Color.white.opacity(0.07)
    static let accent = Color(red: 0.94, green: 0.40, blue: 0.16)
    static let live = Color(red: 0.93, green: 0.25, blue: 0.25)
    static let dim = Color.white.opacity(0.55)
}

struct Panel<Content: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title; self.trailing = trailing(); self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                Spacer()
                trailing
            }
            .padding(.horizontal, 14).frame(height: 44)
            Divider().overlay(UI.stroke)
            content
        }
        .background(UI.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(UI.stroke))
    }
}

struct PillButtonStyle: ButtonStyle {
    var fill: Color = UI.raised
    var foreground: Color = .white
    var outline: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(fill.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 9))
            .overlay { if let outline { RoundedRectangle(cornerRadius: 9).stroke(outline, lineWidth: 1.5) } }
    }
}

struct IconButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(active ? UI.accent : .white)
            .frame(width: 34, height: 34)
            .background(UI.raised.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct TopIcon: View {
    let symbol: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 15))
                Text(label).font(.system(size: 10, weight: .medium))
            }
            .frame(width: 62, height: 50)
            .background(UI.raised, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }
}

/// Segmented orange/gray toggle used across the settings screens.
struct SegmentedChoice<T: Hashable & Identifiable>: View where T: RawRepresentable, T.RawValue == String {
    let options: [T]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { o in
                Button(o.rawValue) { selection = o }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(selection == o ? UI.accent : .clear, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(4).background(UI.raised, in: RoundedRectangle(cornerRadius: 10))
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
                    .fill(on ? (i > bars * 3 / 4 ? UI.live : i > bars / 2 ? UI.accent : Color.green) : Color.white.opacity(0.12))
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
    let detail: String
    @ViewBuilder var control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 13)).foregroundStyle(UI.dim)
            }
            Spacer(minLength: 20)
            control
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .overlay(alignment: .bottom) { Divider().overlay(UI.stroke) }
    }
}

struct ModalFrame<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 20, weight: .semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 15, weight: .medium)) }.buttonStyle(.plain)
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
