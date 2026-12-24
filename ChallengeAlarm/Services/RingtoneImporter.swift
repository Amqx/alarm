import AVFoundation

/// Manages the user's own ringtones, which are simply the files in one folder.
struct RingtoneImporter: Sendable {
    /// iOS plays its default sound instead of files of 30 seconds or more.
    static let maxSeconds = 29.0

    enum Failure: LocalizedError {
        case empty
        var errorDescription: String? { "The file has no audio in it." }
    }

    var folder = URL.importedRingtones

    func ringtones() -> [Ringtone] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "caf" }
            .map { Ringtone(rawValue: $0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Converts the start of an audio file to a format iOS accepts for alerts.
    nonisolated func add(_ source: URL) async throws -> Ringtone {
        let isScoped = source.startAccessingSecurityScopedResource()
        defer { if isScoped { source.stopAccessingSecurityScopedResource() } }

        let temporary = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try convert(source, to: temporary)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ringtone = unusedName(for: source.deletingPathExtension().lastPathComponent)
        let target = ringtone.importedURL(in: folder)
        // Unprotected, so it can ring while the phone is locked.
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: temporary.path)
        try FileManager.default.moveItem(at: temporary, to: target)
        return ringtone
    }

    func remove(_ ringtone: Ringtone) {
        guard !ringtone.isBundled else { return }
        try? FileManager.default.removeItem(at: ringtone.importedURL(in: folder))
    }

    private func convert(_ source: URL, to target: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let output = try AVAudioFile(forWriting: target, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        defer { output.close() }

        var remaining = AVAudioFrameCount(min(Double(input.length), Self.maxSeconds * format.sampleRate))
        guard remaining > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else {
            throw Failure.empty
        }
        while remaining > 0, input.framePosition < input.length {
            try input.read(into: buffer, frameCount: min(remaining, buffer.frameCapacity))
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
            remaining -= buffer.frameLength
        }
        guard output.length > 0 else { throw Failure.empty }
    }

    /// Never the name of a bundled sound: iOS would then play the import in its place.
    private func unusedName(for name: String) -> Ringtone {
        let bundled = (Ringtone.builtIn + Ringtone.system).flatMap { [$0.rawValue, $0.title] }
        let taken = Set((bundled + ringtones().map(\.rawValue)).map { $0.lowercased() })
        // Leaves room for the number and extension within the 255 bytes a file name can have.
        var base = name.isEmpty ? "Ringtone" : name
        while base.utf8.count > 200 { base.removeLast() }
        var candidate = base
        var number = 2
        while taken.contains(candidate.lowercased()) {
            candidate = "\(base) \(number)"
            number += 1
        }
        return Ringtone(rawValue: candidate)
    }
}
