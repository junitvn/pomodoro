import AppKit
import SwiftUI

/// A large, center-of-screen reminder shown the moment focus turns into
/// overtime, and again every `overtimeReminderInterval` for as long as the
/// user keeps working past their target. Complements the notification+sound
/// reminder — this one is much harder to miss since it can't be swiped away
/// by Notification Center settings and grabs focus.
final class OvertimePopupController {
    private var window: NSWindow?

    func show(elapsedText: String,
             onTakeBreak: @escaping () -> Void,
             onDismiss: @escaping () -> Void) {
        close() // replace any popup already on screen

        let view = OvertimePopupView(
            elapsedText: elapsedText,
            onTakeBreak: { [weak self] in onTakeBreak(); self?.close() },
            onDismiss: { [weak self] in onDismiss(); self?.close() }
        )
        let hosting = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: hosting)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.setContentSize(NSSize(width: 440, height: 320))
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }

    /// Closes the popup, if one is showing. Called on Dismiss/Take a Break,
    /// and by the app whenever the engine leaves `.overtime` for any reason
    /// (stepping away, a manual pause from the menu, etc).
    func close() {
        window?.close()
        window = nil
    }
}

private struct OvertimePopupView: View {
    let elapsedText: String
    let onTakeBreak: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.system(size: 56))
                .foregroundStyle(.red)
            Text("Time's up!")
                .font(.system(size: 32, weight: .bold))
            Text("You've been working \(elapsedText) past your focus target.")
                .font(.title3)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Button("Dismiss", action: onDismiss)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                Button("Take a Break", action: onTakeBreak)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
        .padding(40)
        .frame(width: 440, height: 320)
    }
}
