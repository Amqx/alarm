import SwiftUI

struct AlarmEditorView: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State var alarm: AlarmItem
    let isNew: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    TextField("Label", text: $alarm.label)
                }
                Section("Repeat") {
                    HStack {
                        ForEach(Locale.Weekday.ordered, id: \.self) { day in
                            DayButton(day: day, isOn: alarm.weekdays.contains(day)) {
                                alarm.weekdays.formSymmetricDifference([day])
                            }
                        }
                    }
                }
                AlarmFormSections(alarm: $alarm)
                if !isNew {
                    Button("Delete alarm", role: .destructive) {
                        coordinator.delete(alarm.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle(isNew ? "New alarm" : "Edit alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        alarm.isEnabled = true
                        Task { await coordinator.save(alarm) }
                        dismiss()
                    }
                }
            }
        }
    }

    private var time: Binding<Date> {
        .init {
            Calendar.current.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: .now) ?? .now
        } set: {
            alarm.hour = Calendar.current.component(.hour, from: $0)
            alarm.minute = Calendar.current.component(.minute, from: $0)
        }
    }
}

private struct DayButton: View {
    let day: Locale.Weekday
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Text(day.initial)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(isOn ? Color.black : .primary)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.fullName)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
