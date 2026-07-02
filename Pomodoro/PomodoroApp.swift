import SwiftUI

@main
struct PomodoroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The primary UI lives in the menu-bar popover (see StatusItemController).
        // This Settings scene also exposes the same view via the standard ⌘, path.
        Settings {
            SettingsView()
                .environmentObject(appDelegate.engine)
                .environmentObject(appDelegate.settings)
                .environmentObject(appDelegate.store)
        }
    }
}
