import Foundation
import OSLog

@MainActor protocol StateStoring {
    func load() -> AppState
    func save(_ state: AppState)
}

struct FileStateStore: StateStoring {
    private static let log = Logger(subsystem: "ChallengeAlarm", category: "store")
    private let url = URL.applicationSupportDirectory.appending(path: "state.json")

    func load() -> AppState {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppState() }
        do {
            return try JSONDecoder().decode(AppState.self, from: Data(contentsOf: url))
        } catch {
            Self.log.error("Could not load state: \(error)")
            return AppState()
        }
    }

    func save(_ state: AppState) {
        do {
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            // Unprotected, so alarm intents can read it while the phone is locked.
            try JSONEncoder().encode(state).write(to: url, options: [.atomic, .noFileProtection])
        } catch {
            Self.log.error("Could not save state: \(error)")
        }
    }
}
