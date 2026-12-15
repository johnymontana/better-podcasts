import SwiftUI

struct FollowButton: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    var body: some View {
        let following = app.library.following.contains(show.id)
        Button { app.follow(show) } label: {
            Label(following ? "Following" : "Follow", systemImage: following ? "checkmark" : "plus")
                .frame(maxWidth: .infinity, minHeight: 36)
        }.accessibilityHint(following ? "Stop following this podcast" : "Add this podcast to your library")
    }
}

struct ShowView: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    @State private var episodes: [Episode] = []
    @State private var query = ""
    @State private var oldestFirst = false
    @State private var unplayed = false
    @State private var localOnly = false
    @State private var loading = false
    @State private var failure: String?
    @State private var source: String?
    @State private var next: EpisodeRepository.Cursor?
    @State private var request = UUID()
    @State private var loaded: Lookup?
    @State private var pageRequest: UUID?
    @State private var readFailed = false
    @State private var manualRefresh: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Lookup: Equatable {
        let showID: String
        let filter: EpisodeRepository.ShowFilter
        let snapshot: String?
        let feed: String?
    }

    private var lookup: Lookup {
        let records = app.library.records.values.filter { $0.episode.showID == show.id }
        let filter = EpisodeRepository.ShowFilter(
            title: query, oldestFirst: oldestFirst,
            finished: unplayed ? Set(records.filter(\.finished).map(\.episode.id)) : nil,
            verified: localOnly ? Set(records.compactMap {
                app.downloads.localURL(for: $0.episode) == nil ? nil : $0.episode.id
            }) : nil,
            retained: Set(records.map(\.episode.id)))
        return Lookup(showID: show.id, filter: filter, snapshot: app.snapshot?.id, feed: app.feedRevision)
    }

    var body: some View {
        let input = lookup
        let current = loaded == input
        let filtered = localOnly || !query.isEmpty || unplayed
        let preparing = app.preparingSnapshot && app.snapshot == nil
        let checkPublisher = phase == .active && !preparing && loaded?.showID == show.id
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                let header = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                    : AnyLayout(HStackLayout(spacing: 18))
                header {
                    Cover(show: show, radius: 17).frame(width: 122)
                    VStack(alignment: .leading, spacing: 7) {
                        if let topic = app.topic(for: show) {
                            Text(topic.label.uppercased()).font(.caption.bold()).tracking(1.1).foregroundStyle(Color.lagoon)
                        }
                        Text(show.title).font(.beach(.title)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                        Text(show.author).font(.subheadline).foregroundStyle(Color.mutedInk)
                    }
                }
                FollowButton(show: show).font(.headline)
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.action)
                TripButton(pin: .show(show.id))
                DiscussionSource(show: show)
                let controls = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout())
                controls {
                    Text("Episodes").font(.beach(.title2)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    if loading || pageRequest != nil { ProgressView().controlSize(.small).accessibilityLabel("Refreshing episodes") }
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Menu {
                        Picker("Sort", selection: $oldestFirst) {
                            Text("Newest first").tag(false)
                            Text("Oldest first").tag(true)
                        }
                        Toggle("Unplayed only", isOn: $unplayed)
                    } label: {
                        Label(oldestFirst ? "Oldest first" : "Newest first", systemImage: "arrow.up.arrow.down")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                    .accessibilityHint("Choose the episode order or show unplayed episodes only")
                }
                if let source {
                    Text(source).font(.subheadline).foregroundStyle(.secondary)
                }
                if preparing {
                    ProgressView("Preparing episode listings…")
                } else if current && !filtered && episodes.isEmpty && source == nil {
                    ContentUnavailableView("No cached episodes", systemImage: "tray",
                        description: Text("Connect to the internet to check this publisher’s feed."))
                }
                if !app.policy.allowsNetwork {
                    Text("Turn off Offline mode to check for new episodes.")
                        .font(.subheadline).foregroundStyle(Color.mutedInk)
                } else if let failure {
                    VStack(alignment: .leading, spacing: 8) {
                        if !episodes.isEmpty {
                            Text("Episodes may be out of date.").font(.subheadline.bold())
                        }
                        Text(failure).font(.subheadline).foregroundStyle(.secondary)
                        Button("Try again") { _ = startManualRefresh() }
                    }
                }
                AvailabilityPicker(localOnly: $localOnly)
                if readFailed {
                    Text("Couldn’t read the local episode list.")
                    Button("Retry local search") { Task { await readLocal(input) } }
                }
                if source != nil || filtered {
                    SearchField(text: $query, prompt: "Search episodes")
                    if current && filtered && episodes.isEmpty && !readFailed && pageRequest == nil && !preparing {
                        ContentUnavailableView {
                            Label(localOnly ? "No matching downloads" : "No matching episodes", systemImage: "magnifyingglass")
                        } actions: {
                            Button("Show all episodes") { query = ""; unplayed = false; localOnly = false }
                        }
                    }
                    if current || (readFailed && loaded?.filter == input.filter) {
                        LazyVStack(spacing: 0) {
                            ForEach(episodes) { episode in
                                EpisodeRow(episode: episode)
                                Divider().padding(.vertical, 16)
                            }
                        }
                    }
                    if current, let next {
                        Button("More episodes") { Task { await readLocal(input, after: next) } }
                            .frame(minHeight: 44).disabled(pageRequest != nil)
                    }
                }
                RecommendedShows(show: show)
            }
            .padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Show").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if app.policy.allowsNetwork { ShareLink(item: show.feed, subject: Text(show.title)) }
        }
        .refreshable { await startManualRefresh().value }
        .task(id: input) { await readLocal(input) }
        // Only opening the show or returning to the foreground starts an automatic check.
        .task(id: checkPublisher) {
            if checkPublisher {
                await refresh(manual: false)
            } else {
                cancelRefresh()
            }
        }
        .onDisappear { pageRequest = nil; cancelRefresh() }
    }

    private func startManualRefresh() -> Task<Void, Never> {
        let task = Task { await refresh(manual: true) }
        manualRefresh = task
        return task
    }

    private func cancelRefresh() {
        request = UUID()
        loading = false
        manualRefresh?.cancel()
    }

    private func readLocal(_ input: Lookup, after cursor: EpisodeRepository.Cursor? = nil) async {
        guard let repository = app.episodes, !Task.isCancelled, input == lookup,
              cursor == nil || cursor == next else { return }
        let token = UUID()
        pageRequest = token
        readFailed = false
        defer { if pageRequest == token { pageRequest = nil } }
        do {
            let page = try await repository.page(showID: input.showID, filter: input.filter, after: cursor)
            guard pageRequest == token, !Task.isCancelled, input == lookup else { return }
            if cursor == nil { episodes = page.episodes } else { episodes += page.episodes }
            next = page.next
            loaded = input
            if page.fromLibrary {
                source = "From your library"
            } else if let checked = page.revision?.checked {
                source = "Publisher · \(checked.formatted(date: .abbreviated, time: .shortened))"
            } else if let revision = page.revision, !episodes.isEmpty || !query.isEmpty || unplayed || localOnly {
                source = "Snapshot · \(revision.captured)"
            } else {
                source = nil
            }
        } catch is EpisodeRepository.ExpiredCursor {
            if pageRequest == token { await readLocal(input) }
        } catch {
            if pageRequest == token, !Task.isCancelled, input == lookup { readFailed = true }
        }
    }

    private func refresh(manual: Bool) async {
        guard phase == .active, !Task.isCancelled else { return }
        let token = UUID()
        request = token
        loading = true
        failure = nil
        defer { if request == token { loading = false } }
        do {
            guard app.policy.allowsNetwork else { return }
            let update = try await app.refresh(show, manual: manual)
            guard request == token, !Task.isCancelled else { return }
            if let message = update.status.lastError {
                if update.status.serverDeadline, let date = update.status.retry {
                    failure = message + " Retry after \(date.formatted(date: .abbreviated, time: .shortened))."
                } else {
                    failure = message
                }
            } else if let date = update.status.checked {
                source = "Publisher · \(date.formatted(date: .abbreviated, time: .shortened))"
            }
        } catch {
            guard request == token, !Task.isCancelled else { return }
            if !(error is CancellationError) { failure = "Couldn’t update the local episode list. Try again." }
        }
    }
}

