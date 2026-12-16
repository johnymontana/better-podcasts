import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    private let services: AppServices
    var policy: NetworkPolicy { services.policy }
    var embeddings: (any EmbeddingProvider)? { services.embeddings }
    private let summaries: SummaryCache
    let answers: LocalAnswers
    let player: Playback
    var artwork: ArtworkCache { player.artworkCache }
    private(set) var artworkRevision = 0
    @ObservationIgnored private var syncingArtwork: Task<Void, Never>?
    let downloads: Downloads
    var missingDownload: Episode?
    private(set) var catalog: [Podcast] = []
    private(set) var featuredCatalog: [Podcast] = []
    private(set) var shows: [String: Podcast] = [:]
    private(set) var finishedByShow: [String: Set<String>] = [:]
    var library = Library() {
        didSet {
            if library.queue.episodeIDs.isEmpty != oldValue.queue.episodeIDs.isEmpty {
                player.setNextAvailable(!library.queue.episodeIDs.isEmpty)
            }
            if !library.trips.isEmpty, library.queue != oldValue.queue ||
                library.playlists != oldValue.playlists || library.currentID != oldValue.currentID {
                library.pruneTrips()
            }
            if store != nil { scheduleSave() }
        }
    }
    private(set) var startupError: (category: LibraryStore.OpenFailure, repeated: Bool)?
    var error: String?
    var showingPlayer = false
    var fetchingLatest: String?
    private(set) var episodes: EpisodeRepository?
    private(set) var transcripts: TranscriptRepository?
    var transcriptRevision = 0
    var speech: (any SpeechProvider)? { services.speech }
    var speechID: String?
    var speechProgress: IndexProgress?
    var speechMessage: String?
    var transcribing: Bool { speechID != nil && indexWork != nil }
    private(set) var discussion: DiscussionRepository?
    private(set) var discussionFailed = false
    var discussionRevision: String? { discussion?.store.discussionPublication.revision }
    private(set) var search: SearchRepository?
    private(set) var searchFailed = false
    var indexProgress: IndexProgress?
    var indexMessage: String?
    var indexWork: Task<Void, Never>?
    var indexStopping = false
    private(set) var snapshot: EpisodeRepository.Revision?
    private(set) var preparingSnapshot = false
    private(set) var snapshotError: String?
    private(set) var feedRevision: String?
    private(set) var selectableTopics: [Topic] = []
    private let feeds: FeedRefresh

    let capacity: @Sendable () async -> Int64?
    private let now: @Sendable () -> Date

    init(services: AppServices = .current, playback: Playback? = nil,
         now: @escaping @Sendable () -> Date = { .now },
         capacity: @escaping @Sendable () async -> Int64? = AppServices.freeSpace) {
        self.now = now
        self.capacity = capacity
        self.services = services
        summaries = SummaryCache(services: services, capacity: capacity)
        answers = LocalAnswers(preferences: services.preferences, model: services.localModel, summaries: summaries)
        player = playback ?? Playback(services: services)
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

    var verifiedEpisodes: [Episode] {
        library.records.values.compactMap { record in
            downloads.localURL(for: record.episode) == nil ? nil : record.episode
        }.sorted {
            let lhs = $0.published ?? .distantPast
            let rhs = $1.published ?? .distantPast
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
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

    @ObservationIgnored private var loading: Task<Void, Never>?

    func load() async {
        guard store == nil else { return }
        // A background delivery overlapping launch needs the same failure result.
        if let loading { return await loading.value }
        let task = Task { await openLibrary() }
        loading = task
        await task.value
    }

    private func openLibrary() async {
        defer { loading = nil }
        let retry = startupError != nil
        startupError = nil
        do {
            guard let url = Bundle.main.url(forResource: services.catalogName, withExtension: "json")
            else { throw CocoaError(.fileNoSuchFile) }
            #if DEBUG
            try await services.prepareTestLibrary()
            #endif
            let database = try await LibraryStore.open(at: services.databaseURL)
            let data = try await Self.catalogData(at: url)
            let (podcasts, loaded) = try await database.load(catalog: data)
            let text = TranscriptRepository(store: database, services: services)
            do { try await text.reconcile() }
            catch { self.error = "Couldn’t clean up old transcript files. Reopen the app to try again." }
            transcripts = text
            selectableTopics = try await database.selectableTopics()
            snapshot = try await EpisodeRepository(store: database).publishedRevision()
            var state = loaded
            downloads.onStoragePressure = { [weak self] in await self?.answers.clearSummaries() }
            downloads.onError = { [weak self] message in self?.error = message }
            state.records = try await downloads.restore(store: database, library: loaded)
            downloads.setTransfersAllowed(policy.allowsNetwork)
            await finishTransition()
            install(state, catalog: podcasts, store: database)
            #if DEBUG
            if library.queue.episodeIDs.isEmpty {
                for episode in services.tripQueue { enqueue(episode, next: false) }
            }
            #endif
            player.setRate(state.rate)
            if let id = state.currentID, let record = state.records[id], let show = shows[record.episode.showID] {
                player.start(record.episode, show: show, localURL: downloads.localURL(for: record.episode),
                             from: record.resumeAt, autoplay: false)
            }
            connectServices()
            syncArtwork()
            await prepareSnapshot()
            await prepareDiscussion()
            await prepareSearch()
        } catch {
            startupError = (.init(error), retry)
        }
    }

    // Rebuild on install or rollback. Normal progress and play-state edits
    // touch just the affected show, regardless of library size.
    private func replaceLibrary(_ state: Library) {
        var finished: [String: Set<String>] = [:]
        for record in state.records.values where record.finished {
            finished[record.episode.showID, default: []].insert(record.episode.id)
        }
        finishedByShow = finished
        library = state
    }

    private func setFinished(_ finished: Bool, for episode: Episode) {
        guard let record = library.records[episode.id], record.finished != finished else { return }
        library.records[episode.id]?.finished = finished
        if finished { finishedByShow[episode.showID, default: []].insert(episode.id) }
        else { finishedByShow[episode.showID]?.remove(episode.id) }
    }

    func install(_ state: Library, catalog: [Podcast], store: LibraryStore) {
        self.catalog = catalog
        featuredCatalog = catalog.featured
        shows = Dictionary(uniqueKeysWithValues: (catalog + state.retainedShows).map { ($0.id, $0) })
        episodes = EpisodeRepository(store: store)
        saved = state
        replaceLibrary(state)
        self.store = store
    }

    @concurrent
    private static func catalogData(at url: URL) async throws -> Data {
        #if DEBUG
        if AppServices.current.fixtures?.isBaseline == true { return try BaselineFixture.catalog() }
        #endif
        return try Data(contentsOf: url)
    }

    func saveTranscript(_ episode: Episode, language: String) async throws {
        guard let transcripts, let current = try await episodes?.episode(id: episode.id) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try await transcripts.save(current, language: language)
        await preparePassages(selected: [episode.id])
        transcriptRevision += 1
    }

    func removeTranscript(_ id: String) async {
        do { try await transcripts?.remove(id) }
        catch { self.error = "Couldn’t remove the transcript file. Reopen the app and try again." }
        transcriptRevision += 1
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
            await summaries.reconcile(revision: store.discussionPublication.revision, shows: Set(catalog.map(\.id)))
            discussion = repository
        } catch {
            discussionFailed = true
        }
    }

    func guestDirectory(topicID: String?) async throws -> GuestDirectory {
        // Wait for optimistic follow edits to commit or roll back before reading the graph.
        await saving?.value
        try Task.checkCancellation()
        guard let episodes else { throw CancellationError() }
        return try await episodes.guestDirectory(topicID: topicID)
    }

    // One coordinator per presented search. A suggestion list can itself open
    // another list or coexist with a different request on the Search tab.
    @MainActor @Observable final class RankedSearch {
        typealias Hits = [SearchRepository.EpisodeHit]
        @ObservationIgnored private var request: Task<Hits, Error>?

        private struct AudioCheck {
            let input: [String: VerifiedAudio]
            let verified: Set<String>
        }
        private var audio = AudioCheck(input: [:], verified: [])

        func availability(for ready: [String: VerifiedAudio]) -> (local: Set<String>, checking: Bool) {
            let local = audio.verified.filter { audio.input[$0] == ready[$0] }
            return (local, ready != audio.input)
        }

        func checkAudio(_ ready: [String: VerifiedAudio], using downloads: Downloads) async {
            guard let ids = try? await downloads.verifiedIDs(in: ready), !Task.isCancelled else { return }
            audio = AudioCheck(input: ready, verified: ids)
        }

        func run(_ query: SearchRepository.Query,
                 fetch: @escaping @MainActor (SearchRepository.Query) async throws -> Hits) async throws -> Hits {
            try Task.checkCancellation()
            request?.cancel()
            var bounded = query
            bounded.term = query.searchTerm
            let next = Task { try await fetch(bounded) }
            request = next
            defer { if request == next { request = nil } }
            return try await withTaskCancellationHandler {
                let result = await next.result
                guard request == next, !Task.isCancelled else { throw CancellationError() }
                return try result.get()
            } onCancel: {
                next.cancel()
            }
        }
    }

    private enum SearchSchema { case pending, checkpointRequested, ready }
    @ObservationIgnored private var searchSchema = SearchSchema.pending

    func prepareSearch() async {
        guard let store else { return }
        searchFailed = false
        let repository = SearchRepository(store: store)
        do {
            try await repository.prepare {
                let requested = self.searchSchema == .checkpointRequested
                self.searchSchema = .ready
                // The index transaction committed. A cancelled backfill must
                // not cancel the scene’s outstanding checkpoint as well.
                if requested { await Task { await self.checkpoint() }.value }
            }
            search = repository
            await preparePassages(selected: [])
            do {
                indexProgress = try await IndexJob(store: store).progress()
            } catch {
                indexMessage = "Couldn’t read the last preparation. Prepare again to rebuild it."
            }
        } catch {
            searchFailed = true
        }
    }

    func prepareSnapshot() async {
        guard let episodes, !preparingSnapshot else { return }
        preparingSnapshot = true
        defer { preparingSnapshot = false }
        do {
            #if DEBUG
            await services.fixtures?.waitForFollow()
            #endif
            guard let seed = try await EpisodeRepository.Seed.bundled(services: services) else { return }
            try await episodes.importSeed(seed, retryCheckpoint: snapshotError != nil)
            snapshot = try await episodes.publishedRevision()
            snapshotError = nil
        } catch {
            if let published = try? await episodes.publishedRevision() { snapshot = published }
            snapshotError = "Couldn’t finish updating the local episode list. Try again."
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
                    if snapshot.trips != saved.trips { downloads.syncTripPins(snapshot) }
                    saved = snapshot
                }
            } catch {
                failedEdit = library
                replaceLibrary(saved)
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
            replaceLibrary(pending)
        }
        scheduleSave()
    }

    func checkpoint() async {
        if let episode = player.episode, player.isPlaying, pendingStart == nil {
            progress(episode, position: player.position, duration: player.duration)
        }
        scheduleSave()
        await saving?.value
        await downloads.waitForIdle()
        await saving?.value
        // Save now, then coalesce any early scene requests into one follow-up
        // after the search indexes are committed on the same writer.
        if searchSchema == .pending { searchSchema = .checkpointRequested }
        do { try await store?.checkpoint() }
        catch {
            self.error = "Couldn’t finish saving the library. Check device storage and try again. (\(LibraryStore.OpenFailure(error).rawValue))"
        }
    }

    // Thumbnail work never holds up a transfer, library save or playback start.
    private func syncArtwork() {
        let ready = downloads.manifest.compactMap { id, item -> Podcast? in
            guard item.state == .ready, !item.pins.isEmpty,
                  let record = library.records[id] else { return nil }
            return shows[record.episode.showID]
        }
        syncingArtwork?.cancel()
        syncingArtwork = Task { [weak self, artwork] in
            await artwork.syncPins(Set(ready))
            if !Task.isCancelled { self?.artworkRevision += 1 }
        }
    }

    private func connectServices() {
        player.onStart = { [weak self] in self?.handleStart($0, $1) }
        player.onRateChange = { [weak self] rate in self?.library.rate = rate }
        player.onPlay = { [weak self] in self?.play($0) }
        player.onError = { [weak self] message in
            guard let self, let episode = player.episode else { return }
            failedStart = PlaybackRequest(episode: episode, remaining: nil)
            playbackError = message
        }
        downloads.onChange = { [weak self] episode, saved in
            guard let self else { return }
            library.remember(episode)
            library.records[episode.id]?.downloaded = saved
            syncArtwork()
        }
        player.onProgress = { [weak self] episode, position, duration in
            guard let self, library.currentID == episode.id, player.episode?.id == episode.id else { return }
            if library.records[episode.id]?.lastPlayed == 0 {
                // A restored position alone is not evidence of listening.
                library.records[episode.id]?.position = position
                return
            }
            progress(episode, position: position, duration: duration)
        }
        player.onFinished = { [weak self] episode in
            guard let self, library.currentID == episode.id, pendingStart == nil else { return }
            setFinished(true, for: episode)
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
        setFinished(false, for: episode)
        library.currentID = episode.id
    }

    struct PlaybackRequest {
        let id = UUID()
        let episode: Episode
        let remaining: [String]?
        var localOnly = false
        var passage = false
    }

    private(set) var pendingStart: PlaybackRequest?
    private(set) var failedStart: PlaybackRequest?
    private(set) var playbackError: String?

    @discardableResult
    func play(_ episode: Episode, remaining: [String]? = nil, localOnly: Bool = false) -> Bool {
        guard let show = shows[episode.showID] else { return false }
        cancelLatest()
        dismissPlaybackFailure()
        let request = PlaybackRequest(episode: episode, remaining: remaining, localOnly: localOnly)
        pendingStart = request
        let position = player.episode?.id == episode.id && library.currentID == episode.id
            ? player.position : library.records[episode.id]?.resumeAt ?? 0
        return player.start(episode, show: show, localURL: downloads.localURL(for: episode),
                            from: position, id: request.id, localOnly: localOnly)
    }

    // A cached highlight is never permission to seek. Reopen the saved source
    // and ask the file service for the current length before handing off.
    func playPassage(_ episode: Episode, source: Transcript.Source, cue index: Int) async -> Bool {
        let version = transcriptRevision
        let session = player.seekSession
        guard pendingStart == nil, let show = shows[episode.showID],
              let media = downloads.verifiedMedia(for: episode), source.isAligned(with: media.revision),
              let duration = await AudioFiles.duration(of: media.url),
              let document = try? await transcripts?.read(episode.id), document.source == source,
              document.cues.indices.contains(index), let range = document.cues[index].range,
              pendingStart == nil, session == player.seekSession, !Task.isCancelled else { return false }
        let cue = Playback.LocalCue(range: range) { [weak self] in
            guard let self, version == transcriptRevision,
                  let current = downloads.verifiedMedia(for: episode) else { return false }
            return current.url == media.url && source.isAligned(with: current.revision)
        }
        guard Playback.LocalCue.fits(range, in: duration), cue.current() else { return false }
        cancelLatest()
        dismissPlaybackFailure()
        let request = PlaybackRequest(episode: episode, remaining: nil, passage: true)
        pendingStart = request
        return player.start(episode, show: show, localURL: media.url, from: 0, id: request.id, cue: cue)
    }

    private func handleStart(_ id: UUID, _ result: Playback.StartResult) {
        guard let request = pendingStart, request.id == id else { return }
        pendingStart = nil
        if request.passage {
            // Ordinary retry can stream. A passage may only retry via the reader.
            switch result {
            case .failed, .missing:
                error = "Couldn’t play this passage. Check the download and reopen the transcript."
                return
            case .started, .cancelled: break
            }
        }
        switch result {
        case .started:
            // Silence can delay the recognizer's next pressure check indefinitely.
            cancelSpeech()
            progress(request.episode, position: player.position, duration: player.duration)
            if let remaining = request.remaining {
                library.queue.episodeIDs = remaining
            } else {
                library.queue.episodeIDs.removeAll { $0 == request.episode.id }
            }
        case .cancelled:
            break
        case .missing:
            failedStart = request
            missingDownload = request.episode
        case .failed(let message):
            failedStart = request
            playbackError = message
        }
    }

    func dismissPlaybackFailure() {
        failedStart = nil
        playbackError = nil
        missingDownload = nil
    }

    func retryPlayback() {
        guard let request = failedStart else { return }
        play(request.episode, remaining: request.remaining, localOnly: request.localOnly)
    }

    var canSkipFailure: Bool {
        guard let failedStart else { return false }
        if let remaining = failedStart.remaining { return !remaining.isEmpty }
        return library.queue.episodeIDs.contains(failedStart.episode.id)
    }

    func skipFailedPlayback() {
        guard let request = failedStart, canSkipFailure else { return }
        dismissPlaybackFailure()
        let remaining = request.remaining ?? library.queue.episodeIDs.filter { $0 != request.episode.id }
        if remaining.isEmpty {
            // Explicitly skipping the last queued episode has no successor to start.
            library.queue.episodeIDs = []
        } else {
            playOrder(remaining)
        }
    }

    func toggle(_ episode: Episode, localOnly: Bool = false) {
        if player.startingID == episode.id {
            player.cancelStart()
        } else if player.episode?.id == episode.id && (player.isPlaying || !localOnly) {
            cancelLatest()
            player.toggle()
        } else {
            play(episode, localOnly: localOnly)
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
        player.cancelStart()
        let isFetching = fetchingLatest == show.id
        cancelLatest()
        if isFetching { return }
        fetchingLatest = show.id
        latestRequest = Task {
            defer { if !Task.isCancelled { fetchingLatest = nil } }
            do {
                let local = try await episodes?.latest(showID: show.id)
                try Task.checkCancellation()
                if let cached = local ?? library.records.values.map(\.episode)
                    .filter({ $0.showID == show.id })
                    .max(by: { ($0.published ?? .distantPast) < ($1.published ?? .distantPast) }) {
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
        guard pendingStart == nil, failedStart == nil else { return }
        if let id = library.queue.episodeIDs.first, let episode = library.records[id]?.episode {
            play(episode)
        }
    }

    func enqueue(_ episode: Episode, next: Bool) {
        library.remember(episode)
        // Publish only the final order so a move cannot release an existing queue pin.
        var ids = library.queue.episodeIDs.filter { $0 != episode.id }
        ids.insert(episode.id, at: next ? 0 : ids.endIndex)
        library.queue.episodeIDs = ids
    }

    func playList(_ list: Playlist, shuffle: Bool = false) {
        playOrder(shuffle ? list.episodeIDs.shuffled() : list.episodeIDs)
    }

    private func playOrder(_ items: [String]) {
        guard let first = items.first, let episode = library.records[first]?.episode else { return }
        play(episode, remaining: Array(items.dropFirst()))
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
        #if DEBUG
        services.fixtures?.releasePreparation()
        #endif
    }

    func bookmark(_ episode: Episode) {
        library.remember(episode)
        library.records[episode.id]?.saved.toggle()
    }

    func markPlayed(_ episode: Episode) {
        if player.startingID == episode.id { player.cancelStart() }
        let played = library.records[episode.id]?.finished ?? false
        if player.episode?.id == episode.id {
            showingPlayer = false
            player.clear()
            library.currentID = nil
        }
        library.remember(episode)
        setFinished(!played, for: episode)
        library.records[episode.id]?.position = 0
        if !played { library.records[episode.id]?.lastPlayed = Date.now.timeIntervalSince1970 }
    }

    func prepareTrip(_ pin: DownloadManifest.Pin, episodes: [Episode], window: Int? = nil) async {
        guard !episodes.isEmpty else { return }
        var seen = Set<String>()
        let items = episodes.filter { seen.insert($0.id).inserted }
        switch pin {
        case .manual: return
        case .playlist(let id):
            guard library.playlist(id)?.episodeIDs == items.map(\.id) else { return }
        case .show(let id):
            guard let window, Trip.windows.contains(window), items.count <= window,
                  items.allSatisfy({ $0.showID == id }) else { return }
        }
        var plan = Trip(pin: pin, episodeIDs: items.map(\.id), window: window, lastSync: now())
        if pin == .playlist(library.queue.id), let current = library.currentID,
           !seen.contains(current), library.trip(pin)?.pinnedIDs.contains(current) == true {
            plan.retainedCurrentID = current
        }
        var next = library
        for episode in items { next.remember(episode) }
        next.trips.removeAll { $0.pin == pin }
        next.trips.append(plan)
        library = next
        await saving?.value
        await downloads.waitForIdle()
        let free = await capacity()
        let summary = tripSummary(items)
        guard !summary.needsSpace(free) else {
            await answers.clearSummaries()
            return
        }
        for episode in summary.missing {
            guard !saveFailed, policy.allowsNetwork, library.trip(pin) == plan, !Task.isCancelled else { return }
            guard let item = downloads.manifest[episode.id], item.pins.contains(pin), item.state != .pending else { continue }
            downloads.start(episode, pin: pin)
            await downloads.waitForIdle()
        }
    }

    func confirmDownload(_ episode: Episode) {
        guard policy.state == .offline, missingDownload == episode else { return }
        dismissPlaybackFailure()
        setOffline(false)
        download(episode)
    }

    func download(_ episode: Episode) {
        guard policy.allowsNetwork else {
            missingDownload = episode
            return
        }
        library.remember(episode)
        let pins = downloads.manifest[episode.id]?.pins
        downloads.start(episode, pin: pins?.first ?? .manual)
    }
}

private extension Array where Element == Podcast {
    var featured: [Podcast] {
        // Rotate between topics in the initial rows, then follow the discussion.
        let picks = ["Acquired", "Hard Fork", "Radiolab", "Darknet Diaries", "The Rest Is History",
                     "Search Engine", "Planet Money", "The Vergecast", "Philosophize This!",
                     "Dwarkesh Podcast", "Strong Songs", "Fall of Civilizations", "Hacked", "Odd Lots", "Cheeky Pint"]
        return sorted { a, b in
            let first = picks.firstIndex(of: a.title) ?? picks.count
            let second = picks.firstIndex(of: b.title) ?? picks.count
            if first == second { return a.commentID < b.commentID }
            return first < second
        }
    }
}
