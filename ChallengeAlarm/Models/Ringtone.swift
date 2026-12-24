import Foundation

/// An alarm sound: either bundled, or imported by the user into Library/Sounds, which is
/// where iOS looks for an app's own alert sounds. Saved as its file name without extension.
struct Ringtone: RawRepresentable, Codable, Hashable, Identifiable, Sendable {
    let rawValue: String

    static let classic = Ringtone(rawValue: "alarm")
    static let siren = Ringtone(rawValue: "siren")
    /// All but `classic` are made by scripts/make-ringtones.py.
    static let builtIn = [classic] + ["bell", "buzzer", "chimes", "marimba"].map(Ringtone.init) + [siren]
    /// The system's ringtones, if scripts/copy-system-ringtones.py was run before building.
    static let system = (Bundle.main.urls(forResourcesWithExtension: "caf", subdirectory: nil) ?? [])
        .map { Ringtone(rawValue: $0.deletingPathExtension().lastPathComponent) }
        .filter { $0.rawValue.hasPrefix(systemPrefix) }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    /// Keeps the system's file names apart from the app's own, such as Chimes and Marimba.
    private static let systemPrefix = "system-"

    var id: Self { self }
    /// Whether the file is in the app itself rather than imported.
    var isBundled: Bool { Self.builtIn.contains(self) || Self.system.contains(self) }
    var title: String {
        if self == .classic { return "Classic" }
        if Self.builtIn.contains(self) { return rawValue.capitalized }
        return rawValue.hasPrefix(Self.systemPrefix) ? String(rawValue.dropFirst(Self.systemPrefix.count)) : rawValue
    }

    /// This ringtone, or the classic one if its file is gone, so an alarm is never silent.
    var playable: Ringtone {
        isBundled || FileManager.default.fileExists(atPath: importedURL().path) ? self : .classic
    }
    var fileName: String { "\(rawValue).caf" }
    var url: URL? {
        isBundled ? Bundle.main.url(forResource: rawValue, withExtension: "caf") : importedURL()
    }

    func importedURL(in folder: URL = .importedRingtones) -> URL { folder.appending(path: fileName) }
}

extension URL {
    static var importedRingtones: URL { libraryDirectory.appending(path: "Sounds", directoryHint: .isDirectory) }
}

extension KeyedDecodingContainer {
    /// Used by synthesized `Decodable` code. Alarms saved before ringtones existed get the
    /// classic sound instead of failing to load.
    func decode(_ type: Ringtone.Type, forKey key: Key) throws -> Ringtone {
        try decodeIfPresent(type, forKey: key) ?? .classic
    }
}
