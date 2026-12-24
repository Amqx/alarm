import AudioToolbox
import AVFoundation
import OSLog

@MainActor protocol Ringing {
    /// Starts ringing, or changes the sound if already ringing.
    func start(_ ringtone: Ringtone)
    func stop()
}

/// Loops the alarm sound inside the app while the challenge is being solved.
@MainActor final class Ringer: Ringing {
    private static let log = Logger(subsystem: "ChallengeAlarm", category: "ringer")
    private var player: AVAudioPlayer?
    private var ringtone = Ringtone.classic
    private var keepAlive: Task<Void, Never>?

    func start(_ ringtone: Ringtone) {
        if ringtone != self.ringtone {
            self.ringtone = ringtone
            player?.stop()
            player = nil
            if keepAlive != nil { play() }
        }
        guard keepAlive == nil else { return }
        // Re-checking every couple of seconds also recovers from interruptions,
        // such as a phone call or the system alarm taking over the audio.
        keepAlive = Task { [weak self] in
            while !Task.isCancelled {
                self?.play()
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        keepAlive?.cancel()
        keepAlive = nil
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func play() {
        guard player?.isPlaying != true else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            if player == nil, let url = ringtone.playable.url {
                player = try AVAudioPlayer(contentsOf: url)
                player?.numberOfLoops = -1
            }
            player?.play()
        } catch {
            Self.log.error("Could not ring: \(error)")
        }
    }
}
