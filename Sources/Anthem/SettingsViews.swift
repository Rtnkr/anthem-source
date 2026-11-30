import AppKit
import Speech
import SwiftUI

// MARK: - Settings

/// The standard Settings window (⌘,). `VC_PAGE` picks the tab for snapshots.
struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var page = ProcessInfo.processInfo.environment["VC_PAGE"] ?? "Scripture"

    var body: some View {
        TabView(selection: $page) {
            tab("Scripture", "book.fill") { ScriptureSettings() }
            tab("Audio", "speaker.wave.2.fill") { AudioSettings() }
            tab("Language", "globe") { LanguageSettings() }
            tab("Linked Macs", "link") { LinkSettings() }
            tab("Sync", "arrow.triangle.2.circlepath") { SyncSettings() }
            tab("Remote control", "dot.radiowaves.left.and.right") { RemoteSettings() }
            tab("Data", "externaldrive") { DataSettings() }
        }
        .frame(width: 760, height: 560)
    }

    private func tab<V: View>(_ name: String, _ icon: String, @ViewBuilder _ content: () -> V) -> some View {
        ScrollView { content() }.tabItem { Label(name, systemImage: icon) }.tag(name)
    }
}

struct ScriptureSettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Verse display mode", detail: "How detected verses reach the screen.") {
                SegmentedChoice(options: VerseMode.allCases, selection: $state.settings.verseMode)
            }
            SettingRow(title: "Primary translation") {
                Picker("", selection: $state.settings.primaryTranslation) { ForEach(state.translations) { Text($0.id).tag($0.id) } }
                    .labelsHidden().frame(width: 140)
            }
            SettingRow(title: "Word study", detail: "Show Greek and Hebrew meanings of key words.") {
                Toggle("", isOn: $state.settings.wordStudy).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Suggest verses by meaning", detail: "Suggest verses quoted without a reference.") {
                Toggle("", isOn: $state.settings.meaningSuggestions).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Auto-display exact quotes", detail: "Word-for-word quotes, in Auto mode.") {
                Toggle("", isOn: $state.settings.autoQuotes).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Follow along in the chapter", detail: "Jump to the verse being read, in Auto mode.") {
                Toggle("", isOn: $state.settings.followChapter).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Follow the service", detail: "Match slides to what is being said.") {
                Picker("", selection: $state.settings.follow) { ForEach(FollowMode.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 140)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Bible translations").font(.headline)
                Text("Loaded from \(state.folder.path)").font(.callout).foregroundStyle(UI.dim)
                ForEach(state.translations) { t in
                    HStack {
                        Text(t.id).font(.headline).frame(width: 70, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).font(.body).foregroundStyle(UI.dim).lineLimit(1)
                            if let credit = BibleLoader.credits[t.id] { Text(credit).font(.caption).foregroundStyle(UI.dim).lineLimit(2) }
                        }
                        Spacer()
                        Text("\(t.flat.count) verses").font(.subheadline).foregroundStyle(UI.dim)
                        Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    }
                    .padding(12).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                ForEach(state.unreadableBibles, id: \.self) { name in
                    HStack {
                        Text(name).font(.headline).lineLimit(1)
                        Text("Unsupported format. Use Zefania, OpenSong or MyBible.").font(.callout).foregroundStyle(UI.dim).lineLimit(2)
                        Spacer()
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    }
                    .padding(12).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                HStack {
                    Button("Choose Folder…") { state.chooseFolder() }.buttonStyle(PillButtonStyle())
                    Button("Reload") { state.reload() }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(24)
        }
    }
}

struct AudioSettings: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var speech: SpeechEngine   // observed directly: transcript updates don't redraw the whole app
    @State private var devices: [AudioInput] = []

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Transcription engine", detail: engineDetail) {
                SegmentedChoice(options: EngineMode.allCases, selection: $state.settings.speech.engine)
            }
            SettingRow(title: "Microphone", detail: "") {
                Picker("", selection: Binding(get: { state.settings.speech.deviceUID ?? "" }, set: { state.settings.speech.deviceUID = $0.isEmpty ? nil : $0 })) {
                    Text("System Default").tag("")
                    ForEach(devices) { Text($0.name).tag($0.uid) }
                }
                .labelsHidden().frame(width: 260)
            }
            SettingRow(title: "Test microphone", detail: "") {
                Button(speech.meterRunning ? "Stop Test" : "Start Test") {
                    Task { if speech.meterRunning { speech.stopMeter() } else { await speech.startMeter() } }
                }.buttonStyle(PillButtonStyle())
            }
            SettingRow(title: "Input volume") {
                HStack {
                    Slider(value: $state.settings.speech.gainDB, in: -20...20, step: 1).frame(width: 220)
                    Text("\(Int(state.settings.speech.gainDB)) dB").font(.body.weight(.medium)).frame(width: 56, alignment: .trailing)
                }
            }
            SettingRow(title: "Input level", detail: speech.problem ?? "") {
                LiveLevelMeter(meter: speech.meter, bars: 20)
            }
            SettingRow(title: "Voice commands", detail: "") {
                Toggle("", isOn: $state.settings.voiceCommands).labelsHidden().toggleStyle(.switch)
            }
            commands
        }
        .onAppear { devices = AudioDevices.inputs() }
        .onDisappear { speech.stopMeter() }
    }

    private var engineDetail: String {
        switch state.settings.speech.engine {
        case .apple: return "Built into macOS. Weaker on strong accents."
        case .parakeet: return "Recommended. Most accurate and fastest. 450 MB download. \(speech.pk.status)"
        case .both: return "Experimental. May show wrong verses in noisy rooms. \(speech.pk.status)"
        }
    }

    @State private var phrase = ""
    @State private var action = VoiceAction.nextVerse

    private var commands: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("COMMANDS").font(.callout.weight(.semibold)).foregroundStyle(UI.dim)
            group("Switch translation", ["give me NIV", "switch to ESV", "use King James"])
            group("Navigate", ["next verse", "previous verse", "next chapter", "previous chapter", "next slide", "previous slide"])
            group("Screen", ["clear screen", "black screen"])
            Text("Commands work only when spoken on their own.")
                .font(.callout).foregroundStyle(UI.dim)
            Text("CUSTOM COMMANDS").font(.callout.weight(.semibold)).foregroundStyle(UI.dim).padding(.top, 8)
            ForEach(state.settings.custom) { c in
                HStack {
                    Text("“\(c.phrase)”").font(.body.monospaced())
                    Image(systemName: "arrow.right").foregroundStyle(UI.dim)
                    Text(c.action.rawValue).font(.body)
                    Spacer()
                    Button { state.settings.custom.removeAll { $0.id == c.id } } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                }
                .padding(10).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                TextField("Phrase", text: $phrase).textFieldStyle(.roundedBorder)
                Picker("", selection: $action) { ForEach(VoiceAction.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 170)
                Button { state.settings.custom.append(CustomCommand(phrase: phrase, action: action)); phrase = "" } label: { Label("Add", systemImage: "plus") }
                    .buttonStyle(PillButtonStyle()).disabled(phrase.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
    }

    private func group(_ title: String, _ phrases: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            HStack { ForEach(phrases, id: \.self) { p in
                Text(p).font(.callout.monospaced()).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
            } }
        }
    }
}

