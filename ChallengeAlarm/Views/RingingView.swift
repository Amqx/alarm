import SwiftUI

struct RingingView: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    let alarm: AlarmItem

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 2) {
                TimelineView(.everyMinute) { context in
                    Text(context.date, style: .time)
                        .font(.system(size: 56, weight: .medium, design: .rounded))
                        .monospacedDigit()
                }
                Text(alarm.title)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            muteButton
            ChallengeView(mode: alarm.mode, difficulty: alarm.difficulty) {
                Task { await coordinator.challengeSolved() }
            } onTouch: {
                Task { await coordinator.challengeTouched() }
            }
        }
        .padding()
        .background(Color.accentColor.opacity(0.12).ignoresSafeArea())
        .persistentSystemOverlays(.hidden)
    }

    private var muteButton: some View {
        Button {
            if coordinator.mutedUntil == nil {
                Task { await coordinator.mute() }
            } else {
                coordinator.unmute()
            }
        } label: {
            if let mutedUntil = coordinator.mutedUntil {
                Label {
                    Text("Unmutes in \(Text(timerInterval: min(.now, mutedUntil)...mutedUntil, countsDown: true))")
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "speaker.slash.fill")
                }
            } else {
                Label("Mute for \(Int(AlarmCoordinator.Timing.mute)) seconds", systemImage: "speaker.wave.2.fill")
            }
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .accessibilityHint(coordinator.mutedUntil == nil ? "" : "Turns the sound back on now")
    }
}

struct AwakeCheckView: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    let deadline: Date

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Text("Are you awake?")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text(timerInterval: min(.now, deadline)...deadline, countsDown: true)
                .font(.system(size: 72, weight: .medium, design: .rounded))
                .monospacedDigit()
                .multilineTextAlignment(.center)
            Text("The alarm rings again when this runs out.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button {
                Task { await coordinator.confirmAwake() }
            } label: {
                Text("I'm awake")
                    .font(.title2.bold())
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
