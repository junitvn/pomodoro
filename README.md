# Pomodoro (macOS menu-bar app)

A native macOS Pomodoro timer that lives in the status bar and reacts to real
presence at the machine: it auto-detects when you step away (idle input or a
locked screen) and turns that into a break, decides on your return whether to
resume or reset the focus session, and goes into a red **overtime** mode with
reminders when you work past your focus target.

## Build & run

Open in Xcode and press ⌘R (pick your signing team on first run), or from the CLI:

```sh
xcodebuild -project Pomodoro.xcodeproj -scheme Pomodoro -destination 'platform=macOS' build
xcodebuild -project Pomodoro.xcodeproj -scheme Pomodoro -destination 'platform=macOS' test
```

The app is a menu-bar agent (`LSUIElement`) — no Dock icon. Click the status-bar
item to open the popover with live status, settings, and history.

## Settings (defaults)

| Setting | Default | Meaning |
|---|---|---|
| Focus | 25 min | focus session length |
| Break | 5 min | target break length |
| Idle before break | 2 min | inactivity before an auto-break starts |
| Away resets focus after | 5 min | away time that resets focus vs. resumes it |
| Overtime reminder every | 5 min | notification cadence during overtime |

All five are stored in `UserDefaults`; session history is JSON at
`~/Library/Application Support/Pomodoro/history.json`.

## Layout

| File | Role |
|---|---|
| `Pomodoro/PomodoroApp.swift` | `@main` SwiftUI `App` + `Settings` scene |
| `Pomodoro/AppDelegate.swift` | wires everything, hides the Dock icon |
| `Pomodoro/TimerEngine.swift` | the state machine — pure logic, unit-tested |
| `Pomodoro/ActivityMonitor.swift` | idle (IOKit `HIDIdleTime`) + lock/sleep detection |
| `Pomodoro/NotificationService.swift` | `UNUserNotificationCenter` alerts + sound |
| `Pomodoro/AppSettings.swift` | the 5 configurable knobs (`UserDefaults`) |
| `Pomodoro/SessionStore.swift` | history (`SessionRecord` + JSON persistence) |
| `Pomodoro/SettingsView.swift` | popover UI: status, settings, history |
| `Pomodoro/StatusItemView.swift` | `NSStatusItem` controller (red overtime title) |
| `PomodoroTests/TimerEngineTests.swift` | state-machine unit tests |

## Notes on a couple of design choices

- The status item is a plain `NSStatusItem` (not `MenuBarExtra`) because the
  overtime title must render **red**, which needs an `attributedTitle` —
  `MenuBarExtra` renders its label as a monochrome template.
- `TimerEngine` takes time only through `now:` parameters and recomputes from
  wall-clock timestamps (never accumulated ticks), so it stays correct across
  sleep/wake and is fully unit-testable without real timers.
- Idle detection uses IOKit's `IOHIDSystem` `HIDIdleTime`, which is read-only and
  needs no Accessibility / Input Monitoring permission.
