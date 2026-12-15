import SwiftUI

struct DownloadsView: View {
    var isTabRoot = true
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    @State private var choice: DownloadManifest.Pin?
    @State private var choosingShow = false

    var body: some View {
        let records = app.library.records.values.map(\.episode)
            .filter { app.downloads.manifest[$0.id]?.pins.isEmpty == false }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        let totals = app.tripSummary(records)
        let pin = choice ?? .playlist(app.library.queue.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostcardTitle(title: "Offline")
                VStack(spacing: 0) {
                    CoastArt().frame(height: width == .regular ? 208 : 107).clipped().accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 7) {
                        readiness(totals)
                        if totals.ready.isEmpty {
                            NavigationLink {
                                PlaylistView(id: app.library.queue.id)
                                    .environment(\.cachedArtworkOnly, true)
                            } label: {
                                Label("View Up Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                                    .font(.headline).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                            }
                        }
                        Divider().padding(.vertical, 4)
                        OfflineModeSection()
                    }
                    .font(.subheadline)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.foam)
                }.clipShape(RoundedRectangle(cornerRadius: 24))
                VStack(alignment: .leading, spacing: 8) {
                    let title = heading("Prepare for a trip")
                    let selector = Menu {
                        ForEach([app.library.queue] + app.library.playlists) { list in
                            Button(list.name) { choice = .playlist(list.id) }
                        }
                        ForEach(app.library.trips.filter { $0.window != nil }, id: \.pin) { trip in
                            Button(app.pinName(trip.pin)) { choice = trip.pin }
                        }
                        Button("Shows") { choosingShow = true }
                    } label: {
                        HStack {
                            Label(app.pinName(pin), systemImage: "music.note.list").font(.headline)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.bold())
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("Prepare \(app.pinName(pin))")
                    ViewThatFits {
                        HStack { title.fixedSize(); Spacer(); selector.fixedSize() }
                        VStack(alignment: .leading) { title; selector }
                    }
                    TripPanel(pin: pin).id(pin)
                }
                if !totals.missing.isEmpty {
                    heading(app.policy.allowsNetwork ? "Transfers and missing audio" : "Paused and missing audio")
                    ForEach(totals.missing) { episode in
                        VStack(alignment: .leading) {
                            EpisodeRow(episode: episode)
                            if let progress = app.downloads.progress(for: episode) {
                                ProgressView(value: progress).accessibilityLabel("Download \(episode.title)")
                            } else if let reason = app.downloads.manifest[episode.id]?.retry {
                                Text(reason).font(.subheadline).foregroundStyle(Color.mutedInk)
                            }
                        }
                    }
                }
                heading("On this device")
                if totals.ready.isEmpty {
                    Text("No downloads").foregroundStyle(Color.mutedInk)
                    Text("Tap the download button on an episode to listen offline.").font(.subheadline)
                }
                LazyVStack(spacing: 16) {
                    ForEach(totals.ready) { EpisodeRow(episode: $0) }
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20).frame(maxWidth: 780).frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .toolbar(isTabRoot ? .hidden : .visible, for: .navigationBar)
        .sheet(isPresented: $choosingShow) {
            let selectedID: String? = if case .show(let id) = pin { id } else { nil }
            ShowPicker(selectedID: selectedID, allowsNone: false) { id in
                if let id { choice = .show(id) }
            }
        }
        .onChange(of: app.library.playlists) {
            if case .playlist(let id) = choice, app.library.playlist(id) == nil { choice = nil }
        }
    }

    private func readiness(_ totals: TripSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if totals.ready.isEmpty {
                Label("No audio downloaded", systemImage: "tray")
                    .font(.beach(.title2))
                Text("Downloads need an internet connection and Offline mode turned off.")
                    .foregroundStyle(Color.mutedInk)
            } else {
                Label(totals.allPlayed ? "All downloads played" : "Ready to play",
                      systemImage: totals.allPlayed ? "arrow.counterclockwise" : "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.lagoon)
                if totals.seconds > 0 {
                    Text(totals.seconds.listeningTime).font(.beach(.largeTitle)).monospacedDigit()
                }
                Text("\(totals.ready.count) downloaded · \(totals.bytes.fileSize) · \(app.library.rate.formatted())×")
                if totals.unknownDurations > 0 { Text("Unknown duration · \(totals.unknownDurations)") }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Offline audio")
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
    }
}

struct TripButton: View {
    @Environment(AppModel.self) private var app
    @State private var showing = false
    let pin: DownloadManifest.Pin

    var body: some View {
        Button { showing = true } label: {
            Label("Make available offline", systemImage: "arrow.down.circle").frame(minHeight: 44)
        }
        .sheet(isPresented: $showing) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PostcardTitle(title: app.pinName(pin))
                        TripPanel(pin: pin)
                    }.padding(20).frame(maxWidth: 700)
                }
                .background(Color.sand.ignoresSafeArea())
                .catalogDestinations(app)
                .navigationTitle("Prepare for a trip").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { showing = false } }
                .errorAlert(app)
            }
        }
    }
}

