import Foundation

/// Everything between an alarm going off and the user being proven awake.
struct WakeSession: Codable, Equatable, Sendable {
    enum Phase: Codable, Equatable, Sendable {
        case ringing
        case awaitingCheck(opensAt: Date, deadline: Date)
    }

    /// A copy, so editing or deleting the alarm cannot be used to escape it.
    var alarm: AlarmItem
    var phase = Phase.ringing
    /// When the system alarm rings (again) unless the user makes progress first.
    var backstopAt: Date

    var isRinging: Bool { phase == .ringing }

    /// Absorbs a second alarm that fires mid-session, keeping the stricter settings.
    mutating func absorb(_ other: AlarmItem) {
        guard other.id != alarm.id else { return }
        let previous = alarm
        alarm = other.difficulty >= previous.difficulty ? other : previous
        if !alarm.awakeCheck.isEnabled {
            alarm.awakeCheck = other.awakeCheck.isEnabled ? other.awakeCheck : previous.awakeCheck
        }
    }
}

struct AppState: Codable, Equatable, Sendable {
    struct Backstop: Codable, Equatable, Sendable {
        var id: UUID
        /// When the first alarm rings.
        var date: Date
        /// The alarms that follow the first. Optional, so state saved before they existed still loads.
        var repeatIDs: [UUID]?

        var ids: [UUID] { [id] + (repeatIDs ?? []) }
    }

    /// System alarms that follow the next alarm due, in case its alert is dismissed
    /// without iOS running the app.
    struct Guards: Codable, Equatable, Sendable {
        var alarm: AlarmItem
        /// When `alarm` itself rings.
        var date: Date
        var ids: [UUID] = []
    }

    var alarms: [AlarmItem] = []
    var quickSettings = QuickAlarmSettings()
    var session: WakeSession?
    /// The one-off system alarms currently scheduled on behalf of `session`.
    var backstop: Backstop?
    /// Nil during a session, when the backstop does this job.
    var guards: Guards?
}
