import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    private let services: AppServices
    var policy: NetworkPolicy { services.policy }
    let player: Playback
    let downloads: Downloads
    var missingDownload: Episode?
    private(set) var catalog: [Podcast] = []
    private(set) var shows: [String: Podcast] = [:]
    var library = Library() {
        didSet { if store != nil { scheduleSave() } }
    }
    var startupError: String?
    var error: String?
    var showingPlayer = false
    var fetchingLatest: String?
    private(set) var episodes: EpisodeRepository?
    private(set) var discussion: DiscussionRepository?
    private(set) var discussionFailed = false
    var discussionRevision: String? { discussion?.store.discussionPublication.revision }
    private(set) var search: SearchRepository?
    private(set) var searchFailed = false
    private(set) var snapshot: EpisodeRepository.Revision?
    private(set) var preparingSnapshot = false
    private(set) var snapshotError: String?
    private(set) var feedRevision: String?
    private(set) var selectableTopics: [Topic] = []
    private let feeds: FeedRefresh

    init(services: AppServices = .current) {
        self.services = services
        player = Playback(services: services)
        downloads = Downloads(services: services)
        #if DEBUG
        feeds = FeedRefresh(client: FeedClient(policy: services.policy, fixtures: services.fixtures))
        #else
        feeds = FeedRefresh(client: FeedClient(policy: services.policy))
        #endif
    }

    func setOffline(_ offline: Bool) {
        guard policy.state == (offline ? .online : .offline) else { return }
        policy.setOffline(offline)
        downloads.setTransfersAllowed(!offline)
        if offline {
            cancelLatest()
            player.stopRemoteWork()
            Task { await finishTransition() }
        }
    }

    private func finishTransition() async {
        guard policy.state == .stopping else { return }
        await downloads.waitForSuspension()
        await policy.confirmOffline()
    }

    func topic(for show: Podcast) -> Topic? {
        store?.taxonomy.topic(named: show.category)
    }

    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var saved = Library()
    private var failedEdit: Library?
    var saveFailed: Bool { failedEdit != nil }
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var latestRequest: Task<Void, Never>?

    @ObservationIgnored private var loading = false

    func load() async {
        guard store == nil, !loading else { return }
        loading = true
        defer { loading = false }
        startupError = nil
        do {
            guard let url = Bundle.main.url(forResource: services.catalogName, withExtension: "json")
            else { throw CocoaError(.fileNoSuchFile) }
            if let path = services.databaseURL {
                try FileManager.default.createDirectory(at: path.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
            }
            let database = try await LibraryStore.open(at: services.databaseURL)
            let data = try await Self.catalogData(at: url)
            let (podcasts, loaded) = try await database.load(catalog: data)
            selectableTopics = try await database.selectableTopics()
            snapshot = try await EpisodeRepository(store: database).publishedRevision()
            var state = loaded
            state.records = try await downloads.restore(store: database, library: loaded)
            downloads.setTransfersAllowed(policy.allowsNetwork)
            await finishTransition()
            install(state, catalog: podcasts, store: database)
            player.setRate(state.rate)
            if let id = state.currentID, let record = state.records[id], let show = shows[record.episode.showID] {
                player.start(record.episode, show: show, localURL: downloads.localURL(for: record.episode),
                             from: record.resumeAt, autoplay: false)
            }
            connectServices()
            await prepareSnapshot()
            await prepareDiscussion()
            await prepareSearch()
        } catch {
            startupError = error.localizedDescription
        }
    }

    func install(_ state: Library, catalog: [Podcast], store: LibraryStore) {
        self.catalog = catalog
        shows = Dictionary(uniqueKeysWithValues: (catalog + state.retainedShows).map { ($0.id, $0) })
        episodes = EpisodeRepository(store: store)
        saved = state
        library = state
        self.store = store
    }

    @concurrent
    private static func catalogData(at url: URL) async throws -> Data {
        #if DEBUG
        if AppServices.current.fixtures?.isBaseline == true { return try BaselineFixture.catalog() }
        #endif
        return try Data(contentsOf: url)
    }

    func prepareDiscussion() async {
        guard let store else { return }
        // Drop cached excerpts before the publication transaction, including
        // those in navigation stacks hidden behind another tab.
        discussion = nil
        discussionFailed = false
        let repository = DiscussionRepository(store: store)
        do {
            try await repository.importSeed(DiscussionRepository.Seed.bundled(services: services))
            discussion = repository
        } catch {
            discussionFailed = true
        }
    }

    func prepareSearch() async {
        guard let store else { return }
        searchFailed = false
        let repository = SearchRepository(store: store)
        do {
            try await repository.prepare()
            search = repository
        } catch {
            searchFailed = true
        }
    }

    func prepareSnapshot() async {
        guard let episodes, !preparingSnapshot else { return }
        preparingSnapshot = true
        snapshotError = nil
        defer { preparingSnapshot = false }
        do {
            guard let seed = try await EpisodeRepository.Seed.bundled(services: services) else { return }
            try await episodes.importSeed(seed)
            snapshot = try await episodes.publishedRevision()
        } catch {
            snapshotError = "Couldn’t update the local episode list. Try again."
        }
    }

    // Coalesce edits made while Relate is writing. Only advance the baseline after a commit.
    private func scheduleSave() {
        guard saving == nil, !saveFailed, let store else { return }
        saving = Task {
            defer { saving = nil }
            do {
                while saved != library {
                    let snapshot = library
                    try await store.save(snapshot, replacing: saved)
                    saved = snapshot
                }
            } catch {
                failedEdit = library
                library = saved
            }
        }
    }

    func resolveSaveFailure(retry: Bool) {
        guard var pending = failedEdit else { return }
        failedEdit = nil
        if retry {
            // The player and transfers can keep reporting updates while the alert is open.
            if library.queue != saved.queue { pending.queue = library.queue }
            if library.currentID != saved.currentID { pending.currentID = library.currentID }
            for (id, var record) in library.records where record != saved.records[id] {
                if let edit = pending.records[id] {
                    record.saved = edit.saved
                    if record.downloaded == saved.records[id]?.downloaded { record.downloaded = edit.downloaded }
                }
                pending.records[id] = record
            }
            library = pending
        }
        scheduleSave()
    }

    func checkpoint() async {
        if let episode = player.episode, player.isPlaying {
            progress(episode, position: player.position, duration: player.duration)
        }
        scheduleSave()
        await downloads.waitForIdle()
        await saving?.value
        do { try await store?.checkpoint() }
        catch { self.error = error.localizedDescription }
    }

    private func connectServices() {
        player.onError = { [weak self] message in self?.error = message }
        player.onMissing = { [weak self] in self?.missingDownload = $0 }
        player.resolveLocal = { [weak self] in self?.downloads.localURL(for: $0) }
        downloads.onError = player.onError
        downloads.onChange = { [weak self] episode, saved in
            guard let self else { return }
            library.remember(episode)
            library.records[episode.id]?.downloaded = saved
            if saved, player.episode?.id == episode.id, !player.isPlaying, let show = shows[episode.showID] {
                player.start(episode, show: show, localURL: downloads.localURL(for: episode),
                             from: player.position, autoplay: false)
            }
        }
        player.onProgress = { [weak self] episode, position, duration in
            self?.progress(episode, position: position, duration: duration)
        }
        player.onFinished = { [weak self] episode in
            guard let self else { return }
            library.records[episode.id]?.finished = true
            library.records[episode.id]?.position = 0
            library.currentID = nil
            playNext()
        }
        player.onNext = { [weak self] in self?.playNext() }
    }

    private func progress(_ episode: Episode, position: Double, duration: Double) {
        library.remember(episode)
        library.records[episode.id]?.position = position
        library.records[episode.id]?.duration = duration
        library.records[episode.id]?.lastPlayed = Date.now.timeIntervalSince1970
        library.records[episode.id]?.finished = false
        library.currentID = episode.id
    }

    @discardableResult
    func play(_ episode: Episode) -> Bool {
        guard let show = shows[episode.showID] else { return false }
        cancelLatest()
        let start = library.records[episode.id]?.resumeAt ?? 0
        guard player.start(episode, show: show, localURL: downloads.localURL(for: episode), from: start) else { return false }
        library.queue.episodeIDs.removeAll { $0 == episode.id }
        progress(episode, position: start, duration: episode.duration)
        return true
    }

    func toggle(_ episode: Episode) {
        if player.episode?.id == episode.id {
            cancelLatest()
            player.toggle()
        } else {
            play(episode)
        }
    }

    func refresh(_ show: Podcast, manual: Bool) async throws -> FeedUpdate {
        guard let episodes else { throw CancellationError() }
        let update = try await feeds.refresh(show, in: episodes, manual: manual)
        if let revision = update.revision, revision != feedRevision {
            for episode in update.changed where library.records[episode.id] != nil {
                saved.records[episode.id]?.episode = episode
                library.records[episode.id]?.episode = episode
            }
            feedRevision = revision
            let topics = try await episodes.store.selectableTopics()
            if revision == feedRevision { selectableTopics = topics }
        }
        return update
    }

    private func cancelLatest() {
        latestRequest?.cancel()
        fetchingLatest = nil
    }

    func playLatest(_ show: Podcast) {
        let isFetching = fetchingLatest == show.id
        cancelLatest()
        if isFetching { return }
        fetchingLatest = show.id
        latestRequest = Task {
            defer { if !Task.isCancelled { fetchingLatest = nil } }
            do {
                let local = try await episodes?.latest(showID: show.id)
                if let cached = local ?? library.records.values.map(\.episode)
                    .filter({ $0.showID == show.id })
                    .max(by: { ($0.published ?? .distantPast) < ($1.published ?? .distantPast) }) {
                    try Task.checkCancellation()
                    play(cached)
                    return
                }
                guard policy.allowsNetwork else {
                    error = "No cached episodes. Turn off Offline mode to check this show."
                    return
                }
                let update = try await refresh(show, manual: true)
                let latest = try await episodes?.latest(showID: show.id)
                try Task.checkCancellation()
                if let latest { play(latest) }
                else { self.error = update.status.lastError ?? "No episodes available. Try again later." }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }

    func playNext() {
        if let id = library.queue.episodeIDs.first, let episode = library.records[id]?.episode {
            play(episode)
        }
    }

    func enqueue(_ episode: Episode, next: Bool) {
        library.remember(episode)
        library.queue.episodeIDs.removeAll { $0 == episode.id }
        if next { library.queue.episodeIDs.insert(episode.id, at: 0) }
        else { library.queue.episodeIDs.append(episode.id) }
    }

    func playList(_ list: Playlist, shuffle: Bool = false) {
        let items = shuffle ? list.episodeIDs.shuffled() : list.episodeIDs
        guard let first = items.first, let episode = library.records[first]?.episode else { return }
        guard play(episode) else { return }
        library.queue.episodeIDs = Array(items.dropFirst())
    }

    func createPlaylist(_ name: String, episode: Episode? = nil) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if let episode { library.remember(episode) }
        library.playlists.append(Playlist(id: UUID().uuidString, name: title,
                                          episodeIDs: episode.map { [$0.id] } ?? []))
    }

    func add(_ episode: Episode, to list: Playlist) {
        add([episode], to: list.id)
    }

    func add(_ episodes: [Episode], to id: String) {
        guard let index = library.playlists.firstIndex(where: { $0.id == id }) else { return }
        var members = Set(library.playlists[index].episodeIDs)
        for episode in episodes where members.insert(episode.id).inserted {
            library.remember(episode)
            library.playlists[index].episodeIDs.append(episode.id)
        }
    }

    func renamePlaylist(_ id: String, to name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = library.playlists.firstIndex(where: { $0.id == id }) else { return }
        library.playlists[index].name = title
    }

    func deletePlaylist(_ id: String) {
        library.playlists.removeAll { $0.id == id }
    }

    // Reordering and removal may only use existing members, once each.
    func replaceEpisodes(in id: String, with ids: [String]) {
        let unique = Set(ids)
        guard unique.count == ids.count else { return }
        if id == library.queue.id, unique.isSubset(of: library.queue.episodeIDs) {
            library.queue.episodeIDs = ids
        } else if let index = library.playlists.firstIndex(where: { $0.id == id }),
                  unique.isSubset(of: library.playlists[index].episodeIDs) {
            library.playlists[index].episodeIDs = ids
        }
    }

    func follow(_ show: Podcast) {
        if !library.following.insert(show.id).inserted { library.following.remove(show.id) }
    }

    func bookmark(_ episode: Episode) {
        library.remember(episode)
        library.records[episode.id]?.saved.toggle()
    }

    func markPlayed(_ episode: Episode) {
        let played = library.records[episode.id]?.finished ?? false
        if player.episode?.id == episode.id {
            showingPlayer = false
            player.clear()
            library.currentID = nil
        }
        library.remember(episode)
        library.records[episode.id]?.finished = !played
        library.records[episode.id]?.position = 0
        if !played { library.records[episode.id]?.lastPlayed = Date.now.timeIntervalSince1970 }
    }

    func download(_ episode: Episode) {
        guard policy.allowsNetwork else {
            missingDownload = episode
            return
        }
        library.remember(episode)
        downloads.start(episode)
    }
}
