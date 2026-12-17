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

// The path owns the in-memory page and filters. Rebuilding a split view
// is neither a new selection nor permission to check the publisher again.
@MainActor @Observable
final class ShowSession: Identifiable {
    nonisolated let id: String
    let show: Podcast
    let listing = ShowListing()
    var query = ""
    var oldestFirst = false
    var unplayed = false
    var localOnly = false
    var checked = false
    var failure: String?
    var lastCheck: Date?
    var position: String?

    init(_ show: Podcast) {
        id = show.id
        self.show = show
    }
}

struct ShowView: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    @Bindable var session: ShowSession
    @Environment(\.activeDestination) private var active
    private var listing: ShowListing { session.listing }
    @State private var loading = false
    @State private var request = UUID()
    @State private var manualRefresh: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder
    private func source(for page: ShowListing.Page) -> some View {
        switch page.source {
        case .library: Text("From your library")
        case .downloads: Text("On this device")
        case .listings:
            if let checked = page.revision?.checked {
                let date = max(checked, session.lastCheck ?? checked)
                Text("Publisher · \(date.formatted(date: .abbreviated, time: .shortened))")
                    .accessibilityIdentifier("show.publisher.\(date.timeIntervalSince1970)")
            } else if let revision = page.revision {
                Text("Snapshot · \(revision.captured)")
            }
        }
    }

    var body: some View {
        let input = app.showLookup(show.id, title: session.query, oldestFirst: session.oldestFirst,
                                   unplayed: session.unplayed, localOnly: session.localOnly)
        let page = listing.result(for: input)
        let preparing = app.preparingSnapshot && app.snapshot == nil
        let checkPublisher = active && phase == .active && !preparing && listing.opened(show.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                let header = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                    : AnyLayout(HStackLayout(spacing: 18))
                header {
                    Cover(show: show, radius: 17).frame(width: 122)
                    VStack(alignment: .leading, spacing: 7) {
                        if let topic = app.topic(for: show) {
                            Text(topic.label.uppercased()).font(.beach(.caption)).tracking(1.1).foregroundStyle(Color.lagoon)
                        }
                        Text(show.title).font(.beach(.title)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                        Text(show.author).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                    }
                }
                FollowButton(show: show).primaryAction()
                TripButton(pin: .show(show.id))
                DiscussionSource(show: show)
                let controls = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout())
                controls {
                    Text("Episodes").font(.beach(.title2)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    if loading || listing.reading { ProgressView().controlSize(.small).accessibilityLabel("Refreshing episodes") }
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Menu {
                        Picker("Sort", selection: $session.oldestFirst) {
                            Text("Newest first").tag(false)
                            Text("Oldest first").tag(true)
                        }
                        Toggle("Unplayed only", isOn: $session.unplayed)
                    } label: {
                        Label(session.oldestFirst ? "Oldest first" : "Newest first", systemImage: "arrow.up.arrow.down")
                            .font(.reading(.subheadline)).frame(minHeight: 44)
                    }
                    .accessibilityHint("Choose the episode order or show unplayed episodes only")
                }
                if let page, !page.empty {
                    source(for: page).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                if preparing {
                    ProgressView("Preparing episode listings…")
                } else if page?.empty == true {
                    ContentUnavailableView("No cached episodes", systemImage: "tray",
                        description: Text("Connect to the internet to check this publisher’s feed."))
                }
                if !app.policy.allowsNetwork {
                    Text("Turn off Offline mode to check for new episodes.")
                        .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                } else if let failure = session.failure {
                    VStack(alignment: .leading, spacing: 8) {
                        if page?.episodes.isEmpty == false {
                            Text("Episodes may be out of date.").font(.beach(.subheadline))
                        }
                        Text(failure).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                        Button("Try again") { _ = startManualRefresh() }
                    }
                }
                AvailabilityPicker(localOnly: $session.localOnly)
                if listing.failed {
                    Text("Couldn’t read the local episode list.")
                    Button("Retry local search") { Task { await listing.load(input, in: app) } }
                }
                if input.filtered || page?.empty == false {
                    SearchField(text: $session.query, prompt: "Search episodes")
                }
                if let page {
                    if input.filtered && page.episodes.isEmpty && !listing.failed && !preparing {
                        ContentUnavailableView {
                            Label(session.localOnly ? "No matching downloads" : "No matching episodes", systemImage: "magnifyingglass")
                        } actions: {
                            Button("Show all episodes") { session.query = ""; session.unplayed = false; session.localOnly = false }
                        }
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(page.episodes) { episode in
                            // Keep each scroll target a single lazy child as the refresh control retracts.
                            VStack(spacing: 0) {
                                EpisodeRow(episode: episode)
                                Divider().padding(.vertical, 16)
                            }.id(episode.id)
                        }
                    }.scrollTargetLayout()
                    if page.next != nil {
                        Button("More episodes") { Task { await listing.append(page, in: app) } }
                            .frame(minHeight: 44).disabled(listing.reading)
                    }
                }
                RecommendedShows(show: show)
            }
            .padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("show.scroll")
        .scrollPosition(id: $session.position, anchor: .top)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Show").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if app.policy.allowsNetwork { ShareLink(item: show.feed, subject: Text(show.title)) }
        }
        .refreshable { await startManualRefresh().value }
        .task(id: phase == .active ? input : nil) {
            guard phase == .active else { return }
            if session.localOnly || page == nil { await listing.load(input, in: app) }
        }
        // Only opening the show or returning to the foreground starts an automatic check.
        .task(id: checkPublisher) {
            if checkPublisher {
                guard !session.checked, !Task.isCancelled else { return }
                session.checked = true
                await refresh(manual: false)
            } else {
                cancelRefresh()
            }
        }
        .onChange(of: phase) { if phase == .background { session.checked = false } }
        .onDisappear { listing.cancel(); cancelRefresh() }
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

    private func refresh(manual: Bool) async {
        guard phase == .active, !Task.isCancelled else { return }
        let token = UUID()
        request = token
        loading = true
        session.failure = nil
        defer { if request == token { loading = false } }
        do {
            guard app.policy.allowsNetwork else { return }
            let update = try await app.refresh(show, manual: manual)
            guard request == token, !Task.isCancelled else { return }
            if let message = update.status.lastError {
                if update.status.serverDeadline, let date = update.status.retry {
                    session.failure = message + " Retry after \(date.formatted(date: .abbreviated, time: .shortened))."
                } else {
                    session.failure = message
                }
            } else if let date = update.status.checked {
                session.lastCheck = date
            }
        } catch {
            guard request == token, !Task.isCancelled else { return }
            if !(error is CancellationError) { session.failure = "Couldn’t update the local episode list. Try again." }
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
    var mention: DiscussionRepository.Source?
    var onHome = false

    var body: some View {
        let show = app.shows[episode.showID]
        let record = app.library.records[episode.id]
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        layout {
            DestinationLink(value: DetailRoute(episode)) {
                HStack(spacing: 12) {
                    if let show, typeSize < .xxLarge {
                        Cover(show: show, radius: 9).frame(width: 64)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if let show {
                            Text(show.title).font(.beach(.caption)).foregroundStyle(Color.lagoon)
                                .accessibilityLabel("Episode from \(show.title)")
                        }
                        Text(episode.title).font(.beach(.headline)).foregroundStyle(Color.ink)
                            .lineLimit(typeSize.isAccessibilitySize || mention != nil ? nil : 3)
                        EpisodeFacts(episode: episode).font(.reading(.caption))
                        if let mention { MentionCertainty(source: mention) }
                        let badges = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                            : AnyLayout(HStackLayout(spacing: 5))
                        badges {
                            if record?.finished == true {
                                Label("Played", systemImage: "checkmark.circle")
                            }
                            if record?.saved == true {
                                Image(systemName: "bookmark.fill").accessibilityLabel("Saved")
                            }
                            if app.downloads.localURL(for: episode) != nil {
                                Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(Color.verified)
                            } else if mention != nil {
                                Label("Listing only", systemImage: "doc.text").foregroundStyle(Color.mutedInk)
                            }
                        }.font(.reading(.caption)).foregroundStyle(Color.lagoon)
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .accessibilityIdentifier("episode." + episode.id)
            if onHome {
                let local = app.downloads.localURL(for: episode) != nil
                if local || app.policy.allowsNetwork || app.player.episode?.id == episode.id && app.player.isPlaying {
                    PlayButton(episode: episode, prominent: true, localOnly: local)
                        .fixedSize(horizontal: typeSize < .xxLarge, vertical: true)
                } else {
                    Button { app.download(episode) } label: {
                        Label("Download options", systemImage: "arrow.down.circle")
                            .font(.beach(.subheadline)).frame(minHeight: 44).foregroundStyle(Color.lagoon)
                    }
                    .disabled(app.policy.state == .stopping)
                    .accessibilityHint(episode.title)
                }
            } else {
                HStack(spacing: 0) {
                    PlayButton(episode: episode)
                    DownloadButton(episode: episode)
                    EpisodeMenu(episode: episode)
                }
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
                if prominent { Text(action).font(.beach(.headline)) }
            }
            .padding(.horizontal, prominent ? 10 : 0)
            .foregroundStyle(prominent ? Color.actionInk : Color.lagoon)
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
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.verified)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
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
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("Cancel download").accessibilityValue(progress.formatted(.percent))
            } else {
                Button { app.download(episode) } label: {
                    Image(systemName: "arrow.down.circle")
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("Download episode")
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
    }
}

struct EpisodeMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryPresentation.self) private var presentation
    let episode: Episode

    var body: some View {
        let record = app.library.records[episode.id]
        Menu {
            Button { app.bookmark(episode) } label: {
                if record?.saved == true { Label("Remove from Saved", systemImage: "bookmark.slash") }
                else { Label("Save Episode", systemImage: "bookmark") }
            }
            Menu {
                Button { presentation.name = .create(episode) } label: {
                    Label("New Playlist", systemImage: "plus")
                }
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
            DestinationLink(value: DetailRoute(SearchSession(seed: episode))) {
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
    }
}

struct EpisodeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let id: String
    @State private var result: Result<Episode?, Error>?

    var body: some View {
        Group {
            switch result {
            case .success(let episode?):
                details(episode)
            case .success(nil):
                ContentUnavailableView("Episode unavailable", systemImage: "tray",
                    description: Text("This episode is no longer listed. Go back to choose another episode."))
            case .failure:
                ContentUnavailableView {
                    Label("Couldn’t read episode", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Try again") { result = nil }
                }
            case nil:
                ProgressView("Loading episode…").task {
                    do {
                        result = .success(try await app.readListings { try await $0.episode(id: id) })
                    } catch is CancellationError {
                        return
                    } catch {
                        if !Task.isCancelled { result = .failure(error) }
                    }
                }
            }
        }
        .navigationTitle("Episode").navigationBarTitleDisplayMode(.inline)
        .background(Color.sand.ignoresSafeArea())
    }

    private func details(_ episode: Episode) -> some View {
        let show = app.shows[episode.showID]
        let saved = app.library.records[episode.id]?.saved == true
        let downloaded = app.downloads.localURL(for: episode) != nil
        let progress = app.downloads.progress(for: episode)
        let playable = downloaded || app.policy.allowsNetwork
        return ScrollView {
            VStack(spacing: 20) {
                if let show {
                    Cover(show: show, radius: 20).frame(width: 156)
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
                }
                Text(episode.title).font(.beach(.title)).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if let show {
                    NavigationLink(value: DetailRoute(ShowSession(show))) {
                        HStack {
                            Text(show.title)
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.font(.beach(.headline)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                    }.padding(.vertical, -12)
                }
                VStack(spacing: 4) {
                    EpisodeFacts(episode: episode)
                    if downloaded {
                        Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(Color.verified)
                    } else if let progress {
                        Text(app.policy.allowsNetwork ? "Downloading · \(progress.formatted(.percent))" : "Download paused")
                    } else {
                        Text("Not downloaded")
                    }
                    if !playable { Text("Offline mode · Audio unavailable") }
                }.font(.reading(.subheadline)).foregroundStyle(Color.mutedInk).multilineTextAlignment(.center)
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
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .primaryAction()
                        .disabled(app.policy.state == .stopping)
                    }
                    HStack(spacing: 10) {
                        Button { app.bookmark(episode) } label: {
                            CircleIcon(name: saved ? "bookmark.fill" : "bookmark")
                        }.accessibilityLabel(saved ? "Remove from Saved" : "Save Episode")
                        if playable && app.downloads.manifest[episode.id]?.state == .failed {
                            Button("Retry download") { app.download(episode) }
                                .font(.beach(.headline)).frame(minHeight: 44)
                        } else if playable || progress != nil {
                            DownloadButton(episode: episode).background(Color.seaGlass, in: Circle())
                        }
                    }.foregroundStyle(Color.lagoon)
                }
                Text(episode.summary.isEmpty ? "No description available." : episode.summary)
                    .font(.reading()).lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TranscriptSection(episode: episode)
                if let show { DiscussionSource(show: show, episodeID: episode.id) }
                NavigationLink(value: DetailRoute(SearchSession(seed: episode))) {
                    HStack {
                        Text("More like this").font(.beach(.title2))
                        Spacer()
                        Image(systemName: "chevron.right").font(.headline).accessibilityHidden(true)
                    }.frame(minHeight: 44).foregroundStyle(Color.lagoon)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20).frame(maxWidth: 660).frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("episode.scroll")
        .toolbar { EpisodeMenu(episode: episode) }
    }
}