struct LanguageSettings: View {
    @EnvironmentObject var state: AppState
    @State private var locales: [Locale] = []

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Transcription language", detail: "Downloads on first use.", info: state.settings.speech.speaksIndian
                       ? "Listens for Telugu and English references together, and corrects misheard verse numbers against the Telugu Bible."
                       : "Book names are recognised in English, and in Telugu when Telugu is chosen. For English sermons, choose an English variant such as English (India).") {
                Picker("", selection: $state.settings.speech.localeID) {
                    ForEach(locales, id: \.identifier) { l in
                        Text((Locale.current.localizedString(forIdentifier: l.identifier) ?? l.identifier) + (indianLocked(l) ? " (Pro)" : ""))
                            .tag(l.identifier).selectionDisabled(indianLocked(l))
                    }
                    if !locales.contains(where: { $0.identifier == state.settings.speech.localeID }) {
                        Text(state.settings.speech.localeID).tag(state.settings.speech.localeID)
                    }
                }
                .labelsHidden().frame(width: 300)
            }
            if state.settings.speech.speaksIndian {
                TeluguModelRow()
            }
        }
        .task {
            // Before macOS 26 the list includes server-only languages, which the on-device recogniser then refuses;
            // Telugu and the other Indian languages stay, as Anthem's own model handles them.
            let supported = if #available(macOS 26, *) { await SpeechTranscriber.supportedLocales } else {
                Array(SFSpeechRecognizer.supportedLocales()).filter {
                    SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true || IndicSpeech.lexicon(for: $0.identifier) != nil
                }
            }
            locales = supported.sorted { ($0.identifier) < ($1.identifier) }
        }
    }
}

extension LanguageSettings {
    /// Indian-language listening is part of Pro.
    func indianLocked(_ l: Locale) -> Bool { !state.isPro && IndicSpeech.lexicon(for: l.identifier) != nil }
}

