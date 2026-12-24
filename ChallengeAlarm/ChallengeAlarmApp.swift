import SwiftUI

@main
struct ChallengeAlarmApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let coordinator = AlarmCoordinator.shared

    /// Unit tests run inside the app; keep it from touching real alarms then.
    private let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if !isTesting {
                RootView()
                    .environment(coordinator)
                    .task { await coordinator.observeSystemAlarms() }
                    .onChange(of: scenePhase, initial: true) { _, phase in
                        Task {
                            switch phase {
                            case .active: await coordinator.appBecameActive()
                            case .background: await coordinator.appEnteredBackground()
                            default: break
                            }
                        }
                    }
            }
        }
    }
}
