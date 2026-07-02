# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A native macOS menu-bar Pomodoro timer (`LSUIElement`, no Dock icon). It reacts
to real presence at the machine: it auto-detects stepping away (idle input or a
locked screen) and turns that into a break, decides on return whether to resume
or reset the focus session, and goes into a red **overtime** mode with
reminders when the user works past the focus target.

## Commands

Build and test from the CLI (scheme is `Pomodoro`):

```sh
xcodebuild -project Pomodoro.xcodeproj -scheme Pomodoro -destination 'platform=macOS' build
xcodebuild -project Pomodoro.xcodeproj -scheme Pomodoro -destination 'platform=macOS' test
```

Run a single test class or method:

```sh
xcodebuild -project Pomodoro.xcodeproj -scheme Pomodoro -destination 'platform=macOS' test \
  -only-testing:PomodoroTests/TimerEngineTests
xcodebuild -project Pomodoro.xcodeproj -scheme Pomodoro -destination 'platform=macOS' test \
  -only-testing:PomodoroTests/TimerEngineTests/testStartFocusCountsDown
```

Or open `Pomodoro.xcodeproj` in Xcode and press ⌘R (pick a signing team on
first run) / ⌘U for tests.

There is one test target, `PomodoroTests`, containing `TimerEngineTests.swift`
— the state machine is the only piece with unit tests; everything else is thin
AppKit/SwiftUI wiring.

## Architecture

The whole app is built around one pure state machine, `TimerEngine`
(`Pomodoro/TimerEngine.swift`), with everything else wiring real-world events
into it and rendering its published state.

### `TimerEngine`: the state machine

- `SessionState`: `.idle`, `.focus`, `.overtime`, `.paused` (manual pause via
  the UI's play/pause control), `.onBreak` (automatic — triggered by stepping
  away, or by the "Take a Break" action).
- **Pure logic, no system calls.** Time enters only through `now:` parameters;
  all timing (remaining/elapsed) is recomputed from wall-clock `Date`
  timestamps on every call, never from accumulated ticks. This is what makes
  it correct across sleep/wake and fully unit-testable without real timers —
  tests call `tick(now:)` directly and never touch the live ticker.
  Do not introduce per-tick accumulation; always derive from stored `Date`s.
- Side effects (notifications, history writes) are never performed directly —
  they're reported via the `onEffect: ((TimerEffect) -> Void)?` callback,
  which `AppDelegate` wires to `NotificationService` / `SessionStore`. Tests
  capture emitted effects in an array and assert against them instead of
  mocking collaborators.
- Key transitions to understand before touching this file:
  - `userWentIdle` / `userReturned`: the automatic away → break → resume-or-reset
    flow. Whether a return resumes the old focus session or starts fresh
    depends on `awayDuration` vs. `resetThreshold` — **except** a step-away
    from `.overtime` (`awayFromOvertime`), which is always treated as a real
    break, never a resume, no matter how brief.
  - `pause` / `resume` / `reset`: the manual pause control. `.paused` can only
    be left by an explicit `resume()` or `reset()` call — no idle/active event
    ever affects it.
  - `takeABreak`: the overtime popup's "Take a Break" button. Distinct from
    `userWentIdle` because the user is present when it's called: it seeds
    `userPresentDuringBreak = true` so the break auto-starts a fresh focus
    session even if the user never actually steps away, and it forces
    `awayFromOvertime = true` so any subsequent step-away is always a real
    break. This exists specifically so becoming active again after "Take a
    Break" doesn't get stuck the way `.paused` does.

### Wiring (`AppDelegate.swift`)

Owns all the singletons for the app's lifetime and connects them:
- `ActivityMonitor` idle/lock events → `engine.userWentIdle` / `userReturned`.
- `ActivityMonitor.onActivityPulse` (fires on any detected input) → when the
  engine is `.idle` and past a short grace period (`autoStartGrace`, to avoid
  the very click that caused `.idle` immediately restarting focus), calls
  `engine.startFocus(autoStarted: true)`.
- `engine.onEffect` → `NotificationService` alerts and `SessionStore.append`.
  The `.overtimeReminder` effect also opens `OvertimePopupController`, whose
  "Take a Break" button calls `engine.takeABreak()`.
- Skips all of this setup under `XCTestConfigurationFilePath` so the unit-test
  host doesn't spin up UI/monitors/notifications.

### `ActivityMonitor.swift`

Detects presence via three independent signals, all funneled into
`onIdle` / `onActive` / `onActivityPulse`:
- IOKit `IOHIDSystem` `HIDIdleTime`, polled at 1 Hz (read-only, needs no
  Accessibility/Input Monitoring permission).
- `DistributedNotificationCenter` lock/unlock (`com.apple.screenIsLocked` /
  `com.apple.screenIsUnlocked`) — undocumented but stable.
- `NSWorkspace` sleep/wake as a backstop, since a locked-and-asleep Mac can
  stop delivering input events entirely.

### Other pieces

- `AppSettings.swift`: the 5 user-configurable durations (focus, break, idle
  threshold, reset threshold, overtime reminder interval), all `TimeInterval`
  seconds in `UserDefaults`, conforming to the `TimerSettings` protocol that
  `TimerEngine` depends on (tests supply a `MockSettings` instead).
- `SessionStore.swift`: `SessionRecord` history, persisted as JSON at
  `~/Library/Application Support/Pomodoro/history.json`.
- `StatusItemView.swift`: owns the `NSStatusItem` directly (not
  `MenuBarExtra`) because the overtime title must render in red via
  `attributedTitle`, which `MenuBarExtra` doesn't support (it renders a
  monochrome template image/label).
- `SettingsView.swift`: the popover UI (status header, settings, history) —
  shown both from the status item and from the standard ⌘, Settings scene
  (`PomodoroApp.swift`).
- `OvertimePopup.swift`: the center-of-screen "Time's up!" window shown on
  entering overtime and on every subsequent reminder interval.
