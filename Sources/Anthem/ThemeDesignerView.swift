import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ThemeDesignerView: View {
    @State private var stageMode = false
    @EnvironmentObject var state: AppState

    @State private var selectedID = ""
    @State private var draft = Theme.presets[0]
    @State private var past: [Theme] = []
    @State private var future: [Theme] = []
    @State private var search = ""
    @State private var lockAspect = true
    @State private var sample = 0
    @State private var savedFlash = false
    @State private var dragStart: Box?

    private static let fonts: [String] = ["New York", "SF Pro", "SF Rounded"] + NSFontManager.shared.availableFontFamilies

    private var sampleContent: LiveContent {
        switch sample {
        case 0: return .verse(VerseRef(book: 1, chapter: 1, start: 1))
        case 1: return .verse(VerseRef(book: 19, chapter: 23, start: 1, end: 3))
        default: return .slide(Slide(kind: .point, title: "Point 1", body: "God's love is not earned — it is given."))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Theme Designer").font(.title3.weight(.semibold))
                Picker("", selection: $stageMode) { Text("Audience Themes").tag(false); Text("Stage Screen").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.leading, 16)
                Spacer()
                if !stageMode {
                    Button(savedFlash ? "Saved" : "Save Changes") { state.themes.save(draft); flash() }
                        .buttonStyle(.borderedProminent).keyboardShortcut("s")
                }
            }
            .padding(.horizontal, 20).frame(height: 62)
            Divider().overlay(UI.stroke)
            if stageMode {
                StageDesigner()
            } else {
                HStack(spacing: 0) {
                    library.frame(width: 330)
                    Divider().overlay(UI.stroke)
                    canvasArea
                    Divider().overlay(UI.stroke)
                    inspector.frame(width: 340)
                }
            }
        }
        .onAppear {
            selectedID = state.outputConfig("main").themeID
            draft = state.themes.theme(selectedID)
        }
    }

    // MARK: Editing helpers

    private func flash() { savedFlash = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { savedFlash = false } }

    /// Applies an edit. Built-in themes are duplicated first so presets stay intact.
    private func edit(_ change: (inout Theme) -> Void) {
        if draft.builtIn { draft = state.themes.duplicate(draft); selectedID = draft.id }
        past.append(draft); if past.count > 80 { past.removeFirst() }
        future = []
        change(&draft)
        state.themes.save(draft)
    }

    private func bind<T>(_ kp: WritableKeyPath<Theme, T>) -> Binding<T> {
        Binding(get: { draft[keyPath: kp] }, set: { v in edit { $0[keyPath: kp] = v } })
    }

    private func bindColor(_ kp: WritableKeyPath<Theme, RGBA>) -> Binding<Color> {
        Binding(get: { draft[keyPath: kp].color }, set: { v in edit { $0[keyPath: kp] = RGBA(v) } })
    }

    private func undo() { guard let p = past.popLast() else { return }; future.append(draft); draft = p; state.themes.save(p) }
    private func redo() { guard let n = future.popLast() else { return }; past.append(draft); draft = n; state.themes.save(n) }

    private func select(_ t: Theme) { selectedID = t.id; draft = t; past = []; future = [] }

    // MARK: Library

    private var library: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { select(state.themes.duplicate(Theme.presets[3], name: "New theme")) } label: { Label("New", systemImage: "plus").lineLimit(1).fixedSize() }.buttonStyle(PillButtonStyle())
                Button { importTheme() } label: { Label("Import", systemImage: "square.and.arrow.down").lineLimit(1).fixedSize() }.buttonStyle(PillButtonStyle())
                Button { exportTheme() } label: { Label("Export", systemImage: "square.and.arrow.up").lineLimit(1).fixedSize() }.buttonStyle(PillButtonStyle())
            }
            let themes = state.themes.all.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            Text("ALL THEMES (\(state.themes.all.count))").font(.callout.weight(.semibold)).foregroundStyle(UI.dim)
            HStack { Image(systemName: "magnifyingglass").foregroundStyle(UI.dim); TextField("Search themes", text: $search).textFieldStyle(.plain) }
                .padding(10).background(UI.panel, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(UI.stroke))
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(themes) { t in
                        VStack(spacing: 0) {
                            ScaledCanvas(content: .verse(VerseRef(book: 1, chapter: 1, start: 1)), translation: state.translation, theme: t, animated: false)
                                .background(checker)
                            HStack {
                                Text(t.name).font(.body.weight(.semibold)).lineLimit(1)
                                ForEach(Array(AppState.outputIDs.enumerated()), id: \.offset) { n, id in
                                    if state.outputConfig(id).themeID == t.id, id == "main" || state.outputConfig(id).enabled { badge("Output \(n + 1)") }
                                }
                                Spacer()
                                Menu {
                                    ForEach(Array(AppState.outputIDs.enumerated()), id: \.offset) { n, id in
                                        Button("Use for Output \(n + 1)") { var c = state.outputConfig(id); c.themeID = t.id; state.outputs[id] = c }
                                    }
                                    Button("Duplicate") { select(state.themes.duplicate(t)) }
                                    if !t.builtIn { Button("Delete", role: .destructive) { state.themes.delete(t.id); if selectedID == t.id { select(Theme.presets[0]) } } }
                                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 24)
                            }
                            .padding(.horizontal, 10).frame(height: 38).background(Color.black)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selectedID == t.id ? UI.accent : UI.stroke, lineWidth: selectedID == t.id ? 2 : 1))
                        .onTapGesture { select(t) }
                    }
                }
            }
        }
        .padding(16)
    }

    private func badge(_ s: String) -> some View {
        Text(s).font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(UI.accent.opacity(0.25), in: Capsule())
    }

    private var checker: some View {
        Canvas { ctx, size in
            let s: CGFloat = 12
            for r in 0..<Int(size.height / s) + 1 { for c in 0..<Int(size.width / s) + 1 where (r + c) % 2 == 0 {
                ctx.fill(Path(CGRect(x: CGFloat(c) * s, y: CGFloat(r) * s, width: s, height: s)), with: .color(.white.opacity(0.07)))
            } }
        }
    }

    // MARK: Canvas

    private var canvasArea: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(IconButtonStyle()).disabled(past.isEmpty)
                Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }.buttonStyle(IconButtonStyle()).disabled(future.isEmpty)
                Divider().frame(height: 22)
                Button { edit { $0.panel = $0.panel == nil ? Box(x: 40, y: 780, w: 1840, h: 260) : nil } } label: { Image(systemName: "rectangle.bottomthird.inset.filled") }
                    .buttonStyle(IconButtonStyle(active: draft.panel != nil)).help("Lower-Third Bar")
                Button { edit { $0.box = Box(x: 91, y: 90, w: 1738, h: 900) } } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(IconButtonStyle()).help("Reset Text Box")
                Divider().frame(height: 22)
                Picker("", selection: $sample) { Text("Verse").tag(0); Text("Range").tag(1); Text("Slide").tag(2) }
                    .pickerStyle(.segmented).frame(width: 190).labelsHidden()
            }
            .padding(.horizontal, 14).padding(.vertical, 8).background(UI.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(UI.stroke))

            GeometryReader { geo in
                let scale = min(geo.size.width / OutputCanvas.size.width, geo.size.height / OutputCanvas.size.height)
                let w = OutputCanvas.size.width * scale, h = OutputCanvas.size.height * scale
                ZStack(alignment: .topLeading) {
                    checker.frame(width: w, height: h)
                    OutputCanvas(content: sampleContent, translation: state.translation, theme: draft, animated: false)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: w, height: h, alignment: .topLeading)
                    boxOverlay(scale: scale)
                }
                .frame(width: w, height: h)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func boxOverlay(scale: CGFloat) -> some View {
        let b = draft.box
        return ZStack(alignment: .topLeading) {
            Rectangle().stroke(UI.accent.opacity(0.9), lineWidth: 1.5)
                .background(Color.white.opacity(0.001))
                .frame(width: b.w * scale, height: b.h * scale)
                .position(x: (b.x + b.w / 2) * scale, y: (b.y + b.h / 2) * scale)
                .gesture(DragGesture()
                    .onChanged { v in
                        if dragStart == nil { dragStart = draft.box; pushUndo() }
                        guard let s = dragStart else { return }
                        draft.box.x = (s.x + v.translation.width / scale).rounded()
                        draft.box.y = (s.y + v.translation.height / scale).rounded()
                    }
                    .onEnded { _ in dragStart = nil; state.themes.save(draft) })
            ForEach(0..<4, id: \.self) { corner in handle(corner, scale: scale) }
        }
    }

    private func pushUndo() {
        if draft.builtIn { draft = state.themes.duplicate(draft); selectedID = draft.id }
        past.append(draft); future = []
    }

    private func handle(_ corner: Int, scale: CGFloat) -> some View {
        let b = draft.box
        let px = (corner % 2 == 0 ? b.x : b.x + b.w) * scale
        let py = (corner < 2 ? b.y : b.y + b.h) * scale
        return Circle().fill(.white).overlay(Circle().stroke(UI.accent, lineWidth: 2)).frame(width: 12, height: 12)
            .position(x: px, y: py)
            .gesture(DragGesture()
                .onChanged { v in
                    if dragStart == nil { dragStart = draft.box; pushUndo() }
                    guard let s = dragStart else { return }
                    var dx = v.translation.width / scale, dy = v.translation.height / scale
                    let left = corner % 2 == 0, top = corner < 2
                    var nw = s.w + (left ? -dx : dx), nh = s.h + (top ? -dy : dy)
                    if lockAspect { let ratio = s.w / max(s.h, 1); nh = nw / ratio; dy = top ? s.h - nh : nh - s.h; dx = left ? s.w - nw : nw - s.w }
                    nw = max(120, nw); nh = max(60, nh)
                    draft.box.w = nw.rounded(); draft.box.h = nh.rounded()
                    draft.box.x = (left ? s.x + s.w - nw : s.x).rounded()
                    draft.box.y = (top ? s.y + s.h - nh : s.y).rounded()
                }
                .onEnded { _ in dragStart = nil; state.themes.save(draft) })
    }

    // MARK: Inspector

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack { TextField("Theme name", text: bind(\.name)).textFieldStyle(.plain).font(.title3.weight(.semibold)); Image(systemName: "pencil").foregroundStyle(UI.dim) }
                section("Layout") {
                    label("Alignment")
                    HStack(spacing: 14) {
                        iconGroup([("text.alignleft", Theme.HAlign.leading), ("text.aligncenter", .center), ("text.alignright", .trailing)], bind(\.hAlign))
                        iconGroup([("align.vertical.top", Theme.VAlign.top), ("align.vertical.center", .middle), ("align.vertical.bottom", .bottom)], bind(\.vAlign))
                    }
                    label("Position")
                    HStack { num("X", box(\.x)); num("Y", box(\.y)) }
                    label("Dimension")
                    HStack { num("W", box(\.w)); num("H", box(\.h)) }
                    label("Reference gap")
                    numField(bind(\.refGap))
                    Toggle("Lock aspect ratio", isOn: $lockAspect).toggleStyle(.checkbox)
                }
                section("Scripture") {
                    label("Font")
                    Picker("", selection: bind(\.fontName)) { ForEach(Self.fonts, id: \.self) { Text($0).tag($0) } }.labelsHidden()
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading) { label("Weight"); Picker("", selection: bind(\.weight)) { ForEach(Theme.Weight.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden() }
                        VStack(alignment: .leading) {
                            label("Size")
                            Picker("", selection: Binding(get: { draft.autoSize ? "Auto" : "Custom" }, set: { v in edit { $0.autoSize = v == "Auto" } })) { Text("Auto").tag("Auto"); Text("Custom").tag("Custom") }.labelsHidden()
                        }
                    }
                    if !draft.autoSize { numField(bind(\.fontSize)) }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading) { label("Line height"); numField(bind(\.lineHeight), step: 0.05) }
                        VStack(alignment: .leading) { label("Letter spacing"); numField(bind(\.letterSpacing)) }
                    }
                    ColorPicker("Color", selection: bindColor(\.textColor))
                    Toggle("Uppercase", isOn: bind(\.uppercase)).toggleStyle(.checkbox)
                    Toggle("Shadow", isOn: bind(\.shadow)).toggleStyle(.checkbox)
                    Toggle("Verse numbers", isOn: bind(\.showVerseNumbers)).toggleStyle(.checkbox)
                    Toggle("Box behind the words", isOn: Binding(get: { draft.textBox != nil },
                                                                 set: { on in edit { $0.textBox = on ? RGBA(0, 0, 0, 0.6) : nil } }))
                        .toggleStyle(.checkbox)
                    if draft.textBox != nil {
                        ColorPicker("Box color", selection: Binding(get: { draft.textBox?.color ?? .black }, set: { v in edit { $0.textBox = RGBA(v) } }))
                        HStack(spacing: 12) {
                            VStack(alignment: .leading) { label("Box padding"); numField(Binding(get: { draft.textBoxPadding ?? 32 }, set: { v in edit { $0.textBoxPadding = v } })) }
                            VStack(alignment: .leading) { label("Corner radius"); numField(Binding(get: { draft.textBoxRadius ?? 16 }, set: { v in edit { $0.textBoxRadius = v } })) }
                        }
                    }
                }
                section("Reference") {
                    Picker("Position", selection: bind(\.refPosition)) { ForEach(Theme.RefPosition.allCases) { Text($0.rawValue).tag($0) } }
                    Picker("Font", selection: bind(\.refFontName)) { ForEach(Self.fonts, id: \.self) { Text($0).tag($0) } }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading) { label("Size"); numField(bind(\.refSize)) }
                        VStack(alignment: .leading) { label("Weight"); Picker("", selection: bind(\.refWeight)) { ForEach(Theme.Weight.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden() }
                    }
                    ColorPicker("Color", selection: bindColor(\.refColor))
                    Toggle("Show translation name", isOn: bind(\.showTranslation)).toggleStyle(.checkbox)
                }
                section("Background") {
                    Picker("Type", selection: bind(\.background)) { ForEach(Theme.Background.allCases) { Text($0.rawValue).tag($0) } }
                    if draft.background != .transparent { ColorPicker("Color", selection: bindColor(\.color1)) }
                    if draft.background == .gradient {
                        ColorPicker("Second color", selection: bindColor(\.color2))
                        label("Angle"); Slider(value: bind(\.gradientAngle), in: 0...360)
                    }
                    if draft.background == .image {
                        Button("Choose Image…") { chooseImage() }.buttonStyle(PillButtonStyle())
                        label("Dim"); Slider(value: bind(\.imageDim), in: 0...0.9)
                    }
                    if draft.background == .video {
                        Button("Choose Video…") { chooseVideo() }.buttonStyle(PillButtonStyle())
                        label(draft.videoFile == nil ? "MP4 or MOV. Loops without sound." : "Loops without sound.")
                        label("Dim"); Slider(value: bind(\.imageDim), in: 0...0.9)
                    }
                }
                if draft.panel != nil {
                    section("Panel") {
                        ColorPicker("Color", selection: bindColor(\.panelColor))
                        label("Corner radius"); numField(bind(\.panelRadius))
                    }
                }
                section("Motion") {
                    Picker("Transition", selection: bind(\.transition)) { ForEach(Theme.Transition.allCases) { Text($0.rawValue).tag($0) } }
                    label("Duration " + String(format: "%.1f", draft.transitionDuration) + "s"); Slider(value: bind(\.transitionDuration), in: 0...1.5)
                }
            }
            .padding(18)
        }
    }

    private func box(_ kp: WritableKeyPath<Box, Double>) -> Binding<Double> {
        Binding(get: { draft.box[keyPath: kp] }, set: { v in edit { $0.box[keyPath: kp] = v } })
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
    }

    private func label(_ s: String) -> some View { Text(s).font(.callout).foregroundStyle(UI.dim) }

    private func num(_ prefix: String, _ b: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Text(prefix).font(.callout).foregroundStyle(UI.dim)
            TextField("", value: b, format: .number.precision(.fractionLength(0))).textFieldStyle(.plain)
        }
        .padding(.horizontal, 10).frame(height: 34).background(UI.panel, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(UI.stroke))
    }

    private func numField(_ b: Binding<Double>, step: Double = 1) -> some View {
        HStack {
            TextField("", value: b, format: .number.precision(.fractionLength(0...2))).textFieldStyle(.plain)
            Stepper("", value: b, step: step).labelsHidden()
        }
        .padding(.horizontal, 10).frame(height: 34).background(UI.panel, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(UI.stroke))
    }

    private func iconGroup<T: Hashable>(_ items: [(String, T)], _ b: Binding<T>) -> some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { i in
                Button { b.wrappedValue = items[i].1 } label: { Image(systemName: items[i].0) }
                    .buttonStyle(.plain).frame(width: 40, height: 34)
                    .background(b.wrappedValue == items[i].1 ? UI.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(3).background(UI.panel, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(UI.stroke))
    }

    // MARK: Files

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url, let name = state.themes.importBackground(url) { edit { $0.imageFile = name } }
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        if panel.runModal() == .OK, let url = panel.url, let name = state.themes.importBackground(url) { edit { $0.videoFile = name } }
    }

    private func importTheme() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url), let t = state.themes.importTheme(data) { select(t) }
    }

    private func exportTheme() {
        if let data = state.themes.exportData(draft) { Exporter.save(data, suggestedName: "\(draft.name).json", type: .json) }
    }
}


