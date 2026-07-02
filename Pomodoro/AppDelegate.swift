import AppKit
import Combine

/// Wires the pieces together and hides the Dock icon. Owns the singletons for
/// the app's lifetime.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings.shared
    let store = SessionStore()
    let notifications = NotificationService.shared
    let overtimePopup = OvertimePopupController()
    lazy var engine = TimerEngine(settings: settings)
    lazy var monitor = ActivityMonitor(settings: settings)
    private var statusController: StatusItemController?
    private var cancellables = Set<AnyCancellable>()
    /// When the engine last entered `.idle`. Used to require a brief grace period
    /// before auto-start-on-activity kicks in, so the very click/keypress that put
    /// us into `.idle` (e.g. pressing Reset) doesn't itself immediately restart focus.
    private var idleSince: Date?
    private let autoStartGrace: TimeInterval = 2

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Don't spin up UI / monitors / notifications inside the unit-test host.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }

        NSApp.setActivationPolicy(.accessory) // menu-bar only, no Dock icon
        notifications.requestAuthorization()

        // Route engine side effects to notifications + history.
        engine.onEffect = { [weak self] effect in
            guard let self else { return }
            switch effect {
            case .focusStarted:
                break
            case .focusAutoStarted:
                self.notifications.focusAutoStarted()
            case .overtimeReminder(let count, let elapsed):
                self.notifications.overtimeReminder(count: count)
                self.overtimePopup.show(
                    elapsedText: "+" + TimerEngine.format(elapsed),
                    onTakeBreak: { [weak self] in self?.engine.takeABreak() },
                    onDismiss: {}
                )
            case .breakStarted:
                self.notifications.breakStarted()
            case .recordSession(let record):
                self.store.append(record)
            }
        }

        // Route presence changes into the state machine. Both idle-return and
        // screen-unlock funnel through `userReturned`, which auto-starts focus
        // (and notifies, via `.focusAutoStarted`) once the break has run its course.
        monitor.onIdle = { [weak self] date in self?.engine.userWentIdle(now: date) }
        monitor.onActive = { [weak self] date in self?.engine.userReturned(now: date) }

        // No session running, but the user just started typing/clicking → auto-start
        // a focus session (the effect handler above notifies).
        monitor.onActivityPulse = { [weak self] date in
            guard let self, self.engine.state == .idle,
                  let idleSince = self.idleSince,
                  date.timeIntervalSince(idleSince) >= self.autoStartGrace else { return }
            self.engine.startFocus(now: date, autoStarted: true)
        }

        // Close the overtime popup the moment we leave overtime for any reason
        // (stepping away, a manual pause from the menu, etc), and track how long
        // we've been idle for the auto-start grace period above.
        engine.$state
            .removeDuplicates()
            .sink { [weak self] state in
                guard let self else { return }
                if state != .overtime { self.overtimePopup.close() }
                self.idleSince = (state == .idle) ? Date() : nil
            }
            .store(in: &cancellables)

        statusController = StatusItemController(engine: engine, settings: settings, store: store)
        monitor.start()
        engine.activate() // begin the 1 Hz ticker; stays idle until the user presses Start
    }
}
