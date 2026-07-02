import Foundation
import Combine

/// Configuration the engine reads. `AppSettings` conforms in production; tests
/// supply a lightweight mock so the engine stays free of `UserDefaults`.
protocol TimerSettings: AnyObject {
    var focusDuration: TimeInterval { get }
    var breakDuration: TimeInterval { get }
    var idleThreshold: TimeInterval { get }
    var resetThreshold: TimeInterval { get }
    var overtimeReminderInterval: TimeInterval { get }
}

/// The states of the Pomodoro machine.
enum SessionState: String {
    /// No session running. Also the state right after launch — the app no
    /// longer auto-starts a focus session; the user presses Start.
    case idle
    /// Counting down toward the focus target.
    case focus
    /// Focus target passed; counting up. Rendered red.
    case overtime
    /// Manually paused via the UI's play/pause control. Distinct from
    /// `onBreak`, which is triggered automatically by stepping away.
    case paused
    /// User stepped away (idle or locked). A break countdown is running while we
    /// wait to learn — on their return — whether this was a short blip or a real break.
    case onBreak
}

/// Side effects the engine wants performed. The app wires these to
/// `NotificationService` / `SessionStore`; tests capture them for assertions.
enum TimerEffect: Equatable {
    /// Focus started because the user pressed Start (or the "Start Focus" action).
    case focusStarted
    /// Focus started with no direct user action — the break ended (with the user
    /// present, or on their return after it had already ended), or the user started
    /// working while idle. The app notifies "Pomodoro started" for these.
    case focusAutoStarted
    /// `elapsed` is how long the user has been in overtime when this reminder fires.
    case overtimeReminder(count: Int, elapsed: TimeInterval)
    case breakStarted
    case recordSession(SessionRecord)
}

/// The Pomodoro state machine.
///
/// Pure logic: it performs no system calls. Time enters only through `now:`
/// parameters, and all timing is recomputed from wall-clock timestamps (never
/// accumulated ticks) so it stays correct across sleep/wake. The 1 Hz ticker
/// created in `activate()` is the only concession to the runtime and is never
/// started by the unit tests, which drive `tick(now:)` directly.
final class TimerEngine: ObservableObject {
    private let settings: TimerSettings

    // MARK: Published UI state
    @Published private(set) var state: SessionState = .idle
    @Published private(set) var displayText: String = "🍅"
    @Published private(set) var isOvertime: Bool = false

    /// Sink for side effects. Set by the app before `activate()`.
    var onEffect: ((TimerEffect) -> Void)?

    // MARK: Focus timing
    /// Start of the current focus session.
    private var sessionStart: Date?
    /// Moment focus turns into overtime. Shifted forward by the paused gap when a
    /// short blip resumes, so remaining/elapsed continue seamlessly.
    private var focusEndDate: Date?
    private var overtimeCount = 0
    private var nextOvertimeReminder: Date?

    // MARK: Break / away timing
    private var awayStart: Date?
    private var breakEndDate: Date?
    /// True once the user has returned and the away period was confirmed a real
    /// break (≥ resetThreshold) while the break countdown was still running.
    private var userPresentDuringBreak = false
    private var breakRecorded = false
    /// True if the step-away that started the current break began from `.overtime`.
    /// Overtime means the focus target was already exceeded, so any step-away
    /// from it is always a real break — never a short "resume" blip — no matter
    /// how briefly the user was gone.
    private var awayFromOvertime = false
    /// True while the current `.onBreak` countdown was started by `takeABreak`
    /// (the overtime popup's button) rather than by stepping away. A manual
    /// break runs on a fixed timer regardless of presence — `userReturned` is a
    /// no-op for it, and when it elapses the engine drops to `.idle` and waits
    /// for the user to show up, rather than auto-resuming focus.
    private var isManualBreak = false

    // MARK: Manual pause (via the UI's play/pause control)
    private var manualPauseStart: Date?
    private var pausedWasOvertime = false
    private var frozenDisplayText = ""

    private var ticker: Timer?

    init(settings: TimerSettings) {
        self.settings = settings
    }

    // MARK: - Lifecycle

