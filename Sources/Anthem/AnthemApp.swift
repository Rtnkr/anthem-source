import AppKit
import Sparkle
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // A stale "window was closed" state from an earlier run must never leave the app with no window.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        // macOS adds "Ask Siri" (and Writing Tools) to right-click menus; in an operator's plan they're only clutter.
        // It can add them before or after the menu starts tracking, so both moments are watched.
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didAddItemNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                // Right-click menus only: they have no parent menu; the menu bar's menus (Edit › Writing Tools) are left alone.
                guard let menu = note.object as? NSMenu, menu.supermenu == nil, menu !== NSApp.mainMenu else { return }
                MainActor.assumeIsolated { DispatchQueue.main.async { Self.dropSystemItems(menu) } }
            }
        }
    }

    @MainActor static func isSystemItem(_ item: NSMenuItem) -> Bool {
        let action = item.action.map(NSStringFromSelector)?.lowercased() ?? ""
        return item.title.localizedCaseInsensitiveContains("siri") || action.contains("siri")
            || (item.identifier?.rawValue.lowercased().contains("siri") ?? false)
            || item.title == "Writing Tools" || action.contains("writingtools")
    }

    @MainActor static func dropSystemItems(_ menu: NSMenu) {
        if #available(macOS 15.2, *) { menu.automaticallyInsertsWritingToolsItems = false }
        let found = menu.items.filter(isSystemItem)
        guard !found.isEmpty else { return }
        Log.write("context menu: removed \(found.map { "\($0.title) [\($0.action.map(NSStringFromSelector) ?? "-")]" })")
        found.forEach(menu.removeItem)
        // A separator left at the top or bottom after the removal.
        while menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
    }

    /// .anthem files Finder asked us to open; AppState takes them (it may not exist yet at launch).
    static let openFiles = Notification.Name("AnthemOpenFiles")
    @MainActor static var pendingFiles: [URL] = []
    func application(_ application: NSApplication, open urls: [URL]) {
        // .euthus: files exported before the rename.
        MainActor.assumeIsolated { Self.pendingFiles += urls.filter { ["anthem", "euthus"].contains($0.pathExtension.lowercased()) } }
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
        Log.write("carried the saved VerseCast settings over to Anthem")
    }
}

@main
struct AnthemApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()
    /// Checks the appcast (SUFeedURL in Info.plist) on launch and offers the download; updates are verified with SUPublicEDKey.
    // Test runs (VC_SNAP) never check for updates: Sparkle's prompt window stalled them before the window appeared.
    private let updater = SPUStandardUpdaterController(startingUpdater: ProcessInfo.processInfo.environment["VC_SNAP"] == nil,
                                                       updaterDelegate: nil, userDriverDelegate: nil)

    init() {
        Migration.fromVerseCast()      // before AppState is created, so it reads the carried-over settings
        // Sparkle's own schedule is once a day; the operator wants to be asked at every opening. Must directly follow the updater's start.
        if ProcessInfo.processInfo.environment["VC_SNAP"] == nil, updater.updater.automaticallyChecksForUpdates { updater.updater.checkForUpdatesInBackground() }
    }

    var body: some Scene {
        Window("Anthem", id: "operator") {
            MainView()
                .environmentObject(state)
                .environmentObject(state.speech)
                .tint(.blue)   // the app's own accent: a red system accent would make selection look "on air"
                .frame(minWidth: 1180, minHeight: 720)
        }
        .defaultSize(width: 1500, height: 900)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: updater.updater)
                if AppState.proEnforced { Button(state.isPro ? "Anthem Pro" : "Enter Pro Licence…") { state.sheet = .licence } }
            }
            CommandMenu("Output") {
                Button("Show Selected") { state.showPreview() }.keyboardShortcut(.return, modifiers: .command).disabled(state.preview == nil && state.takePreviewSlide == nil)
                Button(state.outputsLive ? "Switch to Preview" : "Go On Air") { state.outputsLive.toggle() }.keyboardShortcut("l")
                Button(state.blackout ? "Unblank Screen" : "Blank Screen") { state.blackout.toggle() }.keyboardShortcut("b")
                Button(state.cleared ? "Show Text" : "Clear Text") { state.toggleClear() }.keyboardShortcut("k").disabled(state.live == nil)
                Divider()
                Button(state.timerStart == nil ? "Start Timer" : "Restart Timer") { state.timerLength = nil; state.timerStart = Date() }     // counts up from now, not an old cue's countdown.keyboardShortcut("r", modifiers: [.command, .shift])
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
            CommandGroup(replacing: .help) {
                Button("Anthem Help") { state.sheet = .help }.keyboardShortcut("?", modifiers: .command)
                Button("Licence & Acknowledgements") { state.sheet = .legal }
            }
        }

        Settings { SettingsView().environmentObject(state).environmentObject(state.speech) }

        Window("Studio", id: "studio") {
            SermonsView().environmentObject(state).environmentObject(state.speech).frame(minWidth: 900, minHeight: 600)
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

/// "Check for Updates…" in the Anthem menu; disabled while Sparkle is already busy.
struct CheckForUpdatesButton: View {
    let updater: SPUUpdater
    @State private var canCheck = false
    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!canCheck)
            .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}