private struct NotesPreparation: View {
    @Environment(AppModel.self) private var app
    let episodes: [Episode]

    var body: some View {
        let progress = app.indexProgress
        let running = app.indexWork != nil && !app.transcribing
        VStack(alignment: .leading, spacing: 6) {
            Label("Notes for search", systemImage: "text.magnifyingglass")
                .font(.headline).accessibilityAddTraits(.isHeader)
            if let progress, !progress.complete {
                let count = "\(progress.cursor) of \(progress.total) notes"
                ProgressView(value: Double(progress.cursor), total: Double(max(1, progress.total)))
                    .accessibilityLabel("Preparing notes").accessibilityValue(count)
                Text(count).monospacedDigit()
            } else if let progress {
                Text(progress.total == 0 ? "No notes in cached episodes." : "Prepared notes · \(progress.total)")
            }
            if let message = app.indexMessage { Text(message) }
            if !running && progress?.complete != false {
                Text("Optional. Start with this selection, downloads and saved episodes. Search stays available.")
                    .foregroundStyle(Color.mutedInk)
                Button("Prepare notes") { app.prepareNotes(for: episodes) }
                    .accessibilityLabel("Prepare notes now")
                    .disabled(app.search == nil)
                    .frame(minHeight: 44)
            } else {
                HStack(spacing: 24) {
                    if !running {
                        Button("Resume") { app.prepareNotes() }
                            .accessibilityLabel("Resume preparing notes")
                    }
                    if progress?.stopped != true {
                        Button("Stop") { app.stopNotes() }
                            .accessibilityLabel("Stop preparing notes")
                            .disabled(app.indexStopping)
                    }
                }.frame(minHeight: 44)
            }
        }
        .disabled(app.transcribing)
        .buttonStyle(.borderless).tint(.lagoon)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct TripPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    let pin: DownloadManifest.Pin
    @State private var window: Int?
    @State private var preview: [Episode] = []
    @State private var free: Int64?
    @State private var covers: Int?
    @State private var loading = false
    @State private var preparing = false
    @State private var confirming = false
    @State private var removing = false
    @State private var reload = UUID()

    private var plan: Trip? { app.library.trip(pin) }
    private var limit: Int { window ?? plan?.window ?? 5 }
    private var items: [Episode] {
        if case .playlist(let id) = pin, let list = app.library.playlist(id) {
            return app.library.episodes(in: list)
        }
        if window == nil, let plan { return plan.episodeIDs.compactMap { app.library.records[$0]?.episode } }
        return preview
    }

    var body: some View {
        let episodes = items
        let summary = app.tripSummary(episodes)
        VStack(alignment: .leading, spacing: 10) {
            if case .show = pin {
                Stepper("Newest episodes · \(limit)", value: Binding(get: { limit }, set: {
                    preview = []
                    window = $0
                }), in: Trip.windows)
                if window == nil && plan != nil {
                    Button("Preview latest episodes") { window = limit }
                }
            }
            if loading {
                ProgressView("Checking episodes…")
            } else if episodes.isEmpty {
                if case .show = pin {
                    Text(app.policy.allowsNetwork ? "No episodes available." : "No cached episodes. Turn off Offline mode to refresh.")
                    if app.policy.allowsNetwork { Button("Try again") { reload = UUID() } }
                } else {
                    Text("Add an episode or choose another playlist.").foregroundStyle(Color.mutedInk)
                }
            } else {
                progress(summary)
                Text(space(summary)).foregroundStyle(Color.mutedInk)
                if !summary.missing.isEmpty {
                    MissingAudio(episodes: summary.missing).id(limit)
                }
                Text(app.policy.allowsNetwork ? "Wi-Fi or cellular as allowed by iOS." : "Offline mode is on. Transfers are paused.")
                if summary.needsSpace(free) {
                    Label("Not enough space. Free storage and retry.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.coral)
                }
                if let plan {
                    Text("Last sync · \(plan.lastSync.formatted(date: .abbreviated, time: .shortened))")
                    if !plan.skipped.isEmpty { Text("Canceled · \(plan.skipped.count) skipped") }
                }
                actions(episodes, summary: summary)
                if plan != nil, case .playlist(let id) = pin, let list = app.library.playlist(id) {
                    PlaylistPlaybackControls(list: list)
                }
                let shows = Set(episodes.map(\.showID))
                Text("\(covers ?? 0) of \(shows.count) covers cached. Audio plays without transcripts or speech models.")
                    .font(.footnote).foregroundStyle(Color.mutedInk)
                    .task(id: shows) {
                        var count = 0
                        for id in shows {
                            guard !Task.isCancelled else { return }
                            if let show = app.shows[id], await app.artwork.cachedCover(show) != nil { count += 1 }
                        }
                        if !Task.isCancelled { covers = count }
                    }
                    .id(app.artworkRevision)
            }
            if let plan {
                Button("Remove pin", role: .destructive) { removing = true }.frame(minHeight: 44)
                    .confirmationDialog("Remove the \(app.pinName(pin)) pin?", isPresented: $removing, titleVisibility: .visible) {
                        Button("Remove pin", role: .destructive) { app.unpin(pin) }
                    } message: { Text(retention(plan)) }
            }
            NotesPreparation(episodes: episodes)
            if app.speech != nil { SpeechPreparation() }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: phase) { if phase == .active { free = await app.capacity() } }
        .task(id: reload) { await loadWindow() }
        .onChange(of: window) { reload = UUID() }
        .onChange(of: app.policy.allowsNetwork) { reload = UUID() }
        .onChange(of: plan?.window) { if plan == nil { reload = UUID() } }
    }

    private func progress(_ summary: TripSummary) -> some View {
        let ready = "\(summary.ready.count) of \(summary.count) ready"
        let time = summary.allPlayed ? "All downloads played" :
            (summary.seconds > 0 ? "\(summary.seconds.listeningTime) at \(app.library.rate.formatted())×" : "")
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits {
                HStack { Text(ready).bold().fixedSize(); Spacer(); Text(time).fixedSize() }
                VStack(alignment: .leading) { Text(ready).bold(); Text(time) }
            }
            ProgressView(value: Double(summary.ready.count), total: Double(summary.count))
                .accessibilityLabel("Available offline").accessibilityValue(ready)
                .animation(reduceMotion ? nil : .easeInOut, value: summary.ready.count)
            if summary.unknownDurations > 0 { Text("Unknown duration · \(summary.unknownDurations)") }
        }
    }

    private func space(_ summary: TripSummary) -> String {
        var parts = ["\(summary.bytes.fileSize) saved"]
        if !summary.missing.isEmpty { parts.append("≈ \(summary.remainingBytes.fileSize) left") }
        if summary.unknownSizes > 0 { parts.append("\(summary.unknownSizes) sizes unknown") }
        parts.append(free.map { "\($0.fileSize) free" } ?? "Free space unknown")
        return parts.joined(separator: " · ")
    }

    private func retention(_ trip: Trip) -> String {
        let others = Set(trip.pinnedIDs.flatMap { app.downloads.manifest[$0]?.pins ?? [] }).subtracting([pin])
        let names = others.map { app.pinName($0) }.sorted()
        return "Files without another pin will be removed." +
            (names.isEmpty ? "" : " Shared files stay for \(names.joined(separator: ", ")).")
    }

    @ViewBuilder
    private func actions(_ episodes: [Episode], summary: TripSummary) -> some View {
        let active = plan?.episodeIDs.contains { id in
            let item = app.downloads.manifest[id]
            return item?.state == .pending && item?.pins.contains(pin) == true
        } == true
        let changed = plan?.episodeIDs != episodes.map(\.id) || window != nil
        if active || preparing {
            Button("Cancel preparation") { app.cancelTrip(pin) }.frame(minHeight: 44)
        }
        if !app.policy.allowsNetwork && !summary.missing.isEmpty {
            Button("Turn off Offline mode") { app.setOffline(false) }
                .disabled(app.policy.state == .stopping).frame(minHeight: 44)
        } else if changed || (!active && (!summary.missing.isEmpty || plan?.skipped.isEmpty == false)) {
            let title = changed ? "Make available offline" : "Retry missing items"
            Button {
                if changed { confirming = true }
                else { prepare(episodes) }
            } label: {
                Label(title, systemImage: "arrow.down.circle")
                    .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.action)
            .disabled(preparing)
            .confirmationDialog("Prepare \(app.pinName(pin))?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Prepare now") { prepare(episodes) }
            } message: {
                let warning = plan.map { "\n" + retention($0) } ?? ""
                Text("\(summary.count) episodes · \(space(summary))\(warning)")
            }
        } else if summary.missing.isEmpty {
            Label("Available offline", systemImage: "checkmark.circle.fill").foregroundStyle(Color.lagoon)
        }
    }

