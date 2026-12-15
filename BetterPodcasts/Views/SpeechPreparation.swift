import SwiftUI

struct SpeechPreparation: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    var episode: Episode?
    @State private var assets: SpeechAssets?
    @State private var installing = false
    @State private var failed = false
    @State private var boundary = 0

    private var active: Bool { app.transcribing && (episode == nil || app.speechID == episode?.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(episode == nil ? "Speech language" : "On-device transcript", systemImage: "waveform")
                .font(.headline).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            if active {
                if app.speechProgress?.complete == true {
                    ProgressView("Preparing transcript for search…")
                } else {
                    progress
                }
            } else if installing {
                ProgressView("Installing language…")
            } else {
                switch assets {
                case .none:
                    ProgressView("Checking speech language…")
                case .unsupported:
                    Text("Transcription is unavailable on this device or for this language. You can still read saved text and episode notes.")
                case .missing(let id):
                    Text("\(language(id)) isn’t installed. Playback still works.")
                    if episode == nil, app.policy.allowsNetwork {
                        Button("Install language") { installing = true }
                            .foregroundStyle(Color.lagoon).frame(minHeight: 44)
                    } else {
                        Text("Install the language in Offline while connected.")
                    }
                    if failed { Text("Couldn’t install. Check your connection and free space, then try again.") }
                case .installed(let id):
                    Text("\(language(id)) · Ready offline")
                    if let episode {
                        if app.speechID == episode.id, let message = app.speechMessage { Text(message) }
                        if app.indexWork != nil {
                            Text("Finish the current preparation to transcribe this episode.")
                        } else {
                            Button { app.transcribe(episode) } label: {
                                Label(boundary == 0 ? "Transcribe on this device" : "Resume transcription",
                                      systemImage: "waveform")
                                    .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.action)
                        }
                    }
                }
            }
        }
        .foregroundStyle(Color.mutedInk).tint(.lagoon)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 16))
        .task(id: phase == .active && !active) { if phase == .active && !active { await refresh() } }
        .task(id: installing) {
            guard installing, case .missing(let id) = assets else { return }
            do { try await app.installSpeech(id) }
            catch {
                failed = true
                installing = false
                return
            }
            await refresh()
            failed = assets == .missing(id)
            installing = false
        }
    }

    @ViewBuilder private var progress: some View {
        Text("Transcribing on this device…")
        if let progress = app.speechProgress, progress.total > 0 {
            let elapsed = (Double(progress.cursor) / 1000).clock
            let total = (Double(progress.total) / 1000).clock
            ProgressView(value: min(1, Double(progress.cursor) / Double(progress.total)))
                .accessibilityLabel("Transcription progress").accessibilityValue("\(elapsed) of \(total)")
            Text("\(elapsed) of \(total)").monospacedDigit()
        } else {
            ProgressView("Preparing audio…")
        }
        Button("Cancel") { app.cancelSpeech() }
            .foregroundStyle(Color.lagoon).accessibilityLabel("Cancel transcription").frame(minHeight: 44)
    }

    private func language(_ id: String) -> String { Locale.current.localizedString(forIdentifier: id) ?? id }

    private func refresh() async {
        let status = await app.speech?.assets(for: .current) ?? .unsupported
        if let episode, let audio = app.downloads.verifiedMedia(for: episode)?.revision,
           case .installed(let locale) = status {
            boundary = (try? await app.transcripts?.speechDraft(episode.id, audio: audio, locale: locale))?.boundary ?? 0
        }
        if !Task.isCancelled { assets = status }
    }
}
