import SwiftUI

/// Ringtone, challenge and awake check settings, shared by the alarm editor and the quick alarm defaults.
struct AlarmFormSections: View {
    @Binding var alarm: AlarmItem
    @State private var isTrying = false

    var body: some View {
        Section {
            NavigationLink {
                RingtonePicker(selection: $alarm.ringtone)
            } label: {
                LabeledContent("Ringtone", value: alarm.ringtone.playable.title)
            }
        }

        Section {
            Picker("Challenge", selection: $alarm.mode) {
                ForEach(ChallengeMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Difficulty", selection: $alarm.difficulty) {
                ForEach(Difficulty.allCases) { Text($0.title).tag($0) }
            }
            Button("Try it") { isTrying = true }
                .sheet(isPresented: $isTrying) {
                    NavigationStack {
                        ChallengeView(mode: alarm.mode, difficulty: alarm.difficulty) { isTrying = false }
                            .padding()
                            .navigationTitle("Try it")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { Button("Close") { isTrying = false } }
                    }
                }
        } header: {
            Text("Challenge")
        } footer: {
            Text(challengeDescription)
        }
        .pickerStyle(.segmented)

        Section {
            Toggle("Are you awake?", isOn: $alarm.awakeCheck.isEnabled.animation())
            if alarm.awakeCheck.isEnabled {
                Stepper(value: $alarm.awakeCheck.delayMinutes, in: AwakeCheck.delayRange) {
                    LabeledContent("Ask after", value: "\(alarm.awakeCheck.delayMinutes) min")
                }
                Stepper(value: $alarm.awakeCheck.windowMinutes, in: AwakeCheck.windowRange) {
                    LabeledContent("Time to answer", value: "\(alarm.awakeCheck.windowMinutes) min")
                }
            }
        } header: {
            Text("Awake check")
        } footer: {
            Text("Asks you to confirm you're up after the challenge. If you don't answer, the alarm rings again with a new challenge.")
        }
    }

    private var challengeDescription: String {
        switch (alarm.mode, alarm.difficulty) {
        case (.math, .easy): "3 problems like 34 + 18."
        case (.math, .medium): "3 problems like 17 × 6 + 24."
        case (.math, .hard): "5 problems like 38 × 27 − 115."
        case (.typing, .easy): "8 random letters and numbers, with exact capitals."
        case (.typing, .medium): "16 random letters and numbers, with exact capitals."
        case (.typing, .hard): "32 random letters and numbers, with exact capitals."
        }
    }
}
