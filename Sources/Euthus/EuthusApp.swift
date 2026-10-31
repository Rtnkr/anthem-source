import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // A stale "window was closed" state from an earlier run must never leave the app with no window.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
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

    init() { Migration.fromVerseCast() }      // before AppState is created, so it reads the carried-over settings

    var body: some Scene {
        Window("Euthus", id: "operator") {
            MainView()
                .environmentObject(state)
                .frame(minWidth: 1280, minHeight: 760)
        }
        .defaultSize(width: 1500, height: 900)
    }
}
