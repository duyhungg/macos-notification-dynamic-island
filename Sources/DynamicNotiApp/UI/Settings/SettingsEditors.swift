import AppKit
import DynamicNotiCore
import SwiftUI

/// Shows a shortcut and records a new one when clicked.
struct HotKeyRecorder: View {
    let coordinator: IslandCoordinator
    @Binding var combo: HotKeyCombo
    /// Shortcuts already used for something else in this app.
    let taken: [HotKeyCombo]
    let defaultCombo: HotKeyCombo

    @State private var monitor: Any?
    @State private var problem: String?

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        HStack(spacing: 6) {
            if let problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if combo != defaultCombo && !isRecording && !taken.contains(defaultCombo) {
                Button {
                    problem = nil
                    combo = defaultCombo
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help("Back to \(defaultCombo.displayName)")
            }
            Button {
                isRecording ? stop() : start()
            } label: {
                Text(isRecording ? "Press keys… (Esc cancels)" : combo.displayName)
                    .frame(minWidth: 70)
            }
            .help("Click, then press the new shortcut")
        }
        .onDisappear { stop() }
    }

    private func start() {
        problem = nil
        coordinator.isRecordingHotKey = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        let pressed = HotKeyCombo(event: event)
        if pressed == HotKeyCombo(keyCode: 53) { // Escape
            stop()
        } else if !pressed.isUsable {
            problem = "Include ⌃, ⌥ or ⌘"
        } else if taken.contains(pressed) {
            problem = "\(pressed.displayName) is already used"
        } else {
            problem = nil
            combo = pressed
            stop()
        }
    }

    private func stop() {
        guard let active = monitor else { return }
        NSEvent.removeMonitor(active)
        monitor = nil
        coordinator.isRecordingHotKey = false
    }
}

/// Editable list of typing abbreviations.
struct TextShortcutsSection: View {
    @Bindable var coordinator: IslandCoordinator

