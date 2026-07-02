import XCTest
@testable import Pomodoro

/// In-memory settings so the engine tests never touch `UserDefaults`.
/// Values mirror the plan's short manual-test values.
private final class MockSettings: TimerSettings {
    var focusDuration: TimeInterval = 60   // 1 min
    var breakDuration: TimeInterval = 30   // 30 s
    var idleThreshold: TimeInterval = 10   // 10 s
    var resetThreshold: TimeInterval = 20  // 20 s
    var overtimeReminderInterval: TimeInterval = 20 // 20 s
}

final class TimerEngineTests: XCTestCase {
    private var settings: MockSettings!
    private var engine: TimerEngine!
    private var effects: [TimerEffect]!
    private let t0 = Date(timeIntervalSinceReferenceDate: 100_000)

    override func setUp() {
        super.setUp()
        settings = MockSettings()
        engine = TimerEngine(settings: settings)
        effects = []
        engine.onEffect = { [weak self] in self?.effects.append($0) }
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: Focus

    func testStartFocusCountsDown() {
        engine.startFocus(now: at(0))
        XCTAssertEqual(engine.state, .focus)
        XCTAssertEqual(engine.displayText, "01:00")
        XCTAssertFalse(engine.isOvertime)
        XCTAssertTrue(effects.contains(.focusStarted))

        engine.tick(now: at(10))
        XCTAssertEqual(engine.displayText, "00:50")
        XCTAssertEqual(engine.state, .focus)
    }

    // MARK: Overtime

    func testFocusEntersOvertimeAndFiresImmediateReminder() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60)) // hits the target
        XCTAssertEqual(engine.state, .overtime)
        XCTAssertTrue(engine.isOvertime)
        XCTAssertEqual(engine.displayText, "+00:00")
        XCTAssertEqual(effects.filter { $0 == .overtimeReminder(count: 1, elapsed: 0) }.count, 1)

        engine.tick(now: at(75))
        XCTAssertEqual(engine.displayText, "+00:15")
    }

    func testOvertimeRemindersFireEveryInterval() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60))  // enter overtime -> reminder #1, elapsed 0
        engine.tick(now: at(80))  // +20s -> reminder #2, elapsed 20
        engine.tick(now: at(100)) // +40s -> reminder #3, elapsed 40
        let reminders = effects.compactMap { effect -> (Int, TimeInterval)? in
            if case let .overtimeReminder(count, elapsed) = effect { return (count, elapsed) }
            return nil
        }
        XCTAssertEqual(reminders.map(\.0), [1, 2, 3])
        XCTAssertEqual(reminders.map(\.1), [0, 20, 40])
    }

    func testSteppingAwayEndsOvertime() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60)) // overtime
        engine.userWentIdle(now: at(70))
        XCTAssertEqual(engine.state, .onBreak)
        XCTAssertFalse(engine.isOvertime)
    }

    // MARK: Away < resetThreshold -> resume

    func testShortBlipResumesFocusAtPausedValue() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(20))          // 40s remaining
        engine.userWentIdle(now: at(20))  // step away, break starts
        XCTAssertEqual(engine.state, .onBreak)

        engine.userReturned(now: at(30))  // away 10s (< reset 20s) -> resume
        XCTAssertEqual(engine.state, .focus)
        // Focus resumes at the paused value: 40s remaining.
        XCTAssertEqual(engine.displayText, "00:40")
        // No focus/break records for a short blip.
        XCTAssertFalse(effects.contains { if case .recordSession = $0 { return true }; return false })
    }

    /// Overtime means the focus target was already exceeded, so stepping away
    /// from it — even briefly, well under `resetThreshold` — must always be
    /// treated as a real break, never resumed. Otherwise unlocking/returning
    /// quickly just continues the overtime count-up, which looks like nothing
    /// happened.
    func testShortAwayFromOvertimeIsAlwaysARealBreakNotAResume() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60))          // overtime
        engine.tick(now: at(70))          // +10s
        engine.userWentIdle(now: at(70))  // break ends at 70 + 30 = 100
        engine.userReturned(now: at(85))  // away only 15s (< reset 20s), but from overtime
        XCTAssertEqual(engine.state, .onBreak) // not resumed into overtime
        XCTAssertEqual(recordedSessions().filter { $0.type == .focus }.count, 1)

        engine.tick(now: at(100)) // break countdown finishes with user present
        XCTAssertEqual(engine.state, .focus) // auto-started fresh
        XCTAssertEqual(engine.displayText, "01:00")
        XCTAssertTrue(effects.contains(.focusAutoStarted))
    }

    /// Same as above, but the user doesn't return until after the break has
    /// already finished — auto-starts immediately, just like the long-away-from-
    /// focus case.
    func testLongAwayFromOvertimeAutoStartsImmediatelyOnReturn() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60))          // overtime
        engine.userWentIdle(now: at(60))  // break ends at 60 + 30 = 90
        engine.userReturned(now: at(95))  // away 35s (< reset 20s), but from overtime, and break already ended
        XCTAssertEqual(engine.state, .focus)
        XCTAssertEqual(engine.displayText, "01:00")
        XCTAssertTrue(effects.contains(.focusAutoStarted))
        XCTAssertEqual(recordedSessions().filter { $0.type == .break }.count, 1)
    }

    // MARK: Manual pause / resume

    func testManualPauseFreezesDisplayAndResumeContinues() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(10)) // 50s remaining
        engine.pause(now: at(10))
        XCTAssertEqual(engine.state, .paused)
        XCTAssertEqual(engine.displayText, "00:50")

        engine.tick(now: at(30)) // paused: display must not keep counting down
        XCTAssertEqual(engine.displayText, "00:50")

        engine.resume(now: at(40)) // paused for 30s
        XCTAssertEqual(engine.state, .focus)
        XCTAssertEqual(engine.displayText, "00:50")
    }

    func testManualPauseDuringOvertimeResumesOvertime() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60))  // overtime
        engine.tick(now: at(70))  // +10s
        engine.pause(now: at(70))
        XCTAssertEqual(engine.state, .paused)

        engine.resume(now: at(90)) // paused for 20s
        XCTAssertEqual(engine.state, .overtime)
        XCTAssertTrue(engine.isOvertime)
        XCTAssertEqual(engine.displayText, "+00:10")
    }

    func testPauseIgnoredWhenNotFocusingOrOvertime() {
        engine.pause(now: at(0)) // fresh engine is idle
        XCTAssertEqual(engine.state, .idle)
    }

    func testResumeIgnoredWhenNotPaused() {
        engine.startFocus(now: at(0))
        engine.resume(now: at(5))
        XCTAssertEqual(engine.state, .focus)
    }

    func testResetWhilePausedReturnsToIdle() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(10))
        engine.pause(now: at(10))
        engine.reset(now: at(15))
        XCTAssertEqual(engine.state, .idle)
        XCTAssertEqual(engine.displayText, "🍅")
        XCTAssertFalse(engine.isOvertime)

        // A fresh focus session starts clean, unaffected by the discarded one.
        engine.startFocus(now: at(20))
        XCTAssertEqual(engine.displayText, "01:00")
    }

    func testResetIgnoredWhenNotPaused() {
        engine.startFocus(now: at(0))
        engine.reset(now: at(5))
        XCTAssertEqual(engine.state, .focus)
    }

    // MARK: Take a Break (manual, from the overtime popup)

    /// The regression this guards against: previously "Take a Break" called
    /// `pause()`, which left the engine stuck in `.paused` — no idle/active
    /// event can ever pull it out of `.paused`, so becoming active again did
    /// nothing. `takeABreak` instead runs a fixed countdown and, once it
    /// elapses, drops to `.idle` — where the app's activity-pulse/unlock
    /// wiring auto-starts a fresh focus session.
    func testTakeABreakEndsInIdleAfterCountdown() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60)) // overtime
        engine.takeABreak(now: at(65)) // break ends at 65 + 30 = 95
        XCTAssertEqual(engine.state, .onBreak)

        engine.tick(now: at(95)) // countdown ends
        XCTAssertEqual(engine.state, .idle)
        XCTAssertEqual(engine.displayText, "🍅")
        XCTAssertEqual(recordedSessions().filter { $0.type == .break }.count, 1)

        // A fresh focus session (e.g. triggered by the app on the user's next
        // activity) starts clean, unaffected by the discarded break state.
        engine.startFocus(now: at(100))
        XCTAssertEqual(engine.state, .focus)
        XCTAssertEqual(engine.displayText, "01:00")
    }

    /// The focus session is known to be over the moment "Take a Break" is
    /// pressed, so it's recorded immediately rather than waiting for a return
    /// that (for a manual break) never drives the state machine.
    func testTakeABreakRecordsFocusSessionImmediately() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60)) // overtime
        engine.takeABreak(now: at(65))
        XCTAssertEqual(recordedSessions().filter { $0.type == .focus }.count, 1)
    }

    /// A manual break runs on a fixed timer regardless of presence — stepping
    /// away and back mid-countdown must not resume focus early or double-record
    /// the ended focus session.
    func testTakeABreakIgnoresPresenceDuringCountdown() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(60))       // overtime
        engine.takeABreak(now: at(65)) // break ends at 95

        engine.userWentIdle(now: at(70))  // no-op: not focusing/overtiming
        engine.userReturned(now: at(80))  // no-op: manual break ignores presence
        XCTAssertEqual(engine.state, .onBreak)
        XCTAssertEqual(recordedSessions().filter { $0.type == .focus }.count, 1)

        engine.tick(now: at(95))
        XCTAssertEqual(engine.state, .idle)
    }

    func testTakeABreakIgnoredWhenNotFocusingOrOvertime() {
        engine.takeABreak(now: at(0)) // fresh engine is idle
        XCTAssertEqual(engine.state, .idle)
    }

    // MARK: Away >= resetThreshold, break already ended -> auto-start

    func testLongAwayPastBreakEndAutoStartsFreshFocus() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(20))
        engine.userWentIdle(now: at(20))     // break ends at 20 + 30 = 50
        engine.userReturned(now: at(60))     // away 40s (>= reset), break already ended
        XCTAssertEqual(engine.state, .focus)
        XCTAssertEqual(engine.displayText, "01:00") // fresh focus
        // Auto-started with no direct user action -> the app notifies "Pomodoro started".
        XCTAssertTrue(effects.contains(.focusAutoStarted))

        let recorded = recordedSessions()
        XCTAssertEqual(recorded.count, 2)
        XCTAssertEqual(recorded[0].type, .focus)
        XCTAssertFalse(recorded[0].completed) // never reached the target
        XCTAssertEqual(recorded[1].type, .break)
        XCTAssertTrue(recorded[1].completed)
    }

    // MARK: Away >= resetThreshold, returned before break end -> auto-start when it ends

    func testReturnBeforeBreakEndAutoStartsFocusWhenBreakEnds() {
        engine.startFocus(now: at(0))
        engine.tick(now: at(20))
        engine.userWentIdle(now: at(20))     // break ends at 50
        engine.userReturned(now: at(45))     // away 25s (>= reset 20s), break still running
        XCTAssertEqual(engine.state, .onBreak)
        // Focus already recorded as spent.
        XCTAssertEqual(recordedSessions().filter { $0.type == .focus }.count, 1)

        engine.tick(now: at(50))             // break countdown ends with user present
        XCTAssertEqual(engine.state, .focus) // auto-started, no manual step needed
        XCTAssertEqual(engine.displayText, "01:00")
        XCTAssertTrue(effects.contains(.focusAutoStarted))
        XCTAssertEqual(recordedSessions().filter { $0.type == .break }.count, 1)
    }

    // MARK: Guards

    func testReturnedWithoutBeingOnBreakIsIgnored() {
        engine.startFocus(now: at(0))
        engine.userReturned(now: at(5))
        XCTAssertEqual(engine.state, .focus)
    }

    func testIdleIgnoredWhenNotFocusing() {
        // Fresh engine is idle; going idle should do nothing.
        engine.userWentIdle(now: at(0))
        XCTAssertEqual(engine.state, .idle)
    }

    // MARK: Helpers

    private func recordedSessions() -> [SessionRecord] {
        effects.compactMap { if case let .recordSession(r) = $0 { return r }; return nil }
    }
}
