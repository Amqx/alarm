import ActivityKit
import SwiftUI

/// Describes the awake check's Live Activities, which the app starts and the widget extension draws.
///
/// There is one activity per countdown, and the first disappears as the second starts. A single
/// one that switches when it goes stale would be simpler, but the system can take a minute or
/// more to notice that, and the answer window is short.
struct AwakeCheckAttributes: ActivityAttributes {
    enum Phase: Codable, Hashable {
        /// Until the user is asked whether they are awake.
        case waiting
        /// Until the alarm rings again, unless they answer.
        case answering
    }

    /// Each countdown is known from the start, so nothing is ever updated.
    struct ContentState: Codable, Hashable {}

    var phase: Phase
    var startsAt: Date
    var endsAt: Date
}

extension Color {
    /// Matches AccentColor. Spelled out for the views that the system, not the app, draws.
    static let alarmTint = Color(red: 0.302, green: 0.639, blue: 1)
}