struct EpisodeFacts: View {
    @Environment(AppModel.self) private var app
    let episode: Episode

    private func time(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(ceil(seconds))) sec" : seconds.listeningTime
    }

    var body: some View {
        let seconds = SearchRepository.remainingSeconds(episode, in: app.library)
        let date = episode.published?.formatted(date: .abbreviated, time: .omitted) ?? "Date unknown"
        let length = seconds.map { "\(time($0)) left at \(app.library.rate.formatted())×" } ?? "Duration unknown"
        Text("\(date) · \(length)")
            .monospacedDigit().foregroundStyle(Color.mutedInk)
    }
}

struct EpisodeRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let episode: Episode

    var body: some View {
        let show = app.shows[episode.showID]
        let record = app.library.records[episode.id]
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        layout {
            NavigationLink(value: DetailRoute(episode)) {
                HStack(spacing: 12) {
                    if let show, typeSize < .xxLarge {
                        Cover(show: show, radius: 9).frame(width: 64)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if let show {
                            Text(show.title).font(.caption.weight(.semibold)).foregroundStyle(Color.lagoon)
                                .accessibilityLabel("Episode from \(show.title)")
                        }
                        Text(episode.title).font(.headline).foregroundStyle(Color.ink)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                        EpisodeFacts(episode: episode).font(.caption)
                        HStack(spacing: 5) {
                            if record?.finished == true {
                                Label("Played", systemImage: "checkmark.circle")
                            }
                            if record?.saved == true {
                                Image(systemName: "bookmark.fill").accessibilityLabel("Saved")
                            }
                            if app.downloads.localURL(for: episode) != nil {
                                Label("Downloaded", systemImage: "arrow.down.circle.fill")
                            }
                        }.font(.caption).foregroundStyle(Color.lagoon)
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .accessibilityIdentifier("episode." + episode.id)
            HStack(spacing: 0) {
                PlayButton(episode: episode)
                DownloadButton(episode: episode)
                EpisodeMenu(episode: episode)
            }
        }.buttonStyle(.plain)
    }
}

struct PlayButton: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    var prominent = false
    var localOnly = false

    var body: some View {
        let current = app.player.episode?.id == episode.id
        let starting = app.player.startingID == episode.id
        let playing = current && app.player.isPlaying
        let resume = (app.library.records[episode.id]?.resumeAt ?? 0) > 0
        let action = starting ? "Cancel" : playing ? "Pause" : resume ? "Resume" : "Play"
        Button { app.toggle(episode, localOnly: localOnly) } label: {
            HStack(spacing: 7) {
                if starting || (current && app.player.isBuffering && app.player.startingID == nil) {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.subheadline.bold())
                }
                if prominent { Text(action).font(.headline) }
            }
            .foregroundStyle(prominent ? Color.white : Color.lagoon)
            .frame(minWidth: 36, maxWidth: prominent ? .infinity : 36, minHeight: prominent ? 50 : 36)
            .background(prominent ? Color.action : Color.seaGlass, in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(action) \(episode.title)")
        .accessibilityIdentifier("\(playing ? "Pause" : "Play") \(episode.title)")
    }
}

struct DownloadButton: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    @State private var confirm = false

    var body: some View {
        let pins = app.downloads.manifest[episode.id]?.pins ?? []
        let pending = app.downloads.progress(for: episode)
        Group {
            if app.downloads.localURL(for: episode) != nil {
                Button { confirm = true } label: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.lagoon)
                }
                .accessibilityLabel("Remove download")
            } else if let progress = pending {
                Button {
                    if pins == [.manual] { app.downloads.cancel(episode) }
                    else { confirm = true }
                } label: {
                    ZStack {
                        Circle().stroke(Color.seaGlass, lineWidth: 2)
                        Circle().trim(from: 0, to: max(0.03, progress)).stroke(Color.lagoon, lineWidth: 2)
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "stop.fill").font(.caption2)
                    }.frame(width: 21, height: 21)
                }.accessibilityLabel("Cancel download").accessibilityValue(progress.formatted(.percent))
            } else {
                Button { app.download(episode) } label: { Image(systemName: "arrow.down.circle") }
                    .accessibilityLabel("Download episode")
            }
        }
        .confirmationDialog(pending == nil ? "Remove this download?" : "Cancel this download?",
                            isPresented: $confirm, titleVisibility: .visible) {
            ForEach(pins.sorted { app.pinName($0) < app.pinName($1) }, id: \.self) { pin in
                Button(pins == [.manual] ? "Remove Download" : "Release \(app.pinName(pin))", role: .destructive) {
                    app.release(pin, for: episode)
                }
            }
        } message: {
            Text("Used by \(pins.map { app.pinName($0) }.sorted().joined(separator: ", ")). The last pin removes the file.")
        }
        .buttonStyle(.plain).foregroundStyle(Color.lagoon).font(.title3)
        .frame(minWidth: 44, minHeight: 44)
    }
}