    var body: some View {
        Section {
            Toggle(isOn: $coordinator.preferences.enableTextShortcuts) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Expand abbreviations")
                    Text("Replaces them when you press Space, Return or a punctuation mark.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if coordinator.preferences.enableTextShortcuts {
                ForEach(coordinator.preferences.textShortcuts) { shortcut in
                    row(shortcut)
                }
                Button {
                    coordinator.preferences.textShortcuts.append(TextShortcut(abbreviation: "", expansion: ""))
                } label: {
                    Label("Add Abbreviation", systemImage: "plus")
                }
            }
        } header: {
            Text("Abbreviations")
        } footer: {
            Text("Works while typing Vietnamese. “Ko” becomes “Không”, and “KO” becomes “KHÔNG”.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ shortcut: TextShortcut) -> some View {
        HStack(spacing: 8) {
            TextField("Abbreviation", text: binding(shortcut, \.abbreviation), prompt: Text("ko"))
                .frame(width: 90)
            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)
            TextField("Full text", text: binding(shortcut, \.expansion), prompt: Text("không"))
            if let problem = problem(with: shortcut) {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize()
            }
            Button {
                coordinator.preferences.textShortcuts.removeAll { $0.id == shortcut.id }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove")
            .accessibilityLabel("Remove \(shortcut.abbreviation)")
        }
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
    }

    private func problem(with shortcut: TextShortcut) -> String? {
        guard !shortcut.abbreviation.isEmpty, !shortcut.expansion.isEmpty else { return nil }
        guard shortcut.isValid else { return "Letters only" }
        let first = coordinator.preferences.textShortcuts.first {
            $0.isValid && $0.abbreviation.lowercased() == shortcut.abbreviation.lowercased()
        }
        return first?.id == shortcut.id ? nil : "Already in the list"
    }

    /// Looks rows up by id, so a field that is still editing never touches a removed row.
    private func binding(_ shortcut: TextShortcut, _ field: WritableKeyPath<TextShortcut, String>) -> Binding<String> {
        Binding {
            coordinator.preferences.textShortcuts.first { $0.id == shortcut.id }?[keyPath: field] ?? ""
        } set: { value in
            guard let index = coordinator.preferences.textShortcuts.firstIndex(where: { $0.id == shortcut.id }),
                  coordinator.preferences.textShortcuts[index][keyPath: field] != value else { return }
            coordinator.preferences.textShortcuts[index][keyPath: field] = value
        }
    }
}

/// Lunar reminders: the 1st and 15th of each month, and yearly family dates.
struct LunarDatesPage: View {
    @Bindable var coordinator: IslandCoordinator

    private var hasReminders: Bool {
        coordinator.preferences.remindLunarFirstAndFifteenth || !coordinator.preferences.lunarAnniversaries.isEmpty
    }

    var body: some View {
        Section("Reminders") {
            Toggle(isOn: $coordinator.preferences.remindLunarFirstAndFifteenth) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mùng 1 and Rằm")
                    Text("The 1st and 15th of every lunar month.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Picker("Also remind me", selection: $coordinator.preferences.lunarReminderLeadDays) {
                Text("Only on the day").tag(0)
                Text("1 day before").tag(1)
                Text("3 days before").tag(3)
                Text("7 days before").tag(7)
            }
            .disabled(!hasReminders)
            Picker("Show reminders from", selection: $coordinator.preferences.lunarReminderHour) {
                ForEach(5..<23, id: \.self) { hour in
                    Text(String(format: "%02d:00", hour)).tag(hour)
                }
            }
            .disabled(!hasReminders)
        }

        Section {
            ForEach(coordinator.preferences.lunarAnniversaries) { anniversary in
                row(anniversary)
            }
            Button {
                let today = VietnameseLunarCalendar.convert(date: Date())
                coordinator.preferences.lunarAnniversaries.append(
                    LunarAnniversary(title: "Ngày giỗ", day: today.day, month: today.month)
                )
            } label: {
                Label("Add Date", systemImage: "plus")
            }
        } header: {
            Text("Ngày giỗ and Family Dates")
        } footer: {
            Text("Dates repeat every lunar year and appear in Calendar → Countdowns. Reminders show on the notch while you are using the Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ anniversary: LunarAnniversary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("Name", text: binding(anniversary, \.title, fallback: ""), prompt: Text("Giỗ ông nội"))
                    .textFieldStyle(.roundedBorder)
                Text("Ngày").foregroundStyle(.secondary)
                Picker("Lunar day", selection: binding(anniversary, \.day, fallback: 1)) {
                    ForEach(1...30, id: \.self) { Text("\($0)").tag($0) }
                }
                .fixedSize()
                Text("Tháng").foregroundStyle(.secondary)
                Picker("Lunar month", selection: binding(anniversary, \.month, fallback: 1)) {
                    ForEach(1...12, id: \.self) { Text("\($0)").tag($0) }
                }
                .fixedSize()
                Button {
                    coordinator.preferences.lunarAnniversaries.removeAll { $0.id == anniversary.id }
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove")
                .accessibilityLabel("Remove \(anniversary.title)")
            }
            .labelsHidden()
            if let next = coordinator.countdownItems.first(where: { $0.id == "lunar:\(anniversary.id.uuidString)" }) {
                Text("Next: \(Self.dateFormatter.string(from: next.targetDate))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func binding<Value: Equatable>(
        _ anniversary: LunarAnniversary,
        _ field: WritableKeyPath<LunarAnniversary, Value>,
        fallback: Value
    ) -> Binding<Value> {
        Binding {
            coordinator.preferences.lunarAnniversaries.first { $0.id == anniversary.id }?[keyPath: field] ?? fallback
        } set: { value in
            guard let index = coordinator.preferences.lunarAnniversaries.firstIndex(where: { $0.id == anniversary.id }),
                  coordinator.preferences.lunarAnniversaries[index][keyPath: field] != value else { return }
            coordinator.preferences.lunarAnniversaries[index][keyPath: field] = value
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = VietnameseLunarCalendar.vietnamTimeZone
        formatter.dateFormat = "EEEE, dd/MM/yyyy"
        return formatter
    }()
}
