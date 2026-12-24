import SwiftUI

/// Replaces the whole interface while an alarm needs attention, so there is no way around it.
struct RootView: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    @State private var checkIsOpen = false

    var body: some View {
        content
            .task(id: coordinator.session?.phase) { await trackCheck() }
    }

    @ViewBuilder private var content: some View {
        if let session = coordinator.session, session.isRinging {
            RingingView(alarm: session.alarm)
        } else if checkIsOpen, case .awaitingCheck(_, let deadline)? = coordinator.session?.phase {
            AwakeCheckView(deadline: deadline)
        } else {
            AlarmListView()
        }
    }

    private func trackCheck() async {
        checkIsOpen = false
        guard case .awaitingCheck(let opensAt, _)? = coordinator.session?.phase else { return }
        while Date.now < opensAt {
            // Short sleeps, because a long one drifts while the app is suspended.
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
        checkIsOpen = true
    }
}
