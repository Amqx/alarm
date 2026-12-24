import SwiftUI

/// Sets a one-off alarm by how long from now it should ring.
struct QuickAlarmView: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var entry = DurationEntry()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    display
                    keypad
                    presets
                }
                .padding(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) { setButton }
            .navigationTitle("Quick alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        QuickAlarmSettingsView()
                    } label: {
                        Label("Quick alarm defaults", systemImage: "gearshape")
                    }
                }
            }
        }
        .presentationDetents([.height(620), .large])
    }

    private var display: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                number(entry.hours)
                unit("h").padding(.trailing, 8)
                number(entry.minutes)
                unit("m")
            }
            .foregroundStyle(entry.isEmpty ? .secondary : .primary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            // Keeps the ring time right while the sheet stays open.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(entry.isEmpty
                    ? "Enter how long from now"
                    : context.date.addingTimeInterval(Double(entry.totalMinutes) * 60).relativeDayAndTime)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func number(_ value: Int) -> some View {
        Text(value, format: .number.precision(.integerLength(2...)).grouping(.never))
            .font(.system(size: 64, weight: .medium, design: .rounded))
            .monospacedDigit()
    }

    private func unit(_ text: String) -> some View {
        Text(text).font(.system(.title, design: .rounded, weight: .medium))
    }

    private var keypad: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { digitKey($0) }
                }
            }
            GridRow {
                KeypadKey { entry.appendDoubleZero() } label: { Text(verbatim: "00") }
                    .disabled(!entry.hasRoom(for: 2, isZero: true))
                digitKey(0)
                KeypadKey { entry.deleteLast() } label: {
                    Image(systemName: "delete.left").accessibilityLabel("Delete")
                }
                .disabled(entry.isEmpty)
            }
        }
    }

    private func digitKey(_ digit: Int) -> some View {
        KeypadKey { entry.append(digit) } label: { Text(digit, format: .number) }
            .disabled(!entry.hasRoom(for: 1, isZero: digit == 0))
    }

    private var presets: some View {
        HStack(spacing: 10) {
            ForEach(Array(coordinator.quickSettings.presets.enumerated()), id: \.offset) { _, minutes in
                Button {
                    entry = DurationEntry(totalMinutes: minutes)
                } label: {
                    Text(minutes.durationText(.narrow))
                        .frame(maxWidth: .infinity)
                }
                .accessibilityLabel(minutes.durationText(.wide))
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private var setButton: some View {
        Button {
            let minutes = entry.totalMinutes
            Task { await coordinator.addQuickAlarm(minutes: minutes) }
            dismiss()
        } label: {
            Text("Set alarm")
                .font(.headline)
                .foregroundStyle(entry.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.black))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(entry.isEmpty)
        .padding()
    }
}

/// Changes apply right away, to quick alarms set from then on.
struct QuickAlarmSettingsView: View {
    @Environment(AlarmCoordinator.self) private var coordinator

    var body: some View {
        @Bindable var coordinator = coordinator
        Form {
            Section("Label") {
                TextField("Label", text: $coordinator.quickSettings.template.label)
            }
            Section("Shortcuts") {
                ForEach(coordinator.quickSettings.presets.indices, id: \.self) { index in
                    Picker("Button \(index + 1)", selection: $coordinator.quickSettings.presets[index]) {
                        ForEach(QuickAlarmSettings.presetChoices, id: \.self) {
                            Text($0.durationText(.abbreviated)).tag($0)
                        }
                    }
                }
            }
            AlarmFormSections(alarm: $coordinator.quickSettings.template)
        }
        .navigationTitle("Quick alarm defaults")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension Int {
    /// This many minutes as text, such as "1h 30m".
    func durationText(_ width: Duration.UnitsFormatStyle.UnitWidth) -> String {
        Duration.seconds(self * 60).formatted(.units(allowed: [.hours, .minutes], width: width))
    }
}

extension Date {
    /// Such as "Tomorrow at 06:30".
    var relativeDayAndTime: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: self)
    }
}