struct LinkSettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Link with other Macs", detail: "Linked Macs on this network show the same verse.",
                       info: "Either Mac can drive, and each keeps its own outputs and themes. Let one Mac listen to the sermon; the other follows and can take over at any time.") {
                Toggle("", isOn: $state.settings.link).labelsHidden().toggleStyle(.switch).disabled(!state.isPro)
            }
            if !state.isPro { ProNote(text: "Linking Macs requires Anthem Pro.") }
            SettingRow(title: "Pairing code", detail: "Type the same code on every Mac you want to link. Devices without it can't change your screens.",
                       info: "Each Mac starts with its own code, so nothing links until you pair them. Change the code if someone you don't trust has seen it.") {
                HStack {
                    TextField("", text: Binding(get: { state.settings.linkCode },
                                                set: { state.settings.linkCode = String($0.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(12)) }))
                        .textFieldStyle(.roundedBorder).font(.body.monospaced()).frame(width: 110)
                        .accessibilityLabel("Pairing code")
                    Button("New Code") { state.settings.linkCode = AppSettings.newCode() }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("This Mac: \(state.link.name)").font(.headline)
                if !state.settings.link {
                    Text("Linking is off.").font(.body).foregroundStyle(UI.dim)
                } else if state.link.peers.isEmpty {
                    Text("Searching… Open Anthem on the other Mac, on the same network, and give it the same pairing code. If macOS asks about local network access, choose Allow.")
                        .font(.body).foregroundStyle(UI.dim)
                }
                if state.settings.link, state.link.unpaired > 0 {
                    Label("\(state.link.unpaired) other Anthem \(state.link.unpaired == 1 ? "Mac uses" : "Macs use") a different pairing code and won't link.",
                          systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
                ForEach(state.link.peers) { p in
                    HStack {
                        Image(systemName: "laptopcomputer").foregroundStyle(.green)
                        Text(p.name).font(.headline)
                        Spacer()
                        Text(p.listening ? "Listening" : "Connected").font(.callout).foregroundStyle(UI.dim)
                    }
                    .padding(12).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct RemoteSettings: View {
    @EnvironmentObject var state: AppState
    private var phoneLink: String { "http://\(RemoteControl.hostName):\(String(state.settings.httpPort))/?key=\(state.settings.remoteKey)" }

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Allow remote control", detail: "Phones, Stream Deck and lighting desks on this network.",
                       info: "The phone and web remote need the key in the link. OSC has no key, so it's only taken from this Mac and the trusted devices below.") {
                Toggle("", isOn: $state.settings.remoteControl).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Trusted OSC devices", detail: "OSC from this Mac (Companion, Stream Deck) always works. Add other devices by address, e.g. 192.168.1.20, 192.168.1.21.") {
                TextField("None", text: $state.settings.oscTrusted).textFieldStyle(.roundedBorder).frame(width: 220)
                    .accessibilityLabel("Trusted OSC device addresses")
            }
            if let ip = state.remote.lastRefused, !state.settings.oscTrusted.contains(ip) {
                HStack {
                    Label("OSC commands from \(ip) were ignored.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Spacer()
                    Button("Trust \(ip)") {
                        state.settings.oscTrusted = (state.settings.oscTrusted.isEmpty ? "" : state.settings.oscTrusted + ", ") + ip
                    }
                }
                .font(.callout).padding(.horizontal, 24).padding(.vertical, 8)
            }
            SettingRow(title: "Pads (Logic Pro / MainStage)", detail: "Sends the live song's key to the Mac running the pads. Turn this on on that Mac.",
                       info: "Choose “Anthem” as a MIDI input. Held note: plays the key's root note (C2 = 36) until the next song, for Logic Pro pads. Program Change: 0 = C … 11 = B, for MainStage patches. Songs need a key set in the song editor.") {
                Toggle("", isOn: $state.settings.padMIDI).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Pad message", detail: state.settings.padMode == "cc" ? "Controller \(state.settings.padCC) = C … \(state.settings.padCC + 11) = B (127 on, 0 off)" : state.settings.padMode == "note" ? "Root note C\(state.settings.padOctave) … B\(state.settings.padOctave)" : "Program Change 0–11") {
                HStack {
                    Picker("", selection: $state.settings.padMode) { Text("Logic: Solo per key").tag("cc"); Text("Held note").tag("note"); Text("Program Change").tag("program") }
                        .labelsHidden().frame(width: 170)
                    if state.settings.padMode == "note" { Stepper("Octave \(state.settings.padOctave)", value: $state.settings.padOctave, in: 0...6) }
                    if state.settings.padMode == "cc" { Stepper("CC \(state.settings.padCC)", value: $state.settings.padCC, in: 0...116) }
                }
            }
            SettingRow(title: "Test the pads", detail: "One click flips that key on/off for 8 seconds, so you can switch to Logic and teach it. \(state.padStatus)") {
                HStack(spacing: 4) {
                    ForEach(Array(["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"].enumerated()), id: \.offset) { i, n in
                        Button(n) { state.padTest(i) }.controlSize(.small)
                    }
                }
            }
            SettingRow(title: "Ports", detail: state.remote.summary) {
                HStack {
                    Text("OSC").font(.callout).foregroundStyle(UI.dim)
                    TextField("", value: $state.settings.oscPort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 70)
                    Text("Web").font(.callout).foregroundStyle(UI.dim)
                    TextField("", value: $state.settings.httpPort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 70)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Phone remote").font(.headline)
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scan with a phone or tablet on the same network.")
                            .font(.body).foregroundStyle(UI.dim)
                        Text(phoneLink).font(.callout.monospaced()).textSelection(.enabled)
                        if !state.settings.remoteControl { Text("Turn on “Allow remote control” first.").font(.callout).foregroundStyle(.orange) }
                    }
                    if let qr = QRCode.image(phoneLink) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 132, height: 132)
                            .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                Button("Reset Key") { state.settings.remoteKey = AppSettings.newKey() }
                    .buttonStyle(.link).font(.callout).help("Old phone links stop working")
                HStack(spacing: 6) {
                    Text("Stream Deck / Companion (OSC)").font(.headline)
                    InfoButton(text: "UDP port \(String(state.settings.oscPort)):\n/anthem/next · /anthem/prev · /anthem/show · /anthem/hide · /anthem/black · /anthem/live\n/anthem/goto \"John 3:16\" · /anthem/theme \"Azure\" · /anthem/mode \"auto\" · /anthem/translation \"NIV\"\n/anthem/nextslide · /anthem/prevslide · /anthem/alert \"text\" · /anthem/hidealert · /anthem/toggleclear\nBlack and live toggle; send 1 or 0 to set them.", mono: true)
                }.padding(.top, 6)
                HStack(spacing: 6) {
                    Text("Web API").font(.headline)
                    InfoButton(text: "Add the key as the X-Anthem-Key header, or as ?key=… on the address.\nGET /api/status · GET /api/health (no key)\nPOST /api/control  {\"action\": \"goto\", \"value\": \"John 3:16\"}\nor GET /api/control?action=next&key=…\nSame actions as OSC.", mono: true)
                }
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct DataSettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Meaning search index", detail: state.index != nil ? "Ready. \(state.index?.refs.count ?? 0) verses." : "Preparing…") {
                Button("Rebuild") {
                    state.index = nil
                    let base = state.translations.first(where: { $0.id == "ESV" }) ?? state.translations.first
                    if let base { try? FileManager.default.removeItem(at: AppPaths.supportDir.appendingPathComponent("semantic-\(base.id)-\(base.flat.count).f32")) }
                    state.buildIndex()
                }.buttonStyle(PillButtonStyle())
            }
            SettingRow(title: "Media folder", detail: state.settings.mediaFolder ?? "Pictures and videos for the Media panel.") {
                HStack {
                    if state.settings.mediaFolder != nil { Button("Clear") { state.settings.mediaFolder = nil }.buttonStyle(PillButtonStyle()) }
                    Button("Choose…") { if let f = MediaPanel.chooseFolder() { state.settings.mediaFolder = f.path } }.buttonStyle(PillButtonStyle())
                }
            }
            SettingRow(title: "Logo", detail: state.settings.logoFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Shown by the Logo button.") {
                HStack {
                    if state.settings.logoFile != nil { Button("Clear") { state.settings.logoFile = nil }.buttonStyle(PillButtonStyle()) }
                    Button("Choose…") { if let f = MediaPanel.choosePicture() { state.settings.logoFile = SlideImport.adopt(f).path } }.buttonStyle(PillButtonStyle())
                }
            }
            SettingRow(title: "Data folder", detail: AppPaths.supportDir.path) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.supportDir]) }.buttonStyle(PillButtonStyle())
            }
            SettingRow(title: "Diagnostic log", detail: "What the recognizer heard.") {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Anthem.log")])
                }.buttonStyle(PillButtonStyle())
            }
        }
    }
}