    private func prepare(_ episodes: [Episode]) {
        let selected = window
        let size: Int? = if case .show = pin { limit } else { nil }
        preparing = true
        Task {
            await app.prepareTrip(pin, episodes: episodes, window: size)
            free = await app.capacity()
            preparing = false
            if selected == window { window = nil }
        }
    }

    private func loadWindow() async {
        guard case .show(let id) = pin, let show = app.shows[id], window != nil || plan == nil else { return }
        loading = true
        let items = try? await app.tripWindow(for: show, limit: limit)
        guard !Task.isCancelled else { return }
        preview = items ?? []
        loading = false
    }
}

private struct MissingAudio: View {
    @Environment(AppModel.self) private var app
    let episodes: [Episode]
    @State private var expanded: Bool?

    var body: some View {
        let showing = expanded ?? (episodes.count == 1)
        Button { expanded = !showing } label: {
            HStack {
                Text("Missing audio · \(episodes.count)").font(.headline)
                Spacer()
                Image(systemName: showing ? "chevron.up" : "chevron.down").accessibilityHidden(true)
            }
            .foregroundStyle(Color.lagoon).frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityValue(showing ? "Expanded" : "Collapsed")
        if showing {
            ForEach(episodes) { episode in
                let show = app.shows[episode.showID]?.title ?? "Unknown show"
                NavigationLink {
                    EpisodeView(episode: episode).environment(\.cachedArtworkOnly, true)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(episode.title).font(.headline).foregroundStyle(Color.ink)
                            Text(show).foregroundStyle(Color.mutedInk)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(Color.lagoon)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("\(episode.title), \(show)")
            }
        }
    }
}

private extension Int64 {
    var fileSize: String { self == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