/// The confidence (stage) screen's look: colours, sizes and which parts show. Changes apply at once.
struct StageDesigner: View {
    @EnvironmentObject var state: AppState

    private func color(_ kp: WritableKeyPath<StageStyle, RGBA>) -> Binding<Color> {
        Binding(get: { state.settings.stage[keyPath: kp].color }, set: { state.settings.stage[keyPath: kp] = RGBA($0) })
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                ConfidenceView(output: "stage-designer", monitor: true, editBoxes: true)
                    .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8))
                Text("Drag boxes to move them. Drag a corner to resize.")
                    .font(.subheadline).foregroundStyle(UI.dim)
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().overlay(UI.stroke)
            Form {
                Section("Colours") {
                    ColorPicker("Background", selection: color(\.background))
                    ColorPicker("Words", selection: color(\.text))
                    ColorPicker("Chords", selection: color(\.chords))
                    ColorPicker("Title", selection: color(\.title))
                }
                Section("Text") {
                    Picker("Font", selection: $state.settings.stage.fontName) {
                        ForEach(["SF Pro", "SF Rounded", "New York"] + NSFontManager.shared.availableFontFamilies, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Alignment", selection: $state.settings.stage.centered) {
                        Text("Left").tag(false); Text("Centre").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Section("Size") {
                    LabeledContent("Words") { Slider(value: $state.settings.stage.textScale, in: 0.6...1.4) }
                    LabeledContent("Chords") { Slider(value: $state.settings.stage.chordScale, in: 0.5...1.2) }
                    LabeledContent("Next slide") { Slider(value: $state.settings.stage.nextScale, in: 0.7...1.6) }
                }
                Section("Show") {
                    Toggle("Song or verse title", isOn: $state.settings.stage.showTitle)
                    Toggle("Timer", isOn: $state.settings.stage.showTimer)
                    Toggle("Next slide", isOn: $state.settings.stage.showNext)
                    Toggle("Clock", isOn: $state.settings.stage.showClock)
                }
                Button("Reset Box Positions") { state.settings.stage.currentBox = StageStyle().currentBox; state.settings.stage.nextBox = StageStyle().nextBox }
                Button("Reset to Default") { state.settings.stage = StageStyle() }
            }
            .formStyle(.grouped).frame(width: 340)
        }
    }
}
