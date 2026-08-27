import Foundation
import Combine
import ServiceManagement

/// User-configurable settings, persisted in `UserDefaults`.
///
/// All durations are stored in **seconds** (as `TimeInterval`) so the same
/// controls work for both real-world minutes and the short values used when
/// testing the flow by hand.
final class AppSettings: ObservableObject, TimerSettings {
    static let shared = AppSettings()

    private enum Key {
        static let focus = "focusDuration"
        static let breakD = "breakDuration"
        static let idle = "idleThreshold"
        static let reset = "resetThreshold"
        static let overtime = "overtimeReminderInterval"
    }

    private let defaults: UserDefaults

    @Published var focusDuration: TimeInterval { didSet { defaults.set(focusDuration, forKey: Key.focus) } }
    @Published var breakDuration: TimeInterval { didSet { defaults.set(breakDuration, forKey: Key.breakD) } }
    @Published var idleThreshold: TimeInterval { didSet { defaults.set(idleThreshold, forKey: Key.idle) } }
    @Published var resetThreshold: TimeInterval { didSet { defaults.set(resetThreshold, forKey: Key.reset) } }
    @Published var overtimeReminderInterval: TimeInterval { didSet { defaults.set(overtimeReminderInterval, forKey: Key.overtime) } }

    /// Whether the app registers itself as a macOS login item. `SMAppService`
    /// (not `UserDefaults`) is the source of truth here, since the system
    /// owns this registration; this property just mirrors and toggles it.
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do {
                if launchAtLogin {
                    if SMAppService.mainApp.status != .enabled {
                        try SMAppService.mainApp.register()
                    }
                } else if SMAppService.mainApp.status != .notRegistered {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        focusDuration = defaults.value(forKey: Key.focus) as? TimeInterval ?? 25 * 60
        breakDuration = defaults.value(forKey: Key.breakD) as? TimeInterval ?? 5 * 60
        idleThreshold = defaults.value(forKey: Key.idle) as? TimeInterval ?? 2 * 60
        resetThreshold = defaults.value(forKey: Key.reset) as? TimeInterval ?? 5 * 60
        overtimeReminderInterval = defaults.value(forKey: Key.overtime) as? TimeInterval ?? 3 * 60
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