struct EpisodeMenu: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    @State private var creating = false

    var body: some View {
        let record = app.library.records[episode.id]
        Menu {
            Button { app.bookmark(episode) } label: {
                if record?.saved == true { Label("Remove from Saved", systemImage: "bookmark.slash") }
                else { Label("Save Episode", systemImage: "bookmark") }
            }
            Menu {
                Button { creating = true } label: { Label("New Playlist", systemImage: "plus") }
                ForEach(app.library.playlists) { list in
                    let added = list.episodeIDs.contains(episode.id)
                    Button { app.add(episode, to: list) } label: {
                        Label(list.name, systemImage: added ? "checkmark" : "music.note.list")
                    }.disabled(added)
                }
            } label: { Label("Add to Playlist", systemImage: "text.badge.plus") }
            if app.library.queue.episodeIDs.contains(episode.id) {
                Button {
                    let queue = app.library.queue
                    app.replaceEpisodes(in: queue.id, with: queue.episodeIDs.filter { $0 != episode.id })
                } label: {
                    Label("Remove from Queue", systemImage: "text.badge.minus")
                }
            } else if app.player.episode?.id != episode.id {
                Button { app.enqueue(episode, next: true) } label: { Label("Play Next", systemImage: "text.insert") }
                Button { app.enqueue(episode, next: false) } label: { Label("Play Last", systemImage: "text.append") }
            }
            NavigationLink(value: SimilarRoute(episode: episode)) {
                Label("More like this", systemImage: "square.stack")
            }
            Divider()
            Button { app.markPlayed(episode) } label: {
                if record?.finished == true { Label("Mark Unplayed", systemImage: "circle") }
                else { Label("Mark Played", systemImage: "checkmark.circle") }
            }
            if app.policy.allowsNetwork { ShareLink(item: episode.audioURL, subject: Text(episode.title)) }
        } label: {
            Image(systemName: "ellipsis").font(.headline).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("More actions for \(episode.title)")
        .accessibilityIdentifier("Episode options")
        .playlistNameAlert(isPresented: $creating) { app.createPlaylist($0, episode: episode) }
    }
}