// MARK: - Outputs

struct OutputSettingsSheet: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var displays = OutputWindows.displays()
    @State private var ndiPath = ""
    @State private var selected = "main"

    /// Proclaim's layout: the outputs listed on the left (what each shows, on which display), one output's settings on the right.
    var body: some View {
        ModalFrame(title: "Outputs", close: close) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    if !state.isPro { ProNote(text: "Additional outputs require Anthem Pro.") }
                    ForEach(AppState.outputIDs, id: \.self) { id in outputCard(id) }
                    Spacer()
                    Button { displays = OutputWindows.displays() } label: { Label("Refresh Displays", systemImage: "arrow.clockwise") }
                        .buttonStyle(.plain).font(.callout).foregroundStyle(UI.accent).padding(8)
                }
                .padding(12).frame(width: 270)
                .background(UI.raised.opacity(0.35))
                Divider().overlay(UI.stroke)
                ScrollView { detail(selected).padding(24) }
            }
        }
        .onAppear { displays = OutputWindows.displays(); ndiPath = state.ndi.customLibraryPath }
    }

    private func binding<T>(_ id: String, _ kp: WritableKeyPath<OutputConfig, T>) -> Binding<T> {
        Binding(get: { state.outputConfig(id)[keyPath: kp] }, set: { v in var c = state.outputConfig(id); c[keyPath: kp] = v; state.outputs[id] = c })
    }

    private func location(_ id: String) -> String {
        let t = state.outputConfig(id).target
        if t == "ndi" { return "NDI" }
        if t == "window" { return "Floating window" }
        if t.hasPrefix("display:") { return state.displayName(of: id) ?? "Not connected" }
        return "Preview only"
    }

    private func outputCard(_ id: String) -> some View {
        let on = state.outputConfig(id).enabled
        let kind = state.screenKind(id)
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).stroke(on ? UI.accent : UI.dim, lineWidth: 1.5).frame(width: 34, height: 24)
                Text(id == "main" ? "1" : String(id.dropFirst(3))).font(.caption.weight(.bold))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(state.outputTitle(id)).font(.body.weight(.semibold)).lineLimit(1)
                Text(on ? "\(kind.rawValue) · \(location(id))" : "Off").font(.caption).foregroundStyle(UI.dim).lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: binding(id, \.enabled)).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
        .padding(10)
        .background(selected == id ? UI.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { selected = id }
    }

    @ViewBuilder
    private func detail(_ id: String) -> some View {
        let kind = state.screenKind(id)
        VStack(alignment: .leading, spacing: 18) {
            TextField(state.displayName(of: id) ?? AppState.defaultOutputTitle(id), text: Binding(
                get: { state.outputConfig(id).name ?? "" },
                set: { v in var c = state.outputConfig(id); c.name = v.isEmpty ? nil : v; state.outputs[id] = c }))
                .textFieldStyle(.plain).font(.title2.weight(.semibold))
            OutputPreview(output: id).aspectRatio(16 / 9, contentMode: .fit).frame(maxHeight: 210)
                .opacity(state.outputConfig(id).enabled ? 1 : 0.5)

            row("Shows", kind.detail) {
                Picker("", selection: Binding(get: { state.screenKind(id) }, set: { state.setScreenKind(id, $0) })) {
                    ForEach(ScreenKind.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 330)
            }
            row("Display", "Never covers the screen you work on.") {
                Picker("", selection: binding(id, \.target)) {
                    Text("None").tag("none")
                    Text("Floating Window").tag("window")
                    ForEach(displays) { Text($0.name).tag("display:\($0.id)") }
                    // The saved display isn't plugged in now: still show it, so the setting isn't blank.
                    if state.outputConfig(id).target.hasPrefix("display:"), !displays.contains(where: { "display:\($0.id)" == state.outputConfig(id).target }) {
                        Text("Saved Display (Not Connected)").tag(state.outputConfig(id).target)
                    }
                    Text("NDI").tag("ndi")
                }.labelsHidden().frame(width: 260)
            }
            if kind == .stream {
                row("Transparency colour", "Chroma key green or blue; luma key black.") {
                    HStack(spacing: 8) {
                        ForEach([("Green", RGBA(0, 1, 0)), ("Blue", RGBA(0, 0, 1)), ("Black", RGBA.black)], id: \.0) { name, c in
                            Button { binding(id, \.keyColor).wrappedValue = c } label: {
                                Circle().fill(c.color).frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(state.outputConfig(id).keyColor == c ? Color.white : UI.stroke, lineWidth: 2))
                            }.buttonStyle(.plain).help(name)
                        }
                        ColorPicker("", selection: Binding(get: { state.outputConfig(id).keyColor?.color ?? .green },
                                                           set: { binding(id, \.keyColor).wrappedValue = RGBA($0) }), supportsOpacity: false).labelsHidden()
                    }
                }
            }
            if kind != .stage {
                row("Theme", kind == .stream ? "Its background becomes the transparency colour." : "") {
                    Picker("", selection: binding(id, \.themeID)) {
                        ForEach(state.themes.all) { Text($0.name).tag($0.id) }
                        if !state.themes.all.contains(where: { $0.id == state.outputConfig(id).themeID }) { Text("Missing Theme").tag(state.outputConfig(id).themeID) }
                    }.labelsHidden().frame(width: 260)
                }
            }
            row("Translation", "") {
                Picker("", selection: binding(id, \.translationID)) {
                    Text("Same as Scripture Panel").tag(String?.none)
                    ForEach(state.translations) { Text($0.id).tag(String?.some($0.id)) }
                }.labelsHidden().frame(width: 260)
            }
            if kind == .audience {
                row("Media backgrounds", "Play Media panel backgrounds behind the words.") {
                    Toggle("", isOn: Binding(get: { state.mediaBackgroundsOn(id) },
                                             set: { v in var c = state.outputConfig(id); c.mediaBackgrounds = v; state.outputs[id] = c }))
                        .labelsHidden().toggleStyle(.switch)
                }
            }
            row("Alerts", "") {
                Toggle("", isOn: Binding(get: { state.alertsOn(id) }, set: { v in var c = state.outputConfig(id); c.alerts = v; state.outputs[id] = c }))
                    .labelsHidden().toggleStyle(.switch)
            }
            row("Format", "For NDI and recordings.") {
                Picker("", selection: binding(id, \.format)) { ForEach(OutputFormat.all) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 200)
            }
            if state.outputConfig(id).target == "ndi" {
                row("NDI source name", "As listed in OBS, vMix or ProPresenter.") {
                    TextField("", text: binding(id, \.ndiName)).textFieldStyle(.roundedBorder).frame(width: 260)
                }
                ndiBlock
            }
        }
    }

    private func row<C: View>(_ title: String, _ detail: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(UI.dim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 16)
            control()
        }
    }

    private var ndiBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Status: \(state.ndi.status)").font(.body)
            Text("Requires NDI Tools, free from ndi.video. Transparent themes send alpha for keying.")
                .font(.callout).foregroundStyle(UI.dim)
            HStack {
                Text("Custom runtime path").font(.callout)
                TextField("/usr/local/lib/libndi.dylib", text: $ndiPath).textFieldStyle(.roundedBorder).onSubmit { state.setNDIPath(ndiPath) }
                Button("Apply") { state.setNDIPath(ndiPath) }.buttonStyle(PillButtonStyle())
            }
        }
        .padding(24)
    }
}

