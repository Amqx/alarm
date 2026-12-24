import ActivityKit
import OSLog

/// Announces the awake check outside the app.
@MainActor protocol AwakeNotifying {
    /// Whether the user allows the check to be announced.
    var isAllowed: Bool { get }
    func schedule(opensAt: Date, deadline: Date) async
    func cancel()
}

/// Announces the check with Live Activities: one counts down to it, and the other alerts
/// the user when it's time to answer.
struct AwakeNotifier: AwakeNotifying {
    private static let log = Logger(subsystem: "ChallengeAlarm", category: "notifier")

    var isAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Sets up both countdowns now, so that neither needs code to run later.
    func schedule(opensAt: Date, deadline: Date) async {
        cancel()
        // First, because this is the one that asks the user to answer.
        do {
            _ = try Activity.request(
                attributes: AwakeCheckAttributes(phase: .answering, startsAt: opensAt, endsAt: deadline),
                content: .init(state: .init(), staleDate: deadline, relevanceScore: 100),
                style: .standard,
                alertConfiguration: .init(
                    title: "Are you awake?", body: "Open the app or the alarm rings again.", sound: .default
                ),
                start: opensAt
            )
        } catch {
            // For example, Live Activities are turned off.
            Self.log.error("Could not schedule the awake check activity: \(error)")
        }
        do {
            let waiting = try Activity.request(
                attributes: AwakeCheckAttributes(phase: .waiting, startsAt: min(.now, opensAt), endsAt: opensAt),
                content: .init(state: .init(), staleDate: nil)
            )
            // Only an ended activity can be given a time to disappear. Until then it stays on the
            // Lock Screen, still counting down, but the system takes it out of the Dynamic Island.
            await waiting.end(.init(state: .init(), staleDate: nil), dismissalPolicy: .after(opensAt))
        } catch {
            Self.log.error("Could not start the countdown to the awake check: \(error)")
        }
    }

    /// Includes activities started before the app was last relaunched.
    func cancel() {
        // Listed now rather than in the task, which could otherwise end a newer activity.
        let ids = Set(Activity<AwakeCheckAttributes>.activities.map(\.id))
        guard !ids.isEmpty else { return }
        Task { await Self.endActivities(ids) }
    }

    private nonisolated static func endActivities(_ ids: Set<String>) async {
        for activity in Activity<AwakeCheckAttributes>.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
