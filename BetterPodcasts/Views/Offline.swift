import SwiftUI

struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryPresentation.self) private var presentation

    var body: some View {
        let records = app.library.records.values.map(\.episode)
            .filter { app.downloads.manifest[$0.id]?.pins.isEmpty == false }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        let totals = app.tripSummary(records)
        let pin = app.tripChoice ?? .playlist(app.library.queue.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostcardTitle(title: "Offline")
                Horizon()
                VStack(alignment: .leading, spacing: 7) {
                    readiness(totals)
                    if totals.ready.isEmpty {
                        NavigationLink(value: LibraryRoute.playlist(app.library.queue.id)) {
                            Label("View Up Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                                .font(.beach(.headline)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                        }
                    }
                    Divider().padding(.vertical, 4)
                    OfflineModeSection()
                }
                .font(.reading(.subheadline))
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.foam, in: RoundedRectangle(cornerRadius: 24))
                VStack(alignment: .leading, spacing: 8) {
                    let title = heading("Prepare for a trip")
                    let selector = Menu {
                        ForEach([app.library.queue] + app.library.playlists) { list in
                            Button(list.name) { app.tripChoice = .playlist(list.id) }
                        }
                        ForEach(app.library.trips.filter { $0.window != nil }, id: \.pin) { trip in
                            Button(app.pinName(trip.pin)) { app.tripChoice = trip.pin }
                        }
                        Button("Shows") { presentation.choosingShow = true }
                    } label: {
                        HStack {
                            Label(app.pinName(pin), systemImage: "music.note.list").font(.beach(.headline))
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.bold())
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("Prepare \(app.pinName(pin))")
                    ViewThatFits {
                        HStack { title.fixedSize(); Spacer(); selector.fixedSize() }
                        VStack(alignment: .leading) { title; selector }
                    }
                    TripPanel(pin: pin, window: Bindable(app).tripWindowDraft, fromShortcut: true).id(pin)
                }
                if !totals.missing.isEmpty {
                    heading(app.policy.allowsNetwork ? "Transfers and missing audio" : "Paused and missing audio")
                    ForEach(totals.missing) { episode in
                        VStack(alignment: .leading) {
                            EpisodeRow(episode: episode)
                            if let progress = app.downloads.progress(for: episode) {
                                ProgressView(value: progress).accessibilityLabel("Download \(episode.title)")
                            } else if let reason = app.downloads.manifest[episode.id]?.retry {
                                Text(reason).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                            }
                        }
                    }
                }
                heading("On this device")
                if totals.ready.isEmpty {
                    Text("No downloads").foregroundStyle(Color.mutedInk)
                    Text("Tap the download button on an episode to listen offline.").font(.reading(.subheadline))
                }
                LazyVStack(spacing: 16) {
                    ForEach(totals.ready) { EpisodeRow(episode: $0) }
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20).frame(maxWidth: 780).frame(maxWidth: .infinity)
        }
        .padding(.top, 4)
        .background(Color.sand.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.cachedArtworkOnly, true)
        .accessibilityIdentifier("offline.scroll")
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
                    .font(.beach(.subheadline)).foregroundStyle(Color.verified)
                if totals.seconds > 0 {
                    Text(totals.seconds.rounded(.up).clock).font(.code(.largeTitle))
                        .accessibilityLabel("\(totals.seconds.spokenDuration) remaining")
                }
                let info = "\(totals.ready.count) downloaded · \(totals.bytes.fileSize)"
                let rate = app.library.rate.formatted()
                Text("\(info) · \(rate)×")
                    .foregroundStyle(Color.mutedInk)
                    .accessibilityLabel("\(info) · \(rate) times speed")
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
    @Environment(LibraryPresentation.self) private var presentation
    let pin: DownloadManifest.Pin

    var body: some View {
        Button { presentation.trip = pin } label: {
            Label("Make available offline", systemImage: "arrow.down.circle").frame(minHeight: 44)
        }
    }
}

struct TripSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var window: Int?
    let pin: DownloadManifest.Pin

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PostcardTitle(title: app.pinName(pin))
                    TripPanel(pin: pin, window: $window)
                }.padding(20).frame(maxWidth: 700)
            }
            .background(Color.sand.ignoresSafeArea())
            .catalogDestinations(app)
            .navigationTitle("Prepare for a trip").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .errorAlert(app)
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
                .font(.beach(.headline)).accessibilityAddTraits(.isHeader)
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
    @Environment(LibraryPresentation.self) private var presentation
    @Environment(\.activeDestination) private var activeDestination
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    let pin: DownloadManifest.Pin
    @Binding var window: Int?
    var fromShortcut = false
    @State private var preview: [Episode] = []
    @State private var free: Int64?
    @State private var covers: Int?
    @State private var loading = false
    @State private var reload = UUID()
    @State private var requestedRefresh = false
    @State private var statusVisible = false

    private var preparing: Bool { presentation.preparing.contains(pin) }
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
                    if app.policy.allowsNetwork { Button("Try again") { requestedRefresh = true; reload = UUID() } }
                } else {
                    Text("Add an episode or choose another playlist.").foregroundStyle(Color.mutedInk)
                }
            } else {
                progress(summary, selection: episodes.map(\.id))
                Text(space(summary)).foregroundStyle(Color.mutedInk)
                if !summary.missing.isEmpty {
                    MissingAudio(episodes: summary.missing).id(limit)
                }
                Text(app.policy.allowsNetwork ? "Wi-Fi or cellular as allowed by iOS." : "Offline mode is on. Transfers are paused.")
                if summary.needsSpace(free) {
                    Label("Not enough space. Free storage and retry.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.ink)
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
                    .font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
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
                Button("Remove pin", role: .destructive) {
                    presentation.review = .init(
                        title: "Remove the \(app.pinName(pin)) pin?", message: retention(plan), action: "Remove pin"
                    ) { [app, pin] in
                        guard app.library.trip(pin) == plan else {
                            app.error = "This trip changed. Review it before removing its pin."
                            return
                        }
                        app.unpin(pin)
                    }
                }.frame(minHeight: 44)
            }
            NotesPreparation(episodes: episodes)
            if app.speech != nil { SpeechPreparation() }
        }
        .font(.reading(.subheadline))
        .fixedSize(horizontal: false, vertical: true)
        .task(id: phase) { if phase == .active { free = await app.capacity() } }
        .task(id: reload) { await loadWindow() }
        .onChange(of: window) { reload = UUID() }
        .onChange(of: app.policy.allowsNetwork) { reload = UUID() }
        .onChange(of: plan?.window) { if plan == nil { reload = UUID() } }
    }

    private func progress(_ summary: TripSummary, selection: [String]) -> some View {
        let ready = "\(summary.ready.count) of \(summary.count) ready"
        let prepared = summary.isPrepared(for: plan, previewing: window != nil)
        let rate = app.library.rate.formatted()
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                Text(ready).font(.beach(.subheadline)).accessibilityHidden(true)
                Spacer(minLength: 0)
                if summary.allPlayed {
                    Text("All downloads played")
                } else if summary.seconds > 0 {
                    Text("\(summary.seconds.rounded(.up).clock) at \(rate)×")
                        .font(.code(.subheadline)).foregroundStyle(Color.mutedInk)
                        .accessibilityLabel("\(summary.seconds.spokenDuration) remaining at \(rate) times speed")
                }
            }
            ProgressView(value: Double(summary.ready.count), total: Double(summary.count))
                .tint(.lagoon)
                .accessibilityIdentifier("Available offline")
                .accessibilityLabel("Trip readiness").accessibilityValue(ready)
            layout {
                if prepared {
                    Label("Available offline", systemImage: "checkmark.circle.fill")
                        .font(.beach(.headline)).foregroundStyle(Color.verified)
                        .accessibilityIdentifier("trip.ready")
                }
                Spacer(minLength: 0)
                // Keep the row's height stable when it scrolls out of view.
                TripFlair(selection: selection, ready: prepared)
                    .transaction { transaction in
                        if !statusVisible || !activeDestination { transaction.disablesAnimations = true }
                    }
            }
            if summary.unknownDurations > 0 { Text("Unknown duration · \(summary.unknownDurations)") }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.bounds(of: .scrollView)?.intersects(CGRect(origin: .zero, size: proxy.size)) == true
        } action: { statusVisible = $0 }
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
                if changed { confirmPreparation(episodes, summary: summary) }
                else { prepare(episodes) }
            } label: {
                Label(title, systemImage: "arrow.down.circle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .primaryAction()
            .disabled(preparing)
        }
    }

    private func confirmPreparation(_ episodes: [Episode], summary: TripSummary) {
        let warning = plan.map { "\n" + retention($0) } ?? ""
        let revision = app.listingVersion
        let selected = window
        let previous = plan
        presentation.review = .init(
            title: "Prepare \(app.pinName(pin))?",
            message: "\(summary.count) episodes · \(space(summary))\(warning)",
            action: "Prepare now", role: nil
        ) {
            let unchanged = switch pin {
            case .playlist(let id): app.library.playlist(id)?.episodeIDs == episodes.map(\.id)
            case .show: selected == window && revision == app.listingVersion
            case .manual: false
            }
            guard unchanged, previous == plan,
                  !fromShortcut || pin == (app.tripChoice ?? .playlist(app.library.queue.id)) else {
                app.error = "This trip changed. Review it before preparing it again."
                return
            }
            prepare(episodes)
        }
    }

    private func prepare(_ episodes: [Episode]) {
        let selected = window
        let size: Int? = if case .show = pin { limit } else { nil }
        presentation.preparing.insert(pin)
        Task {
            await app.prepareTrip(pin, episodes: episodes, window: size)
            free = await app.capacity()
            presentation.preparing.remove(pin)
            if selected == window, !fromShortcut || app.tripChoice == pin { window = nil }
        }
    }

    private func loadWindow() async {
        guard case .show(let id) = pin, let show = app.shows[id], window != nil || plan == nil else { return }
        loading = true
        let refresh = requestedRefresh || !fromShortcut
        requestedRefresh = false
        let items = try? await app.tripWindow(for: show, limit: limit, refreshIfEmpty: refresh)
        guard !Task.isCancelled else { return }
        preview = items ?? []
        loading = false
    }
}

struct OfflineEpisode: Hashable {
    let id: String
}

private struct MissingAudio: View {
    @Environment(AppModel.self) private var app
    let episodes: [Episode]
    @State private var expanded: Bool?

    var body: some View {
        let showing = Binding(get: { expanded ?? (episodes.count == 1) }, set: { expanded = $0 })
        DisclosureGroup(isExpanded: showing) {
            ForEach(episodes) { episode in
                let show = app.shows[episode.showID]?.title ?? "Unknown show"
                NavigationLink(value: OfflineEpisode(id: episode.id)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(episode.title).font(.beach(.headline)).foregroundStyle(Color.ink)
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
        } label: {
            Text("Missing audio · \(episodes.count)").font(.beach(.headline))
                .foregroundStyle(Color.lagoon).frame(minHeight: 44)
        }
        .tint(.lagoon)
        .accessibilityValue(showing.wrappedValue ? "Expanded" : "Collapsed")
    }
}

private extension Int64 {
    var fileSize: String { self == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension Double {
    var spokenDuration: String {
        Duration.seconds(rounded(.up)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}
