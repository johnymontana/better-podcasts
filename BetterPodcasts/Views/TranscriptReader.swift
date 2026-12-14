import SwiftUI

struct TranscriptRoute: Hashable {
    let episode: Episode
}

struct TranscriptReader: View {
    @Environment(AppModel.self) private var app
    let episode: Episode

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    if let show = app.shows[episode.showID] {
                        Cover(show: show, radius: 10).frame(width: 65).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.title).font(.beach(.title2)).foregroundStyle(Color.ink)
                            .accessibilityAddTraits(.isHeader)
                        if let show = app.shows[episode.showID] {
                            Text(show.title).font(.subheadline).foregroundStyle(Color.mutedInk)
                        }
                    }
                }
                TranscriptSection(episode: episode, reading: true)
            }
            .padding(.horizontal, 22).padding(.vertical, 20)
            .frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Transcript").navigationBarTitleDisplayMode(.inline)
    }
}

struct TranscriptSection: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    var reading = false

    @State private var choices: [PublisherFile] = []
    @State private var selected = ""
    @State private var document: Transcript?
    @State private var saving = false
    @State private var saveFailed = false
    @State private var loaded = false
    @State private var unreadable = false
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !reading {
                NavigationLink(value: TranscriptRoute(episode: episode)) {
                    Label(document == nil ? "Transcript" : "Read transcript", systemImage: "text.alignleft")
                        .font(.headline).frame(minHeight: 44)
                }
            }
            if !loaded {
                ProgressView("Checking saved text…")
            } else if let document {
                status(document.source)
            } else if unreadable {
                Text("The saved file can’t be read. Save it again when connected.")
            } else if choices.isEmpty {
                Text("No publisher transcript available.")
            }
            if !reading || document == nil { controls }
            if reading && loaded {
                Divider()
                if let document { passages(document) }
                else { notes }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.subheadline).foregroundStyle(Color.mutedInk)
        .tint(.lagoon)
        .task(id: app.transcriptRevision) { await load() }
        .task(id: saving) {
            guard saving else { return }
            defer { saving = false }
            do {
                try await app.saveTranscript(episode, language: selected)
                saveFailed = false
            } catch { saveFailed = true }
        }
        .toolbar {
            if reading && document != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Remove saved text", systemImage: "checkmark.circle.fill") { confirming = true }
                }
            }
        }
        .confirmationDialog("Remove the saved transcript?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Remove text", role: .destructive) {
                Task { await app.removeTranscript(episode.id) }
            }
        } message: {
            Text("The episode’s audio and your place will be kept.")
        }
    }

    private func load() async {
        do {
            let current = try await app.episodes?.episode(id: episode.id) ?? episode
            choices = TranscriptRepository.choices(for: current)
            let saved = try await app.transcripts?.read(episode.id)
            try Task.checkCancellation()
            document = saved
            unreadable = false
        } catch {
            guard !Task.isCancelled else { return }
            document = nil
            unreadable = true
        }
        loaded = true
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "und"
        selected = [document?.source.publisher.language, preferred, String(preferred.prefix { $0 != "-" })]
            .compactMap { $0 }.first { code in choices.contains { $0.language == code } }
            ?? choices.first?.language ?? ""
    }

    @ViewBuilder private var controls: some View {
        if saving {
            ProgressView("Saving text…")
        } else {
            if saveFailed { Text("Couldn’t save text. Check your connection and available space.") }
            if !choices.isEmpty {
                if app.policy.allowsNetwork {
                    if choices.count > 1 {
                        Picker("Language", selection: $selected) {
                            ForEach(choices, id: \.language) { file in Text(file.languageName).tag(file.language) }
                        }
                    }
                    Button(saveFailed ? "Retry" : document == nil ? "Save text for offline reading" : "Replace saved text") {
                        saving = true
                    }
                    .frame(minHeight: 44)
                } else if document == nil {
                    Text("Turn off Offline mode to save text.")
                }
            }
            if document != nil || unreadable {
                Button("Remove saved text", role: .destructive) { confirming = true }
                    .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private func status(_ source: Transcript.Source) -> some View {
        Text("Publisher transcript · \(source.publisher.languageName)").fontWeight(.medium)
        Text(verbatim: source.publisher.url.host() ?? "").font(.footnote)
        Label("Text saved on this device", systemImage: "checkmark.circle.fill").foregroundStyle(Color.lagoon)
        if reading {
            if let media = app.downloads.verifiedMedia(for: episode) {
                if !source.isAligned(with: media.revision) {
                    Text("Reading only. Timing hasn’t been verified for this audio.").font(.footnote)
                }
            } else {
                Text("Reading only. Audio isn’t downloaded.").font(.footnote)
            }
        }
    }

    private func passages(_ document: Transcript) -> some View {
        LazyVStack(alignment: .leading, spacing: 22) {
            ForEach(document.cues.indices, id: \.self) { index in
                let cue = document.cues[index]
                VStack(alignment: .leading, spacing: 8) {
                    if let range = cue.range {
                        Text((Double(range.lowerBound) / 1000).clock)
                            .font(.subheadline.bold().monospacedDigit())
                    }
                    Text(verbatim: cue.text).font(.body).lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(Color.ink).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .id(document.source.revision)
    }

    @ViewBuilder private var notes: some View {
        Text("Episode notes").font(.beach(.title3)).foregroundStyle(Color.ink)
        Text(episode.summary.isEmpty ? "No description available." : episode.summary)
            .font(.body).lineSpacing(5).textSelection(.enabled)
        if let chapters = episode.chapters, app.policy.allowsNetwork {
            Link("Open publisher chapters", destination: chapters.url).frame(minHeight: 44)
        }
    }
}