    /// Start the live 1 Hz ticker. The engine stays `.idle` until the user
    /// presses Start — it no longer auto-starts a focus session.
    /// Called once by the app; never by tests.
    func activate() {
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick(now: Date())
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    // MARK: - Events

    /// Begin a fresh focus session. `autoStarted` distinguishes a direct user
    /// action (Start button, notification action) from the engine starting it
    /// on its own — the app notifies the user only in the latter case.
    func startFocus(now: Date = Date(), autoStarted: Bool = false) {
        sessionStart = now
        focusEndDate = now.addingTimeInterval(settings.focusDuration)
        overtimeCount = 0
        nextOvertimeReminder = nil
        awayStart = nil
        breakEndDate = nil
        userPresentDuringBreak = false
        breakRecorded = false
        awayFromOvertime = false
        isManualBreak = false
        manualPauseStart = nil
        pausedWasOvertime = false
        state = .focus
        isOvertime = false
        emit(autoStarted ? .focusAutoStarted : .focusStarted)
        updateDisplay(now: now)
    }

    /// Manually pause a running focus/overtime session (the UI's Pause control).
    /// Distinct from `userWentIdle`, which is triggered automatically by stepping away.
    func pause(now: Date = Date()) {
        guard state == .focus || state == .overtime else { return }
        manualPauseStart = now
        pausedWasOvertime = (state == .overtime)
        frozenDisplayText = displayText
        state = .paused
    }

    /// Resume a manually-paused session (the UI's Play control). Shifts the
    /// focus/overtime timeline forward by the paused gap so remaining/elapsed
    /// time picks up exactly where it left off.
    func resume(now: Date = Date()) {
        guard state == .paused, let manualPauseStart else { return }
        let gap = now.timeIntervalSince(manualPauseStart)
        if let focusEndDate {
            self.focusEndDate = focusEndDate.addingTimeInterval(gap)
        }
        if let nextOvertimeReminder {
            self.nextOvertimeReminder = nextOvertimeReminder.addingTimeInterval(gap)
        }
        self.manualPauseStart = nil
        state = pausedWasOvertime ? .overtime : .focus
        isOvertime = pausedWasOvertime
        updateDisplay(now: now)
    }

    /// Discard a manually-paused session and return to `.idle` (the UI's Reset
    /// control). The user presses Start to begin a fresh focus session.
    func reset(now: Date = Date()) {
        guard state == .paused else { return }
        frozenDisplayText = ""
        clearAllAndGoIdle(now: now)
    }

    /// The 1 Hz heartbeat. Recomputes state/display from wall-clock time.
    func tick(now: Date = Date()) {
        switch state {
        case .focus:
            if let end = focusEndDate, now >= end {
                enterOvertime(now: now)
            }
        case .overtime:
            fireDueOvertimeReminders(now: now)
        case .onBreak:
            handleBreakTick(now: now)
        case .idle, .paused:
            break
        }
        updateDisplay(now: now)
    }

    /// User stepped away: input idle past threshold, or the screen locked.
    /// Meaningful only while focusing/overtiming.
    func userWentIdle(now: Date = Date()) {
        guard state == .focus || state == .overtime else { return }
        awayFromOvertime = (state == .overtime)
        awayStart = now
        breakEndDate = now.addingTimeInterval(settings.breakDuration)
        userPresentDuringBreak = false
        breakRecorded = false
        state = .onBreak
        isOvertime = false
        emit(.breakStarted)
        updateDisplay(now: now)
    }

    /// User explicitly asked for a break (the overtime popup's "Take a Break"
    /// button) — unlike `userWentIdle`, the focus session is known to be over
    /// right now, so it's recorded immediately rather than on return. The
    /// break then runs on a fixed timer regardless of presence: `userReturned`
    /// ignores it (see `isManualBreak`), and once it elapses the engine drops
    /// to `.idle` and waits for the user to show any sign of activity.
    func takeABreak(now: Date = Date()) {
        guard state == .focus || state == .overtime else { return }
        recordFocusSession(endedAt: now)
        isManualBreak = true
        awayStart = now
        breakEndDate = now.addingTimeInterval(settings.breakDuration)
        breakRecorded = false
        state = .onBreak
        isOvertime = false
        emit(.breakStarted)
        updateDisplay(now: now)
    }

    /// User returned: input resumed, or the screen unlocked. Meaningless for a
    /// manual break (`isManualBreak`), which runs on a fixed timer regardless
    /// of presence. Otherwise decides resume vs. real break based on how long
    /// they were away — except a step-away from `.overtime`, which is always a
    /// real break (see `awayFromOvertime`).
    func userReturned(now: Date = Date()) {
        guard state == .onBreak, !isManualBreak,
              let awayStart,
              let breakEndDate,
              let focusEndDate else { return }

        let awayDuration = now.timeIntervalSince(awayStart)

        if !awayFromOvertime && awayDuration < settings.resetThreshold {
            // Short blip: resume the paused focus. Shift the timeline forward by
            // the paused gap so remaining time picks up where it left off. (Only
            // reachable from `.focus`, where remaining is always > 0, so the
            // resumed session can't already be past its target.)
            self.focusEndDate = focusEndDate.addingTimeInterval(awayDuration)
            self.awayStart = nil
            self.breakEndDate = nil
            userPresentDuringBreak = false
            state = .focus
            isOvertime = false
            updateDisplay(now: now)
        } else {
            // Real break: the focus session is spent — record it.
            recordFocusSession(endedAt: awayStart)
            if now >= breakEndDate {
                // Break countdown already elapsed while away → auto-start fresh focus.
                recordBreakSession()
                startFocus(now: now, autoStarted: true)
            } else {
                // Returned before the break ended → let it finish; `handleBreakTick`
                // auto-starts focus once the countdown reaches zero.
                userPresentDuringBreak = true
                updateDisplay(now: now)
            }
        }
    }

    // MARK: - Internal transitions

    private func enterOvertime(now: Date) {
        state = .overtime
        isOvertime = true
        overtimeCount = 1
        emit(.overtimeReminder(count: 1, elapsed: 0)) // fire immediately on entering overtime
        nextOvertimeReminder = now.addingTimeInterval(settings.overtimeReminderInterval)
    }

    private func fireDueOvertimeReminders(now: Date) {
        guard var next = nextOvertimeReminder else { return }
        while now >= next {
            overtimeCount += 1
            let elapsed = max(0, next.timeIntervalSince(focusEndDate ?? next))
            emit(.overtimeReminder(count: overtimeCount, elapsed: elapsed))
            next = next.addingTimeInterval(settings.overtimeReminderInterval)
        }
        nextOvertimeReminder = next
    }

    private func handleBreakTick(now: Date) {
        guard let breakEndDate, now >= breakEndDate else { return }
        if isManualBreak {
            // Manual break countdown finished → drop to idle and wait for the
            // user to show up; the app auto-starts focus on their next activity.
            recordBreakSession()
            clearAllAndGoIdle(now: now)
        } else if userPresentDuringBreak {
            // Real break finished with the user present → auto-start fresh focus.
            recordBreakSession()
            startFocus(now: now, autoStarted: true)
        }
        // Otherwise the user is still away; do nothing now. `userReturned` will
        // auto-start focus (and record the break) once they come back.
    }

    /// Clears every piece of session/break/pause state and returns to `.idle`.
    /// Shared by `reset()` (discarding a manual pause) and a manual break
    /// running out (see `handleBreakTick`).
    private func clearAllAndGoIdle(now: Date) {
        sessionStart = nil
        focusEndDate = nil
        overtimeCount = 0
        nextOvertimeReminder = nil
        awayStart = nil
        breakEndDate = nil
        userPresentDuringBreak = false
        breakRecorded = false
        awayFromOvertime = false
        isManualBreak = false
        manualPauseStart = nil
        pausedWasOvertime = false
        state = .idle
        isOvertime = false
        updateDisplay(now: now)
    }

    // MARK: - History

    private func recordFocusSession(endedAt: Date) {
        guard let sessionStart, let focusEndDate else { return }
        let completed = endedAt >= focusEndDate // reached the target (or went into overtime)
        emit(.recordSession(SessionRecord(type: .focus,
                                          start: sessionStart,
                                          end: endedAt,
                                          completed: completed)))
    }

    private func recordBreakSession() {
        guard !breakRecorded, let awayStart, let breakEndDate else { return }
        breakRecorded = true
        emit(.recordSession(SessionRecord(type: .break,
                                          start: awayStart,
                                          end: breakEndDate,
                                          completed: true)))
    }

    // MARK: - Display

    private func updateDisplay(now: Date) {
        switch state {
        case .idle:
            displayText = "🍅"
        case .focus:
            let remaining = max(0, (focusEndDate ?? now).timeIntervalSince(now))
            displayText = Self.format(remaining)
        case .overtime:
            let elapsed = max(0, now.timeIntervalSince(focusEndDate ?? now))
            displayText = "+" + Self.format(elapsed)
        case .paused:
            displayText = frozenDisplayText
        case .onBreak:
            let remaining = max(0, (breakEndDate ?? now).timeIntervalSince(now))
            displayText = "☕ " + Self.format(remaining)
        }
    }

    static func format(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: - Helpers

    private func emit(_ effect: TimerEffect) {
        onEffect?(effect)
    }
}
