import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType { static let anthem = UTType(exportedAs: "com.ratnakar.anthem.package") }

// MARK: - AppState: export, import, sync

extension AppState {
    func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.anthem]
        panel.message = "Choose an .anthem file to import."
        if panel.runModal() == .OK, let url = panel.url { openPackage(url) }
    }

    func openPendingFiles() {
        guard let url = AppDelegate.pendingFiles.first else { return }
        AppDelegate.pendingFiles.removeAll()
        openPackage(url)
    }

    func openPackage(_ url: URL) {
        Task {
            do {
                importing = try await Task.detached { try AnthemPackage.read(url) }.value
                sheet = .importPackage
            } catch { NSAlert(error: error).runModal() }
        }
    }

    /// Brings in the parts the operator ticked. Songs, decks and themes with the same id are replaced by the incoming copy;
    /// an incoming service replaces this Mac's service on that date. Nothing else is removed.
    func importPackage(_ p: AnthemPackage, content: Bool, formatting: Bool, settings takeSettings: Bool) {
        if content {
            library.songs = Self.applying(Dictionary(p.songs.map { ($0.id.uuidString, Optional($0)) }) { $1 }, to: library.songs) { $0.id.uuidString }
            library.decks = Self.applying(Dictionary(p.decks.map { ($0.id.uuidString, Optional($0)) }) { $1 }, to: library.decks) { $0.id.uuidString }
            library.plans.merge(p.plans) { $1 }
            library.planNames.merge(p.planNames) { $1 }
            // Open the (first) imported service so the operator sees it straight away.
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.calendar = Calendar.current; f.timeZone = .current
            if let key = p.plans.keys.sorted().first, let d = f.date(from: key) { planDate = d }
        }
        if formatting {
            if let t = p.themes {
                themes.custom = Self.applying(Dictionary(t.map { ($0.id, Optional($0)) }) { $1 }, to: themes.custom) { $0.id }
                themes.persist()
            }
            if let s = p.stage { settings.stage = s }
            if let l = p.logoFile { settings.logoFile = l }
            for (id, theme) in p.outputThemes ?? [:] where outputs[id] != nil && themes.all.contains(where: { $0.id == theme }) {
                outputs[id]?.themeID = theme
            }
        }
        if takeSettings, var s = p.settings {
            // This Mac keeps its own microphone, remote key, folders and look.
            s.remoteKey = settings.remoteKey; s.mediaFolder = settings.mediaFolder; s.logoFile = settings.logoFile
            s.stage = settings.stage; s.speech.deviceUID = settings.speech.deviceUID; s.speech.gainDB = settings.speech.gainDB
            // …and its own network and pad setup: a shared file must never open ports, link Macs or start pads here.
            s.link = settings.link; s.linkCode = settings.linkCode; s.remoteControl = settings.remoteControl
            s.oscPort = settings.oscPort; s.httpPort = settings.httpPort; s.oscTrusted = settings.oscTrusted
            s.padMIDI = settings.padMIDI; s.padMode = settings.padMode; s.padCC = settings.padCC; s.padOctave = settings.padOctave
            s.padFolder = settings.padFolder; s.padVolume = settings.padVolume; s.padOutputUID = settings.padOutputUID; s.padChannel = settings.padChannel
            settings = s
        }
    }

    func syncSnapshot() -> SyncSnapshot {
        SyncSnapshot(songs: Dictionary(library.songs.map { ($0.id.uuidString, $0) }) { a, _ in a },
                     decks: Dictionary(library.decks.map { ($0.id.uuidString, $0) }) { a, _ in a },
                     plans: library.plans, planNames: library.planNames,
                     themes: Dictionary(themes.custom.map { ($0.id, $0) }) { a, _ in a },
                     stage: settings.stage, logo: settings.logoFile, unloaded: library.failedToLoad)
    }

    func applySync(_ c: SyncChanges) {
        if !c.songs.isEmpty { library.songs = Self.applying(c.songs, to: library.songs) { $0.id.uuidString } }
        if !c.decks.isEmpty { library.decks = Self.applying(c.decks, to: library.decks) { $0.id.uuidString } }
        if !c.plans.isEmpty { var p = library.plans; for (k, v) in c.plans { p[k] = v }; library.plans = p }
        if !c.planNames.isEmpty { var n = library.planNames; for (k, v) in c.planNames { n[k] = v }; library.planNames = n }
        if !c.themes.isEmpty { themes.custom = Self.applying(c.themes, to: themes.custom) { $0.id }; themes.persist() }
        if let s = c.stage { settings.stage = s }
        if let l = c.logo { settings.logoFile = l.flatMap { $0.isEmpty ? nil : $0 } }
    }

    /// `list` with each changed entry replaced (nil = removed) in place; new ones go on the end.
    nonisolated static func applying<T>(_ changes: [String: T?], to list: [T], key: (T) -> String) -> [T] {
        var out: [T] = [], seen = Set<String>()
        for x in list {
            let k = key(x); seen.insert(k)
            if let c = changes[k] { if let v = c { out.append(v) } } else { out.append(x) }
        }
        for k in changes.keys.sorted() where !seen.contains(k) { if let v = changes[k] ?? nil { out.append(v) } }
        return out
    }
}

