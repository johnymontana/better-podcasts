import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    let player = Playback()
    let downloads = Downloads.shared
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
    private(set) var snapshot: EpisodeRepository.Revision?
    private(set) var preparingSnapshot = false
    private(set) var snapshotError: String?
    private(set) var feedRevision: String?
    private let feeds = FeedRefresh()

    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var saved = Library()
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var latestRequest: Task<Void, Never>?

    @ObservationIgnored private var loading = false

    func load() async {
        guard store == nil, !loading else { return }
        loading = true
        defer { loading = false }
        startupError = nil
        do {
            let services = AppServices.current
            guard let url = Bundle.main.url(forResource: services.catalogName, withExtension: "json")
            else { throw CocoaError(.fileNoSuchFile) }
            if let path = services.databaseURL {
                try FileManager.default.createDirectory(at: path.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
            }
            let database = try await LibraryStore.open(at: services.databaseURL)
            let data = try await Self.catalogData(at: url)
            let (podcasts, loaded) = try await database.load(catalog: data)
            let repository = EpisodeRepository(store: database)
            episodes = repository
            snapshot = try await repository.publishedRevision()
            var state = loaded
            state.records = try await downloads.restore(store: database, library: loaded)
            downloads.setTransfersAllowed(true)
            catalog = podcasts
            shows = Dictionary(uniqueKeysWithValues: (podcasts + state.retainedShows).map { ($0.id, $0) })
            saved = state
            library = state
            store = database
            player.setRate(state.rate)
            if let id = state.currentID, let record = state.records[id], let show = shows[record.episode.showID] {
                player.start(record.episode, show: show, localURL: downloads.localURL(for: record.episode),
                             from: record.resumeAt, autoplay: false)
            }
            connectServices()
            await prepareSnapshot()
        } catch {
            startupError = error.localizedDescription
        }
    }

    @concurrent
    private static func catalogData(at url: URL) async throws -> Data { try Data(contentsOf: url) }

    func prepareSnapshot() async {
        guard let episodes, !preparingSnapshot else { return }
        preparingSnapshot = true
        snapshotError = nil
        defer { preparingSnapshot = false }
        do {
            guard let seed = try await EpisodeRepository.Seed.bundled() else { return }
            try await episodes.importSeed(seed)
            snapshot = try await episodes.publishedRevision()
        } catch {
            snapshotError = "Couldn’t update the local episode list. Try again."
        }
    }

    // Coalesce edits made while Relate is writing. Only advance the baseline after a commit.
    private func scheduleSave() {
        guard saving == nil, let store else { return }
        saving = Task {
            defer { saving = nil }
            do {
                while saved != library {
                    let snapshot = library
                    try await store.save(snapshot, replacing: saved)
                    saved = snapshot
                }
            } catch {
                self.error = "Couldn’t save changes. \(error.localizedDescription)"
            }
        }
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

    func play(_ episode: Episode) {
        guard let show = shows[episode.showID] else { return }
        latestRequest?.cancel()
        fetchingLatest = nil
        let start = library.records[episode.id]?.resumeAt ?? 0
        player.start(episode, show: show, localURL: downloads.localURL(for: episode), from: start)
        library.queue.episodeIDs.removeAll { $0 == episode.id }
        progress(episode, position: start, duration: episode.duration)
    }

    func toggle(_ episode: Episode) {
        if player.episode?.id == episode.id {
            latestRequest?.cancel()
            fetchingLatest = nil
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
        }
        return update
    }

    func playLatest(_ show: Podcast) {
        latestRequest?.cancel()
        if fetchingLatest == show.id { fetchingLatest = nil; return }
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
        library.queue.episodeIDs = Array(items.dropFirst())
        play(episode)
    }

    func createPlaylist(_ name: String, episode: Episode? = nil) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if let episode { library.remember(episode) }
        library.playlists.append(Playlist(id: UUID().uuidString, name: title,
                                          episodeIDs: episode.map { [$0.id] } ?? []))
    }

    func add(_ episode: Episode, to list: Playlist) {
        guard let index = library.playlists.firstIndex(where: { $0.id == list.id }),
              !library.playlists[index].episodeIDs.contains(episode.id) else { return }
        library.remember(episode)
        library.playlists[index].episodeIDs.append(episode.id)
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
        library.remember(episode)
        downloads.start(episode)
    }
}
