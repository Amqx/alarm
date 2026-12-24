import ActivityKit
@preconcurrency import AlarmKit
import AppIntents
import SwiftUI

/// The system alarm service, abstracted so the coordinator can be tested.
@MainActor protocol SystemAlarms {
    func requestAuthorization() async -> Bool
    func schedule(_ alarm: AlarmItem) async throws
    func scheduleOnce(id: UUID, at date: Date, for alarm: AlarmItem) async throws
    /// Stops the current alert. A repeating alarm stays scheduled for its next day.
    func silence(_ id: UUID)
    /// Removes the alarm, silencing it if needed.
    func cancel(_ id: UUID)
    /// Every alarm the system knows about, or nil if it could not be read.
    func scheduledIDs() -> Set<UUID>?
    func alertingIDs() -> Set<UUID>
}

struct AlarmKitAlarms: SystemAlarms {
    private struct Metadata: AlarmMetadata {}

    func requestAuthorization() async -> Bool {
        (try? await AlarmManager.shared.requestAuthorization()) == .authorized
    }

    func schedule(_ alarm: AlarmItem) async throws {
        if let firesAt = alarm.firesAt {
            // Answering the permission prompt can take longer than a short quick alarm.
            let date = max(firesAt, .now.addingTimeInterval(2))
            return try await schedule(id: alarm.id, title: alarm.title, ringtone: alarm.ringtone, .fixed(date))
        }
        let time = Alarm.Schedule.Relative.Time(hour: alarm.hour, minute: alarm.minute)
        let recurrence: Alarm.Schedule.Relative.Recurrence =
            alarm.repeats ? .weekly(Array(alarm.weekdays)) : .never
        try await schedule(
            id: alarm.id, title: alarm.title, ringtone: alarm.ringtone,
            .relative(.init(time: time, repeats: recurrence))
        )
    }

    func scheduleOnce(id: UUID, at date: Date, for alarm: AlarmItem) async throws {
        try await schedule(
            id: id, title: "\(alarm.title): still not solved", ringtone: alarm.ringtone, .fixed(date)
        )
    }

    private func schedule(
        id: UUID, title: String, ringtone: Ringtone, _ schedule: Alarm.Schedule
    ) async throws {
        let alert = AlarmPresentation.Alert(
            title: "\(title)",
            secondaryButton: AlarmButton(text: "Solve", textColor: .white, systemImageName: "brain.head.profile"),
            secondaryButtonBehavior: .custom
        )
        // iOS always offers its own Stop button. It runs the same intent as Solve,
        // so stopping the system alert only leads to the challenge.
        _ = try await AlarmManager.shared.schedule(id: id, configuration: .alarm(
            schedule: schedule,
            attributes: AlarmAttributes<Metadata>(presentation: .init(alert: alert), tintColor: .alarmTint),
            stopIntent: OpenChallengeIntent(alarmID: id),
            secondaryIntent: OpenChallengeIntent(alarmID: id),
            sound: .named(ringtone.playable.fileName)
        ))
    }

    func silence(_ id: UUID) {
        guard alertingIDs().contains(id) else { return }
        try? AlarmManager.shared.stop(id: id)
    }

    func cancel(_ id: UUID) {
        silence(id)
        try? AlarmManager.shared.cancel(id: id)
    }

    func scheduledIDs() -> Set<UUID>? {
        (try? AlarmManager.shared.alarms).map { Set($0.map(\.id)) }
    }

    func alertingIDs() -> Set<UUID> {
        Set(((try? AlarmManager.shared.alarms) ?? []).filter { $0.state == .alerting }.map(\.id))
    }
}

/// Runs in the app's process when either button on the system alert is pressed.
struct OpenChallengeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Solve Alarm Challenge"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Alarm ID") var alarmID: String

    init() {}
    init(alarmID: UUID) { self.alarmID = alarmID.uuidString }

    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) {
            await AlarmCoordinator.shared.alarmFired(id)
        }
        return .result()
    }
}
