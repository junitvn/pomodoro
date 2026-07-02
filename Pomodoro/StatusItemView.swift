import AppKit
import SwiftUI
import Combine

/// Owns the `NSStatusItem` (menu-bar entry) and the popover.
///
/// We use `NSStatusItem` directly rather than SwiftUI's `MenuBarExtra` because
/// the title must render in **red** during overtime, which requires an
/// `attributedTitle` — `MenuBarExtra` renders its label as a monochrome template.
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let engine: TimerEngine
    private var cancellables = Set<AnyCancellable>()

    init(engine: TimerEngine, settings: AppSettings, store: SessionStore) {
        self.engine = engine
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 340, height: 520)
        popover.contentViewController = NSHostingController(
            rootView: SettingsView()
                .environmentObject(engine)
                .environmentObject(settings)
                .environmentObject(store)
        )

        if let button = statusItem.button {
            button.action = #selector(togglePopover)
            button.target = self
        }

        // Keep the menu-bar title in sync with the engine's published state.
        engine.$displayText
            .combineLatest(engine.$isOvertime)
            .receive(on: RunLoop.main)
            .sink { [weak self] text, overtime in
                self?.render(text: text, overtime: overtime)
            }
            .store(in: &cancellables)
    }

    private func render(text: String, overtime: Bool) {
        guard let button = statusItem.button else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: overtime ? NSColor.systemRed : NSColor.labelColor,
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        ]
        button.attributedTitle = NSAttributedString(string: text, attributes: attributes)
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
