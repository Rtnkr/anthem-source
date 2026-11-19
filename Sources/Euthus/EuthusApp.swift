import AppKit
import Sparkle
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // A stale "window was closed" state from an earlier run must never leave the app with no window.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    /// .euthus files Finder asked us to open; AppState takes them (it may not exist yet at launch).
    static let openFiles = Notification.Name("EuthusOpenFiles")
    @MainActor static var pendingFiles: [URL] = []
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { Self.pendingFiles += urls.filter { $0.pathExtension.lowercased() == "euthus" } }
        NotificationCenter.default.post(name: Self.openFiles, object: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldSaveApplicationState(_ sender: NSApplication) -> Bool { false }
    func applicationShouldRestoreApplicationState(_ sender: NSApplication) -> Bool { false }
}

/// The app used to be called VerseCast (bundle id com.ratnakar.versecast). Carry its saved settings across, once.
enum Migration {
    static func fromVerseCast() {
        let new = UserDefaults.standard
        guard ProcessInfo.processInfo.environment["VC_SNAP"] == nil,       // test runs must never adopt the real configuration
              new.data(forKey: "settings-v2") == nil,
              let old = new.persistentDomain(forName: "com.ratnakar.versecast") else { return }
        for (key, value) in old where new.object(forKey: key) == nil { new.set(value, forKey: key) }
        Log.write("carried the saved VerseCast settings over to Euthus")
    }
}

@main
struct EuthusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()
    /// Checks the appcast (SUFeedURL in Info.plist) on launch and offers the download; updates are verified with SUPublicEDKey.
    // Test runs (VC_SNAP) never check for updates: Sparkle's prompt window stalled them before the window appeared.
    private let updater = SPUStandardUpdaterController(startingUpdater: ProcessInfo.processInfo.environment["VC_SNAP"] == nil,
                                                       updaterDelegate: nil, userDriverDelegate: nil)

    init() { Migration.fromVerseCast() }      // before AppState is created, so it reads the carried-over settings

    var body: some Scene {
        Window("Euthus", id: "operator") {
            MainView()
                .environmentObject(state)
                .tint(.blue)   // the app's own accent: a red system accent would make selection look "on air"
                .frame(minWidth: 1180, minHeight: 720)
        }
        .defaultSize(width: 1500, height: 900)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: updater.updater)
                if AppState.proEnforced { Button(state.isPro ? "Euthus Pro" : "Enter Pro Licence…") { state.sheet = .licence } }
            }
            CommandMenu("Output") {
                Button("Show Selected") { state.showPreview() }.keyboardShortcut(.return, modifiers: .command).disabled(state.preview == nil && state.takePreviewSlide == nil)
                Button(state.outputsLive ? "Switch to Preview" : "Go On Air") { state.outputsLive.toggle() }.keyboardShortcut("l")
                Button(state.blackout ? "Unblank Screen" : "Blank Screen") { state.blackout.toggle() }.keyboardShortcut("b")
                Button(state.cleared ? "Show Text Again (⌘C)" : "Clear Text (⌘C)") { state.toggleClear() }.keyboardShortcut("k").disabled(state.live == nil)
                Divider()
                Button(state.timerStart == nil ? "Start Timer" : "Restart Timer") { state.timerStart = Date() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Stop Timer") { state.timerStart = nil }.disabled(state.timerStart == nil).keyboardShortcut("r", modifiers: [.command, .shift, .option])
                Divider()
                Button("Next Verse") { state.step(1) }.keyboardShortcut("]")
                Button("Previous Verse") { state.step(-1) }.keyboardShortcut("[")
                Divider()
                Button("Alerts…") { state.sheet = .alerts }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Output Settings…") { state.sheet = .outputs }
                Button("Lexicon…") { state.sheet = .lexicon }.disabled(!state.settings.wordStudy)
            }
            CommandGroup(after: .saveItem) {
                Button("Export…") { state.sheet = .export }
                Button("Import…") { state.chooseImport() }
            }
            CommandGroup(after: .sidebar) {
                Button(state.showInspector ? "Hide Inspector" : "Show Inspector") { state.showInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
            CommandGroup(before: .windowList) { ToolWindowCommands() }
            CommandGroup(replacing: .help) { Button("Euthus Help") { state.sheet = .help }.keyboardShortcut("?", modifiers: .command) }
        }

        Settings { SettingsView().environmentObject(state) }

        Window("Studio", id: "studio") {
            SermonsView().environmentObject(state).frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1100, height: 720)

        Window("Theme Designer", id: "themes") {
            ThemeDesignerView().environmentObject(state).frame(minWidth: 1000, minHeight: 640)
        }
        .defaultSize(width: 1240, height: 780)
    }
}

/// Menu items that open the tool windows; a Window scene keeps one instance, so reopening just brings it forward.
struct ToolWindowCommands: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Studio") { openWindow(id: "studio") }.keyboardShortcut("s", modifiers: [.command, .shift])
        Button("Theme Designer") { openWindow(id: "themes") }.keyboardShortcut("t", modifiers: [.command, .shift])
        Divider()
    }
}

/// "Check for Updates…" in the Euthus menu; disabled while Sparkle is already busy.
struct CheckForUpdatesButton: View {
    let updater: SPUUpdater
    @State private var canCheck = false
    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!canCheck)
            .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}