// MARK: - Alerts

struct AlertsSheet: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var text = ""
    @State private var seconds = 12.0

    var body: some View {
        ModalFrame(title: "Alerts", close: close) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Show a message across the top of the selected screens.").font(.body).foregroundStyle(UI.dim)
                TextEditor(text: $text).frame(height: 80).scrollContentBackground(.hidden).padding(6)
                    .background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
                HStack(spacing: 14) {
                    Text("Show on").font(.body.weight(.medium))
                    ForEach(AppState.outputIDs.filter { state.outputConfig($0).enabled }, id: \.self) { id in
                        Toggle(state.outputTitle(id), isOn: Binding(get: { state.alertsOn(id) },
                                                                   set: { v in var c = state.outputConfig(id); c.alerts = v; state.outputs[id] = c }))
                            .toggleStyle(.checkbox)
                    }
                }
                HStack {
                    Text("Hide after").font(.body)
                    Stepper(value: $seconds, in: 0...120, step: 2) { Text(seconds == 0 ? "Until hidden" : "\(Int(seconds)) seconds") }
                    Spacer()
                    Button("Hide Alert") { state.hideAlert() }.buttonStyle(PillButtonStyle()).disabled(state.alert == nil)
                    Button("Show Alert") { state.showAlert(text, seconds: seconds); close() }.buttonStyle(.borderedProminent).disabled(text.isEmpty)
                }
                Divider().overlay(UI.stroke)
                HStack {
                    Text("Saved messages").font(.headline)
                    Spacer()
                    Button("Save Message") { if !text.isEmpty { state.settings.alertPresets.append(text) } }.buttonStyle(PillButtonStyle()).disabled(text.isEmpty)
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(state.settings.alertPresets.enumerated()), id: \.offset) { i, p in
                            HStack {
                                Text(p).font(.body).lineLimit(2)
                                Spacer()
                                Button("Use") { text = p }.buttonStyle(PillButtonStyle())
                                Button { state.settings.alertPresets.remove(at: i) } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                            }
                            .padding(10).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Quick screens

/// A words-only quick screen ("Please silence your phones"); it is drawn in each output's theme.
struct QuickScreenSheet: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var title = ""
    @State private var text = ""

    var body: some View {
        ModalFrame(title: "New Quick Screen", close: close) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Title", text: $title).textFieldStyle(.roundedBorder).font(.title3)
                TextEditor(text: $text).frame(height: 90).scrollContentBackground(.hidden).padding(6)
                    .background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Spacer()
                    Button("Cancel", action: close).buttonStyle(PillButtonStyle())
                    Button("Add") { state.addQuickScreen(Slide(kind: .title, title: title, body: text)); close() }
                        .buttonStyle(.borderedProminent).disabled(title.isEmpty && text.isEmpty)
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Help

struct HelpSheet: View {
    let close: () -> Void
    var body: some View {
        ModalFrame(title: "Help", close: close) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    block("Getting started", "1. Press “Start transcribing” and allow microphone access.\n2. Say a reference, such as “John 3:16” or “Romans 8 28”. It appears under Recent detections and, in Auto mode, goes on screen.\n3. Quotes without a reference appear as suggestions.\n4. Use Queue to line up verses, and LIVE, BLACK and CLEAR to control the screens.")
                    block("Best audio: take a feed from the sound desk", "A feed from the mixer is cleaner than a room microphone.\n1. Connect a spare mixer output (aux send or record out) to a USB audio interface on the Mac.\n2. In Settings → Audio → Microphone, choose the interface.\n3. Run Test microphone and set Input volume so the meter moves without hitting the top.\n4. Press “Start transcribing”.\nSend only the preacher's microphone to that output.")
                    block("If nothing is being heard", "• Check the level meter beside Live transcript moves when you speak.\n• In Settings → Audio, choose the right microphone and run Test microphone.\n• If access was blocked, enable Anthem in System Settings → Privacy & Security → Microphone, then restart Anthem.\n• Settings → Data → Diagnostic log shows what the recognizer heard.")
                    block("Voice commands", "“next verse”, “previous verse”, “next chapter”, “clear screen”, “black screen”, “next slide”.\nTranslations: “switch to ESV”, “John 3:16 in NASB”.\nWithin a chapter: “verse 9”, “from 8 onwards”, “chapter 42”.\nAdd your own phrases in Settings → Audio.")
                    block("Keyboard", "→ ↓  Next verse or slide\n← ↑  Previous\nReturn  Go live with the highlighted verse\nEsc  Clear the screen, or leave the search box\n⌘↩  Go live\n0–9  Jump to a verse in the open chapter\nL  Turn LIVE on or off\nTab  Switch between reference and topic search\nDouble-click  Show a verse · Shift-click  Select a range · Right-click  Add to queue")
                    block("Searching", "Reference search: type “john 3:16”, or “jo” to pick a book.\nTopic search (press Tab): type a phrase or theme, such as “God's love”. Verses match by meaning and by exact words.")
                    block("Outputs & NDI", "Send up to four outputs to a display, a window or NDI, each with its own theme and translation. NDI requires NDI Tools, free from ndi.video.")
                    block("Remote control", "Run Anthem from a phone, Stream Deck (via Bitfocus Companion) or lighting desk. Scan the QR code in Settings → Remote control with a phone to run the service.")
                    block("Themes", "Drag the text box on the canvas and set fonts, size, background, panel and transition. Editing a built-in theme makes a copy. Use Export and Import to move themes between Macs.")
                }
                .padding(24)
            }
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).font(.body).foregroundStyle(UI.dim)
        }
    }
}

