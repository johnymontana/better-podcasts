import SwiftUI

struct TranscriptRoute: Hashable {
    let episode: Episode
    var match: Transcript.Match?
}

struct TranscriptReader: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let episode: Episode
    var match: Transcript.Match?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    let header = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                        : AnyLayout(HStackLayout(spacing: 14))
                    header {
                        if let show = app.shows[episode.showID] {
                            Cover(show: show, radius: 10).frame(width: 65).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(episode.title).font(.beach(.title2)).foregroundStyle(Color.ink)
                                .accessibilityAddTraits(.isHeader)
                            if let show = app.shows[episode.showID] {
                                Text(show.title).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                            }
                        }
                    }
                    TranscriptSection(episode: episode, match: match, proxy: proxy, reading: true)
                }
                .padding(20)
                .frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Transcript").navigationBarTitleDisplayMode(.inline)
    }
}

struct TranscriptSection: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    var match: Transcript.Match?
    var proxy: ScrollViewProxy?
    var reading = false

    @State private var choices: [PublisherFile] = []
    @State private var selected = ""
    @State private var document: Transcript?
    @State private var saving = false
    @State private var saveFailed = false
    @State private var loaded = false
    @State private var unreadable = false
    @State private var confirming = false
    @State private var duration: Double?
    @State private var playing: Int?
    @State private var invalid = false

    private var mediaRevision: String? {
        reading ? app.downloads.verifiedMedia(for: episode)?.revision : nil
    }

    private func aligned(_ source: Transcript.Source) -> Bool {
        !invalid && (match == nil || match?.revision == source.revision) && source.isAligned(with: mediaRevision)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !reading {
                NavigationLink(value: TranscriptRoute(episode: episode)) {
                    Label(document == nil ? "Transcript" : "Read transcript", systemImage: "text.alignleft")
                        .font(.beach(.headline)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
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
                if app.speech != nil, document == nil, !unreadable, !saving, let mediaRevision,
                   choices.isEmpty || saveFailed || !app.policy.allowsNetwork {
                    SpeechPreparation(episode: episode).id(mediaRevision)
                }
                Divider()
                if let document { passages(document) }
                else { notes }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
        .tint(.lagoon)
        .task(id: app.transcriptRevision) { await load() }
        .task(id: mediaRevision) {
            duration = nil
            guard reading, let media = app.downloads.verifiedMedia(for: episode) else { return }
            let seconds = await AudioFiles.duration(of: media.url)
            guard !Task.isCancelled, mediaRevision == media.revision else { return }
            duration = seconds
        }
        .onChange(of: document?.source.revision) {
            if let match, document?.source.revision == match.revision {
                proxy?.scrollTo(match.cue, anchor: .center)
            }
        }
        .task(id: playing) {
            guard let playing, let document else { return }
            let started = await app.playPassage(episode, source: document.source, cue: playing)
            if !Task.isCancelled {
                invalid = !started
                self.playing = nil
            }
        }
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
            invalid = false
            document = saved
            unreadable = false
        } catch {
            guard !Task.isCancelled else { return }
            document = nil
            unreadable = true
        }
        loaded = true
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "und"
        selected = [document?.source.language, preferred, String(preferred.prefix { $0 != "-" })]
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
        if let file = source.publisher {
            Text("Publisher transcript · \(file.languageName)").fontWeight(.medium)
            Text(verbatim: file.url.host() ?? "").font(.reading(.footnote))
        } else {
            let name = Locale.current.localizedString(forIdentifier: source.language) ?? source.language
            Text("Transcribed on this device · \(name)").fontWeight(.medium)
            Text("Automatic transcription may contain mistakes.").font(.reading(.footnote))
        }
        Label("Text saved on this device", systemImage: "checkmark.circle.fill").foregroundStyle(Color.lagoon)
        if reading {
            if match != nil && match?.revision != source.revision {
                Text("Reading only. The saved text changed. Search again for the current passage.")
            } else if source.publisher?.format == .plain {
                Text("Reading only. This transcript has no timestamps.")
            } else if mediaRevision == nil {
                Text("Reading only. Audio isn’t downloaded.").font(.reading(.footnote))
            } else if !aligned(source) || duration == nil {
                Text("Reading only. Timing hasn’t been verified for this audio. Dynamic ads can shift passages.")
            } else {
                Text("Tap a timed passage to play from that point.")
            }
        }
    }

    private func passages(_ document: Transcript) -> some View {
        let length = aligned(document.source) ? duration : nil
        return LazyVStack(alignment: .leading, spacing: 22) {
            ForEach(document.cues.indices, id: \.self) { index in
                let cue = document.cues[index]
                let showTime = document.source.speechLocale == nil || length != nil
                let seconds = showTime ? cue.range.map { $0.lowerBound / 1000 } : nil
                let playable = Playback.LocalCue.fits(cue.range, in: length)
                let warning = length != nil && !playable
                    ? "Reading only. This time is outside the downloaded recording." : nil
                let span = document.highlight(match, in: index)
                // A phrase can cross subtitle boundaries. Only its first cue is selected.
                let selected = span != nil && match?.cue == index
                let label = VStack(alignment: .leading, spacing: 8) {
                    if let seconds {
                        HStack(spacing: 6) {
                            if playable { Image(systemName: "play.circle.fill").accessibilityHidden(true) }
                            Text(Double(seconds).clock).font(.code(.subheadline))
                        }
                        .font(.beach(.subheadline))
                        .foregroundStyle(playable ? Color.lagoon : Color.mutedInk)
                    }
                    if let warning { Text(warning).font(.reading(.footnote)) }
                    Text(highlight(cue.text, span, selected: selected)).font(.reading()).lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(Color.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background {
                    if selected { RoundedRectangle(cornerRadius: 14).fill(Color.seaGlass).padding(-9) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selected ? .isSelected : [])
                if playable, let seconds {
                    Button { playing = index } label: { label }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play from \(spokenTime(seconds)), \(cue.text)")
                        .accessibilityIdentifier("transcript.play.\(index)")
                } else {
                    label.textSelection(.enabled)
                        .accessibilityLabel([seconds.map(spokenTime), warning, cue.text].compactMap { $0 }
                            .joined(separator: ", "))
                }
            }
        }
        .id(document.source.revision)
    }

    private func highlight(_ text: String, _ range: Range<String.Index>?, selected: Bool) -> AttributedString {
        var result = AttributedString(text)
        if let range, let span = Range(range, in: result) {
            result[span].underlineStyle = .single
            if selected {
                result[span].inlinePresentationIntent = .stronglyEmphasized
                result[span].backgroundColor = Color.sun
                result[span].foregroundColor = Color.navy
            }
        }
        return result
    }

    @ViewBuilder private var notes: some View {
        Text("Episode notes").font(.beach(.title3)).foregroundStyle(Color.ink)
        Text(episode.summary.isEmpty ? "No description available." : episode.summary)
            .font(.reading()).lineSpacing(5).textSelection(.enabled)
        if let chapters = episode.chapters, app.policy.allowsNetwork {
            Link("Open publisher chapters", destination: chapters.url).frame(minHeight: 44)
        }
    }
}
