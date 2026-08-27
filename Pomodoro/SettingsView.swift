import SwiftUI
import AppKit

/// The popover content: live status, the five settings, and session history.
struct SettingsView: View {
    @EnvironmentObject var engine: TimerEngine
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: SessionStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusHeader
            Divider()
            settingsSection
            Divider()
            historySection
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 340)
    }

    // MARK: Status

    private var statusHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(stateTitle)
                    .font(.headline)
                Text(engine.displayText)
                    .font(.system(.title2, design: .monospaced))
                    .foregroundStyle(engine.isOvertime ? .red : .primary)
            }
            Spacer()
            if engine.state == .paused {
                resetButton
            }
            toggleButton
        }
    }

    /// Play/pause control rendered as an icon in a circular border, matching
    /// macOS's native transport-control style.
    private var toggleButton: some View {
        Button(action: handleToggle) {
            Image(systemName: toggleIconName)
                .font(.system(size: 32))
                .symbolRenderingMode(.hierarchical)
        }
        .buttonStyle(.plain)
        .help(toggleHelp)
    }

    /// Shown only while paused: discards the paused session and returns to idle.
    private var resetButton: some View {
        Button(action: { engine.reset() }) {
            Image(systemName: "arrow.counterclockwise.circle")
                .font(.system(size: 32))
                .symbolRenderingMode(.hierarchical)
        }
        .buttonStyle(.plain)
        .help("Reset focus time")
    }

    private var toggleIconName: String {
        switch engine.state {
        case .focus, .overtime: return "pause.circle"
        default: return "play.circle"
        }
    }

    private var toggleHelp: String {
        switch engine.state {
        case .focus, .overtime: return "Pause"
        case .paused: return "Resume"
        case .onBreak: return "Skip break and start focus"
        default: return "Start Focus"
        }
    }

    private func handleToggle() {
        switch engine.state {
        case .focus, .overtime:
            engine.pause()
        case .paused:
            engine.resume()
        default:
            engine.startFocus()
        }
    }

    private var stateTitle: String {
        switch engine.state {
        case .idle: return "Idle"
        case .focus: return "Focusing"
        case .overtime: return "Overtime"
        case .paused: return "Paused"
        case .onBreak: return "On break"
        }
    }

    // MARK: Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Settings").font(.headline)
            settingsRow("Focus", value: $settings.focusDuration, range: 30...(4 * 3600))
            settingsRow("Break", value: $settings.breakDuration, range: 10...3600)
            settingsRow("Idle before break", value: $settings.idleThreshold, range: 5...1800)
            settingsRow("Away resets focus after", value: $settings.resetThreshold, range: 5...3600)
            settingsRow("Overtime reminder every", value: $settings.overtimeReminderInterval, range: 10...3600)
            Toggle("Launch at login", isOn: $settings.launchAtLogin)
        }
    }

    private func settingsRow(_ label: String,
                             value: Binding<TimeInterval>,
                             range: ClosedRange<TimeInterval>) -> some View {
        HStack {
            Text(label)
            Spacer()
            DurationField(value: value, range: range)
        }
    }

    // MARK: History

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                if !store.records.isEmpty {
                    Button("Clear") { store.clear() }
                        .buttonStyle(.link)
                }
            }
            if store.records.isEmpty {
                Text("No sessions yet.")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(store.records.reversed()) { record in
                            historyRow(record)
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
        }
    }

    private func historyRow(_ record: SessionRecord) -> some View {
        HStack {
            Image(systemName: record.type == .focus ? "brain.head.profile" : "cup.and.saucer")
                .foregroundStyle(record.type == .focus ? .red : .green)
            VStack(alignment: .leading, spacing: 1) {
                Text(record.type == .focus ? "Focus" : "Break")
                    .font(.callout)
                Text(record.start, style: .time)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(TimerEngine.format(record.duration))
                .font(.system(.callout, design: .monospaced))
            if !record.completed {
                Text("partial")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Spacer()
            Button("Quit Pomodoro") { NSApp.terminate(nil) }
        }
    }
}

/// A minutes/seconds text-entry pair for a `TimeInterval`, clamped to `range`.
/// Replaces the old +/- stepper so users can type an exact duration directly.
private struct DurationField: View {
    @Binding var value: TimeInterval
    let range: ClosedRange<TimeInterval>

    @State private var minutesText: String = ""
    @State private var secondsText: String = ""

    var body: some View {
        HStack(spacing: 4) {
            TextField("", text: $minutesText)
                .frame(width: 30)
                .multilineTextAlignment(.trailing)
                .onSubmit(commit)
                .onChange(of: minutesText) { _, _ in commit() }
            Text("m")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("", text: $secondsText)
                .frame(width: 30)
                .multilineTextAlignment(.trailing)
                .onSubmit(commit)
                .onChange(of: secondsText) { _, _ in commit() }
            Text("s")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .textFieldStyle(.roundedBorder)
        .onAppear(perform: syncFromValue)
    }

    private func syncFromValue() {
        let total = Int(value.rounded())
        minutesText = String(total / 60)
        secondsText = String(format: "%02d", total % 60)
    }

    private func commit() {
        guard let m = Int(minutesText), let s = Int(secondsText), m >= 0, s >= 0, s < 60 else { return }
        value = min(max(TimeInterval(m * 60 + s), range.lowerBound), range.upperBound)
    }
}
