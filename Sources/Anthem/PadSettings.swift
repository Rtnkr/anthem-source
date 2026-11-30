import AppKit
import SwiftUI

/// Pads: Anthem plays them itself (a built-in warm pad, or the operator's own recordings) to any output, such as a mixer's
/// USB channels, or sends the key to any DAW (Logic Pro, Ableton Live, MainStage…) over MIDI.
struct PadSettings: View {
    @EnvironmentObject var state: AppState
    private var mode: String { state.settings.padMode }
    private var playsHere: Bool { mode == "builtin" || mode == "files" }

    var body: some View {
        SettingRow(title: "Pads", detail: "Plays a pad in the key of the song on screen, and fades to the next song's key.",
                   info: "A song without a key set takes its key from its chords. With linked Macs, turn this on only on the Mac that should make the sound.") {
            Toggle("", isOn: $state.settings.padMIDI).labelsHidden().toggleStyle(.switch)
        }
        SettingRow(title: "Pad sound", detail: modeDetail) {
            Picker("", selection: $state.settings.padMode) {
                Text("Built-in warm pad").tag("builtin")
                Text("My pad recordings").tag("files")
                Divider()
                Text("DAW: held note").tag("note")
                Text("DAW: Program Change").tag("program")
                Text("Logic: Solo per key").tag("cc")
            }
            .labelsHidden().frame(width: 200)
        }
        if mode == "files" {
            SettingRow(title: "Pad recordings", detail: filesDetail) {
                Button("Choose Folder…") { chooseFolder() }
            }
        }
        if playsHere {
            SettingRow(title: "Sound goes to", detail: "Pick your mixer's USB connection (e.g. Soundcraft) and the channels its pad input listens on, or this Mac's output.") {
                HStack {
                    Picker("", selection: $state.settings.padOutputUID) {
                        Text("This Mac's sound output").tag(String?.none)
                        ForEach(AudioDevices.outputs()) { d in Text(d.name).tag(Optional(d.uid)) }
                    }
                    .labelsHidden().frame(width: 200).accessibilityLabel("Pad output device")
                    Picker("", selection: $state.settings.padChannel) {
                        ForEach(Array(stride(from: 0, to: max(channelCount - 1, 1), by: 2)), id: \.self) { c in Text("Ch \(c + 1)-\(c + 2)").tag(c) }
                    }
                    .labelsHidden().frame(width: 90).accessibilityLabel("Pad output channels")
                }
            }
            SettingRow(title: "Pad volume", detail: "\(Int(state.settings.padVolume * 100))%") {
                Slider(value: $state.settings.padVolume, in: 0...1).frame(width: 200).accessibilityLabel("Pad volume")
            }
        } else if mode == "note" {
            SettingRow(title: "Note octave", detail: "Root note C\(state.settings.padOctave) … B\(state.settings.padOctave), held until the next song.") {
                Stepper("Octave \(state.settings.padOctave)", value: $state.settings.padOctave, in: 0...6)
            }
        } else if mode == "cc" {
            SettingRow(title: "First controller", detail: "Controller \(state.settings.padCC) = C … \(state.settings.padCC + 11) = B (127 on, 0 off).") {
                Stepper("CC \(state.settings.padCC)", value: $state.settings.padCC, in: 0...116)
            }
        }
        SettingRow(title: "Test the pads", detail: testDetail + state.padStatus) {
            HStack(spacing: 4) {
                ForEach(Array(PadPlayer.names.enumerated()), id: \.offset) { i, n in
                    Button(n) { state.padTest(i) }.controlSize(.small).accessibilityLabel("Test pad in \(n)")
                }
                Button("Stop") { state.stopPad() }.controlSize(.small)
            }
        }
    }

    private var testDetail: String {
        playsHere ? "Click a key to hear it. " : mode == "cc" ? "One click flips that key on/off for 8 seconds, so you can switch to Logic and teach it. " : "Click a key to send it. "
    }

    private var channelCount: Int {
        state.settings.padOutputUID.flatMap { uid in AudioDevices.outputs().first { $0.uid == uid } }.map { AudioDevices.outputChannelCount($0.id) } ?? 2
    }

    private var modeDetail: String {
        switch mode {
        case "builtin": "Anthem plays a soft pad (root, fifth and octave) itself. No other app needed."
        case "files": "Anthem plays your own pad recordings, one file per key, e.g. “C.wav”, “Pad C#.m4a”, “Db pad.aif”."
        case "note": "Any DAW (Logic Pro, Ableton Live, MainStage…): choose “Anthem” as the MIDI input of a pad instrument."
        case "program": "MainStage, or any DAW with patches: Program Change 0 = C … 11 = B. Choose “Anthem” as the MIDI input."
        default: "Logic Pro drone tracks: each key's controller is learned onto that track's Solo button."
        }
    }

    private var filesDetail: String {
        guard let folder = state.settings.padFolder else { return "No folder chosen yet." }
        let found = PadPlayer.files(in: URL(fileURLWithPath: folder))
        let missing = PadPlayer.names.enumerated().filter { found[$0.offset] == nil }.map(\.element)
        let name = URL(fileURLWithPath: folder).lastPathComponent
        return missing.isEmpty ? "\(name): all 12 keys found." : "\(name): \(12 - missing.count) of 12 keys found. Missing: \(missing.joined(separator: ", "))."
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the folder with your pad recordings (one file per key)."
        if panel.runModal() == .OK, let url = panel.url { state.settings.padFolder = url.path }
    }
}
