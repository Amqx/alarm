import SwiftUI

struct AlarmListView: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    @State private var editing: AlarmItem?
    @State private var isAddingQuickAlarm = false

    var body: some View {
        NavigationStack {
            List {
                if case .awaitingCheck(let opensAt, _)? = coordinator.session?.phase {
                    Section {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Awake check at \(opensAt.formatted(date: .omitted, time: .shortened))")
                                    .font(.headline)
                                Text("Open the app then to confirm, or the alarm rings again.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "eye").foregroundStyle(.tint)
                        }
                    }
                }
                if coordinator.liveActivitiesDenied {
                    Section {
                        Label(
                            "Live Activities are off, so awake checks won't be announced. Turn them on in Settings.",
                            systemImage: "bell.slash"
                        )
                        .font(.subheadline)
                    }
                }
                if !coordinator.quickAlarms.isEmpty {
                    Section("Quick alarms") {
                        ForEach(coordinator.quickAlarms) { alarm in
                            QuickAlarmRow(alarm: alarm)
                                .swipeActions {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        coordinator.delete(alarm.id)
                                    }
                                }
                        }
                    }
                }
                ForEach(coordinator.alarms) { alarm in
                    AlarmRow(alarm: alarm) { editing = alarm }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                coordinator.delete(alarm.id)
                            }
                        }
                }
            }
            .overlay {
                if coordinator.alarms.isEmpty, coordinator.quickAlarms.isEmpty {
                    ContentUnavailableView {
                        Label("No alarms", systemImage: "alarm")
                    } description: {
                        Text("Add one, then try sleeping through it.")
                    } actions: {
                        Button("Add alarm") { editing = AlarmItem() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Alarms")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add alarm", systemImage: "plus") { editing = AlarmItem() }
                }
                ToolbarItem(placement: .bottomBar) {
                    // Not a Label, because the bottom bar would show only its icon.
                    Button { isAddingQuickAlarm = true } label: {
                        HStack {
                            Image(systemName: "timer").accessibilityHidden(true)
                            Text("Quick alarm")
                        }
                        .padding(.horizontal, 8)
                    }
                }
            }
            // Shown here only, so a problem never covers a challenge.
            .alert(
                "Alarm problem",
                isPresented: .init(
                    get: { coordinator.errorMessage != nil },
                    set: { if !$0 { coordinator.errorMessage = nil } }
                )
            ) {
                Button("OK") {}
            } message: {
                Text(coordinator.errorMessage ?? "")
            }
            .sheet(isPresented: $isAddingQuickAlarm) { QuickAlarmView() }
            .sheet(item: $editing) { alarm in
                AlarmEditorView(alarm: alarm, isNew: !coordinator.alarms.contains { $0.id == alarm.id })
            }
        }
    }
}

private struct QuickAlarmRow: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    let alarm: AlarmItem

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(alarm.timeText)
                    .font(.system(.largeTitle, design: .rounded, weight: .medium))
                    .monospacedDigit()
                Text(alarm.title)
                    .font(.subheadline)
                if let firesAt = alarm.firesAt {
                    if !Calendar.current.isDateInToday(firesAt) {
                        Text(firesAt.relativeDayAndTime)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text("Rings in \(Text(timerInterval: min(.now, firesAt)...firesAt, countsDown: true))")
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Button("Cancel") { coordinator.delete(alarm.id) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Cancel \(alarm.title), \(alarm.timeText)")
        }
    }
}

private struct AlarmRow: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    let alarm: AlarmItem
    let edit: () -> Void

    var body: some View {
        HStack {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(alarm.timeText)
                        .font(.system(.largeTitle, design: .rounded, weight: .medium))
                        .monospacedDigit()
                    Text(alarm.label.isEmpty ? alarm.repeatText : "\(alarm.label), \(alarm.repeatText)")
                        .font(.subheadline)
                    Label("\(alarm.mode.title), \(alarm.difficulty.title.lowercased())", systemImage: alarm.mode.symbol)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .opacity(alarm.isEnabled ? 1 : 0.45)

            Toggle("\(alarm.title), \(alarm.timeText)", isOn: .init(
                get: { alarm.isEnabled },
                set: { isOn in Task { await coordinator.setEnabled(isOn, for: alarm.id) } }
            ))
            .labelsHidden()
        }
    }
}