// MARK: - Licence & Acknowledgements

/// Shows NOTICE (licence line, components, Bible credits), both licences and THIRD-PARTY-NOTICES.md,
/// which build_app.sh copies into Contents/Resources.
struct LegalSheet: View {
    let close: () -> Void
    @State private var file = "NOTICE"

    private var text: String {
        Bundle.main.url(forResource: file, withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            ?? "\(file) is missing from this build."
    }

    var body: some View {
        ModalFrame(title: "Licence & Acknowledgements", close: close) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $file) {
                    Text("Notice").tag("NOTICE")
                    Text("MIT").tag("LICENSE-MIT")
                    Text("Apache-2.0").tag("LICENSE-APACHE")
                    Text("Acknowledgements").tag("THIRD-PARTY-NOTICES.md")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 480)
                Text("Licensed under MIT or Apache-2.0, at your option.").font(.callout).foregroundStyle(UI.dim)
                // TextEditor (NSTextView) copes with the ~400 KB notices file; a plain Text would not.
                TextEditor(text: .constant(text)).font(.callout.monospaced()).scrollContentBackground(.hidden)
            }
            .padding(24)
        }
    }
}

// MARK: - Lexicon

struct LexiconSheet: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var lookup = ""

    private var verse: VerseRef? {
        if case .verse(let r)? = state.live { return r }
        return state.preview
    }

    private var entries: [LexiconEntry] {
        if !lookup.trimmingCharacters(in: .whitespaces).isEmpty { return Lexicon.entries(in: lookup, book: nil, limit: 20) }
        guard let r = verse, let tr = state.translation else { return [] }
        return Lexicon.entries(in: tr.text(for: r), book: r.book, limit: 20)
    }

    var body: some View {
        ModalFrame(title: "Lexicon", close: close) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(lookup.isEmpty ? (verse?.label ?? "No verse selected") : "Lookup").font(.headline)
                    Spacer()
                    TextField("Look up a word", text: $lookup).textFieldStyle(.roundedBorder).frame(width: 300)
                }
                if entries.isEmpty {
                    Text("No Greek or Hebrew words found.").foregroundStyle(UI.dim)
                }
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(entries) { e in
                            HStack(alignment: .top, spacing: 14) {
                                Text(e.original).font(.system(size: 26, weight: .medium, design: .serif)).frame(width: 110, alignment: .leading)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(e.translit)  ·  \(e.language.rawValue) \(e.strongs)").font(.body.weight(.semibold))
                                    Text(e.meaning).font(.body).foregroundStyle(UI.dim)
                                }
                                Spacer()
                                Button("Show on Screen") { state.showWord(e) }.buttonStyle(PillButtonStyle())
                            }
                            .padding(12).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}