// MARK: - Export sheet

struct ExportSheet: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var everything = false
    @State private var formatting = false
    @State private var settings = false
    @State private var busy = false
    @State private var error: String?

    private var key: String { ServicePlan.key(state.planDate) }
    private var serviceName: String {
        state.library.planNames[key].map { "\($0) (\(state.planDate.formatted(date: .abbreviated, time: .omitted)))" }
            ?? state.planDate.formatted(date: .complete, time: .omitted)
    }
    private var summary: String {
        let p = AnthemPackage.make(state, date: everything ? nil : key, formatting: false, settings: false)
        let items = p.plans.values.reduce(0) { $0 + $1.count }
        func n(_ c: Int, _ w: String) -> String { "\(c) \(w)\(c == 1 ? "" : "s")" }
        return everything ? "\(n(p.plans.count, "service")) · \(n(p.songs.count, "song")) · \(n(p.decks.count, "slide deck"))"
            : "\(n(items, "item")) · \(n(p.songs.count, "song")) · \(n(p.decks.count, "slide deck")), with media"
    }

    var body: some View {
        ModalFrame(title: "Export", close: close) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $everything) {
                    Text("This service: \(serviceName)").tag(false)
                    Text("Everything").tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
                Text(summary).font(.callout).foregroundStyle(UI.dim)
                Divider()
                Toggle("Include themes, stage screen and logo", isOn: $formatting)
                Toggle("Include settings", isOn: $settings)
                if let error { Text(error).font(.callout).foregroundStyle(.red) }
                HStack {
                    Text("Open the file on the other Mac to import it.").font(.callout).foregroundStyle(UI.dim)
                    Spacer()
                    Button("Cancel", action: close)
                    Button(busy ? "Exporting…" : "Export…", action: export).buttonStyle(.borderedProminent).disabled(busy)
                }
            }
            .padding(24)
        }
    }

    private func export() {
        let p = AnthemPackage.make(state, date: everything ? nil : key, formatting: formatting, settings: settings)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.anthem]
        let name = everything ? "Anthem library" : (state.library.planNames[key] ?? "Service") + " " + key
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + ".anthem"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true; error = nil
        Task {
            do {
                try await Task.detached { try p.write(to: url) }.value
                NSWorkspace.shared.activateFileViewerSelecting([url])
                close()
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

// MARK: - Import sheet

struct ImportSheet: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var content = true
    @State private var formatting = true
    @State private var settings = false

    var body: some View {
        ModalFrame(title: "Import", close: close) {
            if let p = state.importing {
                VStack(alignment: .leading, spacing: 14) {
                    Text("From \(p.from)").font(.headline)
                    if p.hasContent {
                        Toggle(isOn: $content) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Services, songs and slides")
                                Text(contentDetail(p)).font(.callout).foregroundStyle(UI.dim).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if p.hasFormatting {
                        Toggle(isOn: $formatting) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Formatting")
                                Text("\(p.themes?.count ?? 0) themes, stage screen\(p.logoFile != nil ? ", logo" : ""), and which theme each output uses")
                                    .font(.callout).foregroundStyle(UI.dim)
                            }
                        }
                    }
                    if p.settings != nil {
                        Toggle(isOn: $settings) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Settings")
                                Text("Replaces scripture, listening and voice command settings. Screens and microphone are kept.")
                                    .font(.callout).foregroundStyle(UI.dim).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if !p.hasContent && !p.hasFormatting && p.settings == nil { Text("This file is empty.").foregroundStyle(UI.dim) }
                    HStack {
                        Spacer()
                        Button("Cancel", action: close)
                        Button("Import") {
                            state.importPackage(p, content: content && p.hasContent, formatting: formatting && p.hasFormatting, settings: settings)
                            close()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!(content && p.hasContent) && !(formatting && p.hasFormatting) && !(settings && p.settings != nil))
                    }
                }
                .padding(24)
            }
        }
    }

    private func contentDetail(_ p: AnthemPackage) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let services = p.plans.keys.sorted().map { k in
            p.planNames[k] ?? f.date(from: k).map { $0.formatted(date: .abbreviated, time: .omitted) } ?? k
        }
        var lines = ["\(services.count == 1 ? "Service" : "\(services.count) services"): \(services.prefix(4).joined(separator: ", "))\(services.count > 4 ? "…" : "")",
                     "\(p.songs.count) songs · \(p.decks.count) slide decks"]
        let replaced = p.plans.keys.filter { !(state.library.plans[$0] ?? []).isEmpty && state.library.plans[$0] != p.plans[$0] }
        if !replaced.isEmpty { lines.append("Replaces your service on \(replaced.sorted().joined(separator: ", ")).") }
        let mine = Set(state.library.songs.map(\.id)).union(state.library.decks.map(\.id))
        let updated = (p.songs.map(\.id) + p.decks.map(\.id)).filter(mine.contains).count
        if updated > 0 { lines.append("Updates \(updated) song\(updated == 1 ? "" : "s") or deck\(updated == 1 ? "" : "s") you already have.") }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Settings tab

struct SyncSettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Sync folder", detail: state.sync.folder?.path ?? "Share songs, slides, services and themes across Macs.",
                       info: """
                       1. Create a folder in iCloud Drive and choose it here.
                       2. In Finder, Control-click the folder, choose Share › Share Folder, and invite the other Apple ID. Dropbox or Google Drive also work.
                       3. On the other Mac, accept and choose the same folder in Anthem.
                       If both Macs edit the same song, the later edit wins. Settings, screens and microphones stay separate.
                       """) {
                HStack {
                    if state.sync.folder != nil { Button("Stop Syncing") { state.sync.use(nil) }.buttonStyle(PillButtonStyle()) }
                    Button("Choose…", action: choose).buttonStyle(PillButtonStyle())
                }
            }
            if state.sync.folder != nil, !state.sync.status.isEmpty {
                Text(state.sync.status).font(.callout).foregroundStyle(UI.dim)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 12)
            }
            SettingRow(title: "Export or import", detail: "Move a service or your whole library as an .anthem file.") {
                HStack {
                    Button("Import…") { state.chooseImport() }.buttonStyle(PillButtonStyle())
                    Button("Export…") { state.sheet = .export }.buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        panel.message = "Choose a folder shared with the other Mac."
        if panel.runModal() == .OK, let url = panel.url { state.sync.use(url) }
    }
}
