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
            SettingRow(title: "Verse display mode", detail: "How do you want detected verses to display?") {
                SegmentedChoice(options: VerseMode.allCases, selection: $state.settings.verseMode)
            }
            SettingRow(title: "Primary translation", detail: "Default Bible translation for verse display") {
                Picker("", selection: $state.settings.primaryTranslation) { ForEach(state.translations) { Text($0.id).tag($0.id) } }
                    .labelsHidden().frame(width: 140)
            }
            SettingRow(title: "Original languages word study", detail: "Detect Greek/Hebrew root words in the sermon and show the meaning on screen") {
                Toggle("", isOn: $state.settings.wordStudy).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Suggest verses by meaning", detail: "Notice when the speaker quotes or paraphrases a verse without giving the reference") {
                Toggle("", isOn: $state.settings.meaningSuggestions).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Auto-display exact quotes", detail: "Put a verse on screen when it is quoted word for word (Auto mode only)") {
                Toggle("", isOn: $state.settings.autoQuotes).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Follow along in the chapter", detail: "When the speaker reads a verse from the chapter on screen without saying its number, jump to it (Auto mode)") {
                Toggle("", isOn: $state.settings.followChapter).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Follow the service", detail: "Suggest the slide that matches what's being said, or advance to it automatically") {
                Picker("", selection: $state.settings.follow) { ForEach(FollowMode.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 140)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Bible translations").font(.headline)
                Text("Loaded from \(state.folder.path)").font(.callout).foregroundStyle(UI.dim)
                ForEach(state.translations) { t in
                    HStack {
                        Text(t.id).font(.headline).frame(width: 70, alignment: .leading)
                        Text(t.name).font(.body).foregroundStyle(UI.dim).lineLimit(1)
                        Spacer()
                        Text("\(t.flat.count) verses").font(.subheadline).foregroundStyle(UI.dim)
                        Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    }
                    .padding(12).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                ForEach(state.unreadableBibles, id: \.self) { name in
                    HStack {
                        Text(name).font(.headline).lineLimit(1)
                        Text("Not a Bible file Euthus can read (Zefania/OpenSong XML or MyBible SQLite)").font(.callout).foregroundStyle(UI.dim).lineLimit(2)
                        Spacer()
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    }
                    .padding(12).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                HStack {
                    Button("Choose folder…") { state.chooseFolder() }.buttonStyle(PillButtonStyle())
                    Button("Reload") { state.reload() }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(24)
        }
    }
}

struct AudioSettings: View {
    @EnvironmentObject var state: AppState
    @State private var devices: [AudioInput] = []

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Transcription engine", detail: engineDetail) {
                SegmentedChoice(options: EngineMode.allCases, selection: $state.settings.speech.engine)
            }
            SettingRow(title: "Microphone", detail: "\(devices.count) device\(devices.count == 1 ? "" : "s") available") {
                Picker("", selection: Binding(get: { state.settings.speech.deviceUID ?? "" }, set: { state.settings.speech.deviceUID = $0.isEmpty ? nil : $0 })) {
                    Text("System default").tag("")
                    ForEach(devices) { Text($0.name).tag($0.uid) }
                }
                .labelsHidden().frame(width: 260)
            }
            SettingRow(title: "Test microphone", detail: "Listens for 20 seconds, long enough to catch a microphone that cuts out shortly after it starts.") {
                Button(state.speech.meterRunning ? "Stop test" : "Start test") {
                    Task { if state.speech.meterRunning { state.speech.stopMeter() } else { await state.speech.startMeter() } }
                }.buttonStyle(PillButtonStyle())
            }
            SettingRow(title: "Input volume", detail: "Adjust microphone sensitivity") {
                HStack {
                    Slider(value: $state.settings.speech.gainDB, in: -20...20, step: 1).frame(width: 220)
                    Text("\(Int(state.settings.speech.gainDB)) dB").font(.body.weight(.medium)).frame(width: 56, alignment: .trailing)
                }
            }
            SettingRow(title: "Input level", detail: state.speech.problem ?? "Speak normally — a healthy level reaches the middle of the meter.") {
                LiveLevelMeter(meter: state.speech.meter, bars: 20)
            }
            SettingRow(title: "Noise cancellation", detail: "Reduces fan, hum, and room noise before transcription. Recommended for built-in laptop mics and noisy rooms.") {
                Toggle("", isOn: $state.settings.speech.noiseCancellation).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Voice commands", detail: "Allow hands-free control during sermons") {
                Toggle("", isOn: $state.settings.voiceCommands).labelsHidden().toggleStyle(.switch)
            }
            commands
        }
        .onAppear { devices = AudioDevices.inputs() }
        .onDisappear { state.speech.stopMeter() }
    }

    private var engineDetail: String {
        switch state.settings.speech.engine {
        case .apple: return "Apple's built-in recognizer. Works without the Parakeet download; slower to settle and weaker on strong accents."
        case .parakeet: return "Recommended. NVIDIA Parakeet, running on this Mac: the most accurate across accents and the fastest to show a verse. First use downloads ~450 MB. \(state.speech.pk.status)"
        case .both: return "Experimental. Apple shows verses instantly; Parakeet re-checks and may override it — in a noisy room that can show the wrong verse. \(state.speech.pk.status)"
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
            Text("Commands only trigger when they are the whole phrase, so “the next verse says…” won't fire.")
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
                TextField("Phrase, e.g. amen next", text: $phrase).textFieldStyle(.roundedBorder)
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
            SettingRow(title: "Transcription language", detail: "Choose the accent or language the speaker uses. A model downloads the first time you listen.") {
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
            Text(state.settings.speech.speaksIndian
                 ? "Euthus listens for Telugu references (\"యోహాను మూడవ అధ్యాయము పదహారవ వచనము\", \"రోమా 8 28\") with its own Telugu model on this Mac, and for references given in English with Parakeet at the same time. While a verse is being read aloud, Euthus checks it against the Telugu Bible and corrects a misheard number."
                 : "Book names are recognised in English (and Telugu, when Telugu is chosen here). For a sermon in English, keep an English variant such as English – India.")
                .font(.callout).foregroundStyle(UI.dim).padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            let supported = if #available(macOS 26, *) { await SpeechTranscriber.supportedLocales } else { Array(SFSpeechRecognizer.supportedLocales()) }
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
            SettingRow(title: "Link with other Macs", detail: "Euthus Macs on the same network show the same verse. Either Mac can drive; each keeps its own outputs and themes — e.g. one feeds the livestream, the other the projector and confidence screen.") {
                Toggle("", isOn: $state.settings.link).labelsHidden().toggleStyle(.switch).disabled(!state.isPro)
            }
            if !state.isPro { ProNote(text: "Linking Macs is part of Euthus Pro.") }
            VStack(alignment: .leading, spacing: 10) {
                Text("This Mac: \(state.link.name)").font(.headline)
                if !state.settings.link {
                    Text("Linking is off.").font(.body).foregroundStyle(UI.dim)
                } else if state.link.peers.isEmpty {
                    Text("Looking for other Euthus Macs… Open Euthus on the other Mac and make sure both are on the same Wi-Fi or network. If macOS asks to find devices on your local network, choose Allow.")
                        .font(.body).foregroundStyle(UI.dim)
                }
                ForEach(state.link.peers) { p in
                    HStack {
                        Image(systemName: "laptopcomputer").foregroundStyle(.green)
                        Text(p.name).font(.headline)
                        Spacer()
                        Text(p.listening ? "Listening to the sermon" : "Connected").font(.callout).foregroundStyle(UI.dim)
                    }
                    .padding(12).background(UI.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                Text("Tip: let one Mac listen (it needs the microphone). The other just follows — it can still take over with the arrow keys or a click at any time.")
                    .font(.callout).foregroundStyle(UI.dim).padding(.top, 6)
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
            SettingRow(title: "Allow remote control", detail: "Control Euthus from a phone, a Stream Deck (with Bitfocus Companion) or a lighting desk on this network. The phone/web remote needs the key below; OSC (Stream Deck, lighting desks) has no key, so anyone on the network can send it commands while this is on.") {
                Toggle("", isOn: $state.settings.remoteControl).labelsHidden().toggleStyle(.switch)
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
                        Text("Scan this with a phone or tablet on the same Wi-Fi (or open the link). It shows what the screen shows, and lets you run the service, type or pick verses, change the translation, and put songs and slides up. The key in the link is what lets the phone in.")
                            .font(.body).foregroundStyle(UI.dim).fixedSize(horizontal: false, vertical: true)
                        Text(phoneLink).font(.callout.monospaced()).textSelection(.enabled)
                        if !state.settings.remoteControl { Text("Switch on “Allow remote control” above first.").font(.callout).foregroundStyle(.orange) }
                    }
                    if let qr = QRCode.image(phoneLink) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 132, height: 132)
                            .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                Button("Make a new key (old phone links stop working)") { state.settings.remoteKey = AppSettings.newKey() }
                    .buttonStyle(.link).font(.callout)
                Text("Stream Deck / Companion (OSC)").font(.headline).padding(.top, 6)
                Text("Send to this Mac on UDP port \(String(state.settings.oscPort)):\n/euthus/next · /euthus/prev · /euthus/show · /euthus/hide · /euthus/black · /euthus/live\n/euthus/goto \"John 3:16\" · /euthus/theme \"Azure\" · /euthus/mode \"auto\" · /euthus/translation \"NIV\"\n/euthus/nextslide · /euthus/prevslide · /euthus/alert \"text\" · /euthus/hidealert · /euthus/toggleclear\nBlack and live toggle; send 1 or 0 to set them on or off.")
                    .font(.callout.monospaced()).foregroundStyle(UI.dim).textSelection(.enabled)
                Text("Web API").font(.headline).padding(.top, 6)
                Text("Add the key as the X-Euthus-Key header, or as ?key=… on the address.\nGET /api/status · GET /api/health (no key)\nPOST /api/control  {\"action\": \"goto\", \"value\": \"John 3:16\"}\nor GET /api/control?action=next&key=… — same actions as OSC.")
                    .font(.callout.monospaced()).foregroundStyle(UI.dim).textSelection(.enabled)
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct DataSettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Meaning search index", detail: state.index != nil ? "Ready — covers \(state.index?.refs.count ?? 0) verses." : "Preparing…") {
                Button("Rebuild") {
                    state.index = nil
                    let base = state.translations.first(where: { $0.id == "ESV" }) ?? state.translations.first
                    if let base { try? FileManager.default.removeItem(at: AppPaths.supportDir.appendingPathComponent("semantic-\(base.id)-\(base.flat.count).f32")) }
                    state.buildIndex()
                }.buttonStyle(PillButtonStyle())
            }
            SettingRow(title: "Media folder", detail: state.settings.mediaFolder ?? "Images and videos in this folder appear in the Media panel as live backgrounds.") {
                HStack {
                    if state.settings.mediaFolder != nil { Button("Clear") { state.settings.mediaFolder = nil }.buttonStyle(PillButtonStyle()) }
                    Button("Choose…") { if let f = MediaPanel.chooseFolder() { state.settings.mediaFolder = f.path } }.buttonStyle(PillButtonStyle())
                }
            }
            SettingRow(title: "Logo", detail: state.settings.logoFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "The picture the Logo button puts on screen.") {
                HStack {
                    if state.settings.logoFile != nil { Button("Clear") { state.settings.logoFile = nil }.buttonStyle(PillButtonStyle()) }
                    Button("Choose…") { if let f = MediaPanel.choosePicture() { state.settings.logoFile = SlideImport.adopt(f).path } }.buttonStyle(PillButtonStyle())
                }
            }
            SettingRow(title: "Open data folder", detail: AppPaths.supportDir.path) {
                Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.supportDir]) }.buttonStyle(PillButtonStyle())
            }
            SettingRow(title: "Diagnostic log", detail: "Speech events are logged here — useful if something isn't being heard.") {
                Button("Reveal log") {
                    NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Euthus.log")])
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

    var body: some View {
        ModalFrame(title: "Output settings", close: close) {
            ScrollView {
                VStack(spacing: 0) {
                    if !state.isPro { ProNote(text: "Euthus Free drives one screen: Main Output. The other outputs, the stage screen, the ATEM lower third and NDI need Pro; their settings are kept.") }
                    ForEach(AppState.outputIDs, id: \.self) { id in outputBlock(id) }
                    ndiBlock
                }
            }
        }
        .onAppear { displays = OutputWindows.displays(); ndiPath = state.ndi.customLibraryPath }
    }

    private func binding<T>(_ id: String, _ kp: WritableKeyPath<OutputConfig, T>) -> Binding<T> {
        Binding(get: { state.outputConfig(id)[keyPath: kp] }, set: { v in var c = state.outputConfig(id); c[keyPath: kp] = v; state.outputs[id] = c })
    }

    private func outputBlock(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    TextField(AppState.defaultOutputTitle(id), text: Binding(get: { state.outputConfig(id).name ?? "" },
                                                                             set: { v in var c = state.outputConfig(id); c.name = v.isEmpty ? nil : v; state.outputs[id] = c }))
                        .textFieldStyle(.roundedBorder).font(.title3.weight(.semibold)).frame(maxWidth: 320)
                    Text("Name it after what it feeds: Projector, Confidence, ATEM…").font(.body).foregroundStyle(UI.dim)
                }
                Spacer()
                Text("Enable this output").font(.body.weight(.medium))
                Toggle("", isOn: binding(id, \.enabled)).labelsHidden().toggleStyle(.switch)
            }
            HStack(alignment: .top, spacing: 16) {
                field("Layout") {
                    Picker("", selection: binding(id, \.layout)) { ForEach(OutputLayout.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden()
                }
                field("Select theme") {
                    Picker("", selection: binding(id, \.themeID)) { ForEach(state.themes.all) { Text($0.name).tag($0.id) } }.labelsHidden()
                        .disabled(state.outputConfig(id).layout == .confidence)
                }
                field("Select translation") {
                    Picker("", selection: binding(id, \.translationID)) {
                        Text("Same as Scripture panel").tag(String?.none)
                        ForEach(state.translations) { Text($0.id).tag(String?.some($0.id)) }
                    }.labelsHidden()
                }
                field("Output monitor") {
                    Picker("", selection: binding(id, \.target)) {
                        Text("None — watch it in Euthus only").tag("none")
                        Text("Floating window (testing)").tag("window")
                        ForEach(displays) { Text($0.name).tag("display:\($0.id)") }
                        Text("NDI Output").tag("ndi")
                    }.labelsHidden()
                }
                field("Output format") {
                    Picker("", selection: binding(id, \.format)) { ForEach(OutputFormat.all) { Text($0.label).tag($0) } }.labelsHidden()
                }
            }
            if state.outputConfig(id).layout == .audience {
            Toggle("Media backgrounds can replace this output's background", isOn: Binding(
                get: { state.outputConfig(id).mediaBackgrounds ?? true },
                set: { v in var c = state.outputConfig(id); c.mediaBackgrounds = v; state.outputs[id] = c }))
                .toggleStyle(.switch).font(.body)
            }
            if state.outputConfig(id).target == "ndi" {
                HStack {
                    Text("NDI source name").font(.body.weight(.medium))
                    TextField("", text: binding(id, \.ndiName)).textFieldStyle(.roundedBorder).frame(width: 260)
                }
            }
        }
        .padding(24).opacity(state.outputConfig(id).enabled ? 1 : 0.75)
        .overlay(alignment: .bottom) { Divider().overlay(UI.stroke) }
    }

    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content().frame(maxWidth: .infinity)
        }
    }

    private var ndiBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NDI").font(.title3.weight(.semibold))
            Text("Status: \(state.ndi.status)").font(.body)
            Text("Choose “NDI Output” as the monitor to send an output to OBS, vMix, ProPresenter and other NDI receivers. Themes with a transparent background send alpha, so a lower-third can be keyed over video. Euthus uses the NDI runtime installed on your Mac (free NDI Tools from ndi.video) and does not bundle it.")
                .font(.callout).foregroundStyle(UI.dim)
            HStack {
                Text("Runtime path (optional)").font(.callout)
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
                Text("Show a message across the top of every output — nursery calls, announcements, parking.").font(.body).foregroundStyle(UI.dim)
                TextEditor(text: $text).frame(height: 80).scrollContentBackground(.hidden).padding(6)
                    .background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Text("Hide after").font(.body)
                    Stepper(value: $seconds, in: 0...120, step: 2) { Text(seconds == 0 ? "stays until hidden" : "\(Int(seconds)) seconds") }
                    Spacer()
                    Button("Hide alert") { state.hideAlert() }.buttonStyle(PillButtonStyle()).disabled(state.alert == nil)
                    Button("Show alert") { state.showAlert(text, seconds: seconds) }.buttonStyle(.borderedProminent).disabled(text.isEmpty)
                }
                Divider().overlay(UI.stroke)
                HStack {
                    Text("Saved messages").font(.headline)
                    Spacer()
                    Button("Save current") { if !text.isEmpty { state.settings.alertPresets.append(text) } }.buttonStyle(PillButtonStyle()).disabled(text.isEmpty)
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

// MARK: - Help

struct HelpSheet: View {
    let close: () -> Void
    var body: some View {
        ModalFrame(title: "Get help", close: close) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    block("Getting started", "1. Press “Start transcribing” and allow Microphone access when macOS asks.\n2. Say a reference — “turn to John 3:16”, “Romans 8 28”, “second Timothy three sixteen”. It appears under Recent detections and, in Auto mode, goes straight to the screen.\n3. Quotes and paraphrases without a reference show up as suggestions with a percentage.\n4. Use Queue to line verses up in advance, and LIVE / BLACK / CLEAR to control what the congregation sees.")
                    block("Best audio: take a feed from the sound desk", "Detection is only as good as what Euthus hears. A room microphone picks up echo, music and the congregation; a feed from the mixer is clean.\n1. Connect a spare output on the mixer (an aux send or the record out) to a USB audio interface, and plug that into the Mac.\n2. Settings → Audio → Microphone: choose the USB interface.\n3. Settings → Audio → Test microphone, then adjust Input volume until the meter moves well without hitting the top.\n4. Press “Start transcribing”.\nAsk your sound team to send only the preacher's microphone to that output — not the band or the room.")
                    block("If nothing is being heard", "• Settings → Audio → Transcription engine should say Apple; it is the fastest and the most accurate on references.\n• Check the level meter beside “Live transcript” moves when you speak.\n• Open Settings → Audio → Test microphone, and pick the right microphone.\n• If macOS blocked access, open System Settings → Privacy & Security → Microphone and enable Euthus, then restart the app.\n• Settings → Data → Reveal log shows what the recognizer heard (~/Library/Logs/Euthus.log).")
                    block("Voice commands", "“next verse”, “previous verse”, “next chapter”, “clear screen”, “black screen”, “next slide”. Name a translation to switch to it — “switch to ESV”, “give me NIV”, “John 3:16 in NASB”, “put that in NIV”. After a chapter is on screen you can say “verse 9”, “from 8 onwards” or “chapter 42”. Add your own phrases in Settings → Audio.")
                    block("Keyboard", "→ / ↓ next verse (or slide) · ← / ↑ previous · Return go live with the highlighted verse · Esc clear the screen (in the search box, Esc just leaves the box) · ⌘↩ go live · 0–9 jump to that verse of the open chapter (type 1 then 2 quickly for verse 12) · L turn LIVE on or off · Tab switch the search box between reference and topic search · double-click a verse to put it on screen · shift-click to select a range · right-click a verse to add it to the queue.")
                    block("Searching", "Reference search (book icon): type “john 3:16” or just “jo” to pick a book; the chapter follows as you type. Topic search (quote icon, or press Tab): type a phrase or theme — “do not worry about tomorrow”, “God's love” — and matching verses appear as you type, by meaning and by exact words.")
                    block("Outputs & NDI", "Outputs (top right) lets you send up to four outputs to a window, a display, or NDI, each with its own theme and translation. NDI needs the free NDI Tools from ndi.video installed on this Mac.")
                    block("Remote control", "Settings → Remote control lets a phone, a Stream Deck (through Bitfocus Companion) or a lighting desk run Euthus over the church network. Scan the QR code shown there with a phone: it shows what the screen shows and runs the whole service (service items, typed or picked verses, translation, songs and slides, clear, blank, on air).")
                    block("Themes", "Themes opens the designer: drag the text box on the canvas, set alignment, fonts, size (Auto fits the verse to the box), background — colour, gradient, image or a looping video — panel and transition. Built-in themes duplicate automatically when you edit them. Use Export and Import to move themes between Macs.")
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
        ModalFrame(title: "Lexicon — original-language word study", close: close) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(lookup.isEmpty ? (verse?.label ?? "No verse selected") : "Lookup").font(.headline)
                    Spacer()
                    TextField("Look up a word (grace, peace, forgive…)", text: $lookup).textFieldStyle(.roundedBorder).frame(width: 300)
                }
                if entries.isEmpty {
                    Text("No key Greek or Hebrew words found for this text.").foregroundStyle(UI.dim)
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
                                Button("Show on screen") { state.showWord(e) }.buttonStyle(PillButtonStyle())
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
            Button("Enter licence…") { state.sheet = .licence }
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
        ModalFrame(title: "Euthus Pro", close: close) {
            VStack(alignment: .leading, spacing: 14) {
                if let l = state.licence {
                    Label("Pro is active", systemImage: "checkmark.seal.fill").font(.title3.weight(.semibold)).foregroundStyle(.green)
                    Text("Licensed to \(l.name) (\(l.email))").font(.body)
                    Text(l.expires.map { "Renews by \($0.formatted(date: .long, time: .omitted))." } ?? "Lifetime licence.").foregroundStyle(UI.dim)
                    Button("Remove licence from this Mac", role: .destructive) { Licence.saved = nil; state.licence = nil }
                } else {
                    Text("Pro adds up to four outputs (stage screen, ATEM lower third), NDI, linking two Macs, Indian-language listening, Ultimate Guitar import and sermon notes.")
                        .fixedSize(horizontal: false, vertical: true)
                    TextEditor(text: $key).font(.callout.monospaced()).frame(height: 90)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(failed ? Color.red : UI.stroke))
                    if failed { Text("That key isn't valid, or it has expired.").font(.callout).foregroundStyle(.red) }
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
                   : dl.problem ?? "Needed for Telugu: about \(TeluguASR.downloadMB) MB, downloaded once. Without it Euthus uses Apple's Telugu, which misses most references.") {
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