/// A one-line "this needs Pro" note with a way in.
struct ProNote: View {
    @EnvironmentObject var state: AppState
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(UI.dim)
            Text(text).font(.callout).foregroundStyle(UI.dim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Enter Licence…") { state.sheet = .licence }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }
}

/// Paste a Pro key; it's checked on this Mac, no internet needed.
struct LicenceSheet: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var key = ""
    @State private var failed = false

    var body: some View {
        ModalFrame(title: "Anthem Pro", close: close) {
            VStack(alignment: .leading, spacing: 14) {
                if let l = state.licence {
                    Label("Pro is active", systemImage: "checkmark.seal.fill").font(.title3.weight(.semibold)).foregroundStyle(.green)
                    Text("Licensed to \(l.name) (\(l.email))").font(.body)
                    Text(l.expires.map { "Renews by \($0.formatted(date: .long, time: .omitted))." } ?? "Lifetime licence.").foregroundStyle(UI.dim)
                    Button("Remove Licence", role: .destructive) { Licence.saved = nil; state.licence = nil }
                } else {
                    Text("Pro adds four outputs, NDI, linked Macs, Indian-language listening, Ultimate Guitar import and sermon notes.")
                        .fixedSize(horizontal: false, vertical: true)
                    TextEditor(text: $key).font(.callout.monospaced()).frame(height: 90)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(failed ? Color.red : UI.stroke))
                    if failed { Text("This key is invalid or has expired.").font(.callout).foregroundStyle(.red) }
                    HStack {
                        Spacer()
                        Button("Unlock Pro") { failed = !state.enterLicence(key) }.buttonStyle(.borderedProminent)
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Spacer()
            }
            .padding(24)
        }
    }
}

/// The on-device Telugu model: installed, or a button to fetch it.
struct TeluguModelRow: View {
    @ObservedObject private var dl = TeluguModelDownload.shared
    var body: some View {
        SettingRow(title: "Telugu speech model", detail: dl.installed ? "Installed. Works offline."
                   : dl.problem ?? "Required for Telugu. \(TeluguASR.downloadMB) MB download.") {
            if dl.installed { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            else if let p = dl.progress { ProgressView(value: p).frame(width: 160) }
            else { Button("Download") { dl.start() }.buttonStyle(PillButtonStyle()) }
        }
    }
}

/// A QR code for the phone remote's link (Core Image's built-in generator).
enum QRCode {
    static func image(_ text: String) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage"); f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size); img.addRepresentation(rep); return img
    }
}