struct EpisodeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let episode: Episode

    var body: some View {
        let show = app.shows[episode.showID]
        let saved = app.library.records[episode.id]?.saved == true
        let downloaded = app.downloads.localURL(for: episode) != nil
        let progress = app.downloads.progress(for: episode)
        let playable = downloaded || app.policy.allowsNetwork
        ScrollView {
            VStack(spacing: 20) {
                if let show {
                    Cover(show: show, radius: 20).frame(width: 156)
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
                }
                Text(episode.title).font(.beach(.title)).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if let show {
                    NavigationLink(value: DetailRoute(show)) {
                        HStack {
                            Text(show.title)
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.font(.headline).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                    }.padding(.vertical, -12)
                }
                VStack(spacing: 4) {
                    EpisodeFacts(episode: episode)
                    if downloaded {
                        Text("Downloaded").foregroundStyle(Color.lagoon)
                    } else if let progress {
                        Text(app.policy.allowsNetwork ? "Downloading · \(progress.formatted(.percent))" : "Download paused")
                    } else {
                        Text("Not downloaded")
                    }
                    if !playable { Text("Offline mode · Audio unavailable") }
                }.font(.subheadline).foregroundStyle(Color.mutedInk).multilineTextAlignment(.center)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    if playable || app.player.episode?.id == episode.id && app.player.isPlaying {
                        PlayButton(episode: episode, prominent: true, localOnly: downloaded)
                    } else {
                        Button {
                            guard app.policy.state == .offline else { return }
                            app.download(episode)
                        } label: {
                            Label("Download options", systemImage: "arrow.down.circle")
                                .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.action)
                        .disabled(app.policy.state == .stopping)
                    }
                    HStack(spacing: 10) {
                        Button { app.bookmark(episode) } label: {
                            CircleIcon(name: saved ? "bookmark.fill" : "bookmark")
                        }.accessibilityLabel(saved ? "Remove from Saved" : "Save Episode")
                        if playable && app.downloads.manifest[episode.id]?.state == .failed {
                            Button("Retry download") { app.download(episode) }
                                .font(.headline).frame(minHeight: 44)
                        } else if playable || progress != nil {
                            DownloadButton(episode: episode).background(Color.seaGlass, in: Circle())
                        }
                    }.foregroundStyle(Color.lagoon)
                }
                Text(episode.summary.isEmpty ? "No description available." : episode.summary)
                    .lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TranscriptSection(episode: episode)
                if let show { DiscussionSource(show: show, episodeID: episode.id) }
                NavigationLink(value: SimilarRoute(episode: episode)) {
                    HStack {
                        Text("More like this").font(.beach(.title2))
                        Spacer()
                        Image(systemName: "chevron.right").font(.headline).accessibilityHidden(true)
                    }.frame(minHeight: 44).foregroundStyle(Color.lagoon)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20).frame(maxWidth: 660).frame(maxWidth: .infinity)
        }.navigationTitle("Episode").navigationBarTitleDisplayMode(.inline)
            .background(Color.sand.ignoresSafeArea())
            .toolbar { EpisodeMenu(episode: episode) }
    }
}
