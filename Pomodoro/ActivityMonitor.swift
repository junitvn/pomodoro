import Foundation
import AppKit
import IOKit

/// Detects when the user steps away from and returns to the machine.
///
/// - **Idle**: polls the HID idle time (seconds since the last input event) at
///   1 Hz via IOKit's `IOHIDSystem`. Read-only — needs no Accessibility or Input
///   Monitoring permission.
/// - **Lock/unlock**: `DistributedNotificationCenter` observing the (undocumented
///   but stable) `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`.
/// - **Backstop**: `NSWorkspace` sleep/wake, since a locked-and-asleep Mac can stop
///   delivering input events.
///
/// Emits `onIdle` / `onActive` with the wall-clock timestamp of the transition.
///
/// Also emits `onActivityPulse` on every poll where fresh input was just seen —
/// used by the app to auto-start a focus session the moment the user starts
/// working while no session is running.
final class ActivityMonitor: NSObject {
    private let settings: TimerSettings

    var onIdle: ((Date) -> Void)?
    var onActive: ((Date) -> Void)?
    var onActivityPulse: ((Date) -> Void)?

    /// Idle time below this counts as "input just happened". Slightly wider than
    /// the 1 Hz poll interval so no pulse is missed between polls.
    private let recentActivityWindow: TimeInterval = 1.5

    private var timer: Timer?
    /// True between an emitted `onIdle` and the matching `onActive` — debounces polling.
    private var isAway = false
    /// True while the screen is locked; idle polling is paused (idle time is unreliable then).
    private var screenLocked = false

    init(settings: TimerSettings) {
        self.settings = settings
    }

    func start() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenDidLock),
                        name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenDidUnlock),
                        name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(willSleep),
                       name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake),
                       name: NSWorkspace.didWakeNotification, object: nil)

        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Polling

    private func poll() {
        guard !screenLocked else { return } // lock/unlock handled by the event observers
        let idle = Self.systemIdleSeconds()
        let now = Date()
        if !isAway, idle >= settings.idleThreshold {
            markAway(at: now)
        } else if isAway, idle < settings.idleThreshold {
            markActive(at: now)
        }
        if idle < recentActivityWindow {
            onActivityPulse?(now)
        }
    }

    private func markAway(at date: Date) {
        guard !isAway else { return }
        isAway = true
        onIdle?(date)
    }

    private func markActive(at date: Date) {
        guard isAway else { return }
        isAway = false
        onActive?(date)
    }

    // MARK: - Lock / sleep observers

    @objc private func screenDidLock() {
        screenLocked = true
        markAway(at: Date()) // locking is an immediate step-away, regardless of idle time
    }

    @objc private func screenDidUnlock() {
        screenLocked = false
        markActive(at: Date())
    }

    @objc private func willSleep() {
        markAway(at: Date())
    }

    @objc private func didWake() {
        // If the screen is locked we wait for the unlock event; otherwise idle
        // polling will detect the user's return on the next input event.
    }

    // MARK: - IOKit idle time

    /// Seconds since the last HID (mouse/keyboard) input event, system-wide.
    static func systemIdleSeconds() -> TimeInterval {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOHIDSystem"),
                                           &iterator) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iterator) }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return 0 }
        defer { IOObjectRelease(entry) }

        var unmanagedProps: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &unmanagedProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = unmanagedProps?.takeRetainedValue() as? [String: Any],
              let idleNanos = props["HIDIdleTime"] as? NSNumber else { return 0 }

        return idleNanos.doubleValue / 1_000_000_000.0
    }
}
