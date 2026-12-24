import AVFoundation
import SwiftUI

/// Lists the ringtones, playing each one as it is chosen, and imports new ones.
struct RingtonePicker: View {
    @Environment(AlarmCoordinator.self) private var coordinator
    @Binding var selection: Ringtone
    @State private var imported: [Ringtone] = []
    @State private var isChoosingFile = false
    @State private var isImporting = false
    @State private var importError: String?
    @State private var player: AVAudioPlayer?
    private let importer = RingtoneImporter()

    var body: some View {
        Form {
            Section {
                ForEach(Ringtone.builtIn, content: row)
            } footer: {
                Text("Tap a ringtone to hear it.")
            }
            Section {
                ForEach(imported) { ringtone in
                    row(ringtone)
                        // An open wake-up session may still need the file.
                        .deleteDisabled(coordinator.session != nil)
                }
                .onDelete { offsets in
                    let removed = offsets.map { imported[$0] }
                    Task { await delete(removed) }
                }
                Button { isChoosingFile = true } label: {
                    HStack {
                        Label("Import audio file", systemImage: "plus")
                        if isImporting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isImporting)
            } header: {
                Text("Imported")
            } footer: {
                Text("Only the first \(Int(RingtoneImporter.maxSeconds)) seconds are used, then repeated while you solve the challenge.")
            }
            if !Ringtone.system.isEmpty {
                Section("System") {
                    ForEach(Ringtone.system, content: row)
                }
            }
        }
        .navigationTitle("Ringtone")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { imported = importer.ringtones() }
        .onDisappear(perform: stop)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.audio]) { result in
            Task { await add(result) }
        }
        .alert("Could not import", isPresented: .init(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(importError ?? "")
        }
    }

    private func row(_ ringtone: Ringtone) -> some View {
        Button {
            selection = ringtone
            preview(ringtone)
        } label: {
            HStack {
                Text(ringtone.title)
                Spacer()
                if ringtone == selection.playable {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(ringtone == selection.playable ? .isSelected : [])
    }

    private func add(_ result: Result<URL, any Error>) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let ringtone = try await importer.add(result.get())
            imported = importer.ringtones()
            selection = ringtone
        } catch {
            importError = error.localizedDescription
        }
    }

    private func delete(_ ringtones: [Ringtone]) async {
        stop()
        imported.removeAll(where: ringtones.contains)
        if ringtones.contains(selection) { selection = .classic }
        for ringtone in ringtones {
            // Alarms must stop using the file before it goes away.
            await coordinator.stopUsing(ringtone)
            importer.remove(ringtone)
        }
    }

    private func preview(_ ringtone: Ringtone) {
        player?.stop()
        guard let url = ringtone.url else { return }
        // Same category as the real alarm, so it is heard in silent mode too.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    private func stop() {
        guard let player else { return }
        player.stop()
        self.player = nil
        // An alarm that just went off closes this screen and needs the audio session.
        guard coordinator.session?.isRinging != true else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
