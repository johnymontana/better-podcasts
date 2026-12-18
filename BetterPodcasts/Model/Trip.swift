import Foundation
import Observation

/// A confirmed snapshot. Browsing other scopes or refreshing a feed cannot replace it.
struct Trip: Codable, Equatable, Sendable {
    let pin: DownloadManifest.Pin
    var episodeIDs: [String]
    let window: Int?
    let lastSync: Date
    var skipped: Set<String> = []

    // Re-preparing Up Next confirms a new order, but the previous recording
    // still belongs to the same pin until the player advances or it is released.
    var retainedCurrentID: String?

    var pinnedIDs: Set<String> {
        var ids = Set(episodeIDs)
        if let retainedCurrentID { ids.insert(retainedCurrentID) }
        return ids.subtracting(skipped)
    }

    static let windows = 1...20
}

struct TripWindow: Equatable, Sendable {
    let showID: String
    let limit: Int
    let publication: LibraryStore.Revision
}

struct TripSelection: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case playlist(Playlist)
        case pinned(Trip)
        case preview(TripWindow)
    }

    let source: Source
    let episodes: [Episode]

    // Use the same ordered records for the preview and the final confirmation.
    static func local(_ source: Source, in library: Library) -> TripSelection? {
        let ids: [String]
        switch source {
        case .playlist(let list): ids = list.episodeIDs
        case .pinned(let plan): ids = plan.episodeIDs
        case .preview: return nil
        }
        let items = ids.compactMap { library.records[$0]?.episode }
        guard items.count == ids.count else { return nil }
        return TripSelection(source: source, episodes: items)
    }

    func matchesRecordings(in library: Library) -> Bool {
        guard case .preview = source else { return self == Self.local(source, in: library) }
        return episodes.allSatisfy { episode in
            guard let record = library.records[episode.id] else { return true }
            return record.episode.audioURL == episode.audioURL
        }
    }
}

/// Offline shares one draft for the session. Each explicit trip sheet owns a fresh one.
@MainActor @Observable
final class TripDraft {
    var choice: DownloadManifest.Pin? {
        didSet {
            if choice != oldValue {
                window = nil
                revision = UUID()
            }
        }
    }
    var window: Int? {
        didSet { if window != oldValue { revision = UUID() } }
    }
    private var revision = UUID() {
        didSet { retryID = nil }
    }

    init(choice: DownloadManifest.Pin? = nil) { self.choice = choice }

    func pin(in library: Library) -> DownloadManifest.Pin {
        choice ?? .playlist(library.queue.id)
    }

    func limit(in library: Library) -> Int {
        window ?? library.trip(pin(in: library))?.window ?? 5
    }

    enum State {
        case loading
        case failed(String)
        case ready(TripSelection)

        var selection: TripSelection? {
            if case .ready(let selection) = self { return selection }
            return nil
        }
    }

    struct Request: Equatable {
        let window: TripWindow
        let online: Bool
        let retry: UUID?
    }

    private var result: (request: Request, state: State)?
    private var retryID: UUID?
    private var activeRead: UUID?
    private var consumedRetry: UUID?

    private func cached(_ request: Request) -> State? {
        guard let result, result.request.window == request.window else { return nil }
        if let selection = result.state.selection, !selection.episodes.isEmpty { return result.state }
        return result.request == request ? result.state : nil
    }

    private func source(in app: AppModel) -> TripSelection.Source? {
        let pin = pin(in: app.library)
        switch pin {
        case .playlist(let id):
            return app.library.playlist(id).map(TripSelection.Source.playlist)
        case .show(let id):
            if window == nil, let trip = app.library.trip(pin) { return .pinned(trip) }
            guard let publication = app.listingVersion else { return nil }
            return .preview(TripWindow(showID: id, limit: limit(in: app.library), publication: publication))
        case .manual:
            return nil
        }
    }

    func request(in app: AppModel) -> Request? {
        guard case .preview(let window) = source(in: app) else { return nil }
        return request(for: window, in: app)
    }

    private func request(for window: TripWindow, in app: AppModel) -> Request {
        Request(window: window, online: app.policy.allowsNetwork, retry: retryID)
    }

    func state(in app: AppModel) -> State {
        guard let source = source(in: app) else { return .failed("Choose a show or playlist.") }
        if case .preview(let window) = source {
            return cached(request(for: window, in: app)) ?? .loading
        }
        guard let selection = TripSelection.local(source, in: app.library) else {
            return .failed("Some episodes are missing. Review the selection in Library.")
        }
        return .ready(selection)
    }

    func retry() { retryID = UUID() }

    func load(_ request: Request?, in app: AppModel, policy: AppModel.EmptyWindowPolicy) async {
        guard let request, request == self.request(in: app), !Task.isCancelled else { return }
        guard cached(request) == nil else { return }
        let read = UUID()
        activeRead = read
        let state: State
        do {
            guard let show = app.shows[request.window.showID] else { throw CocoaError(.fileNoSuchFile) }
            // Claim the tap before suspension, even if the view disappears during refresh.
            let refresh = request.retry != nil && request.retry != consumedRetry
            consumedRetry = request.retry
            let items = try await app.tripWindow(for: show, limit: request.window.limit,
                                                 policy: refresh ? .refreshIfEmpty : policy)
            state = .ready(items)
        } catch let failure as AppModel.TripRefreshFailure {
            state = .failed(failure.message)
        } catch {
            state = .failed("Couldn’t read episodes. Try again.")
        }
        // A refresh can publish a new listing. Its task will read the new window.
        guard !Task.isCancelled, activeRead == read, request == self.request(in: app) else { return }
        result = (request, state)
    }

    // Capture the reviewed values before showing the alert. An edit followed by
    // an undo still belongs to a newer draft, even with identical values.
    func preparation(for selection: TripSelection, in app: AppModel) -> @MainActor () async -> Void {
        let pin = pin(in: app.library)
        let previous = app.library.trip(pin)
        let episodes = selection.episodes
        let size: Int? = if case .show = pin { limit(in: app.library) } else { nil }
        let token = revision
        let current = { self.revision == token && self.pin(in: app.library) == pin }
        return { [self] in
            guard current(), previous == app.library.trip(pin), selection.source == source(in: app),
                  selection.matchesRecordings(in: app.library) else {
                app.error = "This trip changed. Review it before preparing it again."
                return
            }
            guard !app.isPreparingTrip(pin) else { return }
            let committed = await app.prepareTrip(pin, episodes: episodes, window: size)
            if committed && current() { window = nil }
        }
    }
}

extension Library {
    func playlist(_ id: String) -> Playlist? {
        id == queue.id ? queue : playlists.first { $0.id == id }
    }

    func trip(_ pin: DownloadManifest.Pin) -> Trip? {
        trips.first { $0.pin == pin }
    }

    // Confirmation and download reconciliation must agree on every surviving owner.
    var tripPins: [String: Set<DownloadManifest.Pin>] {
        var pins: [String: Set<DownloadManifest.Pin>] = [:]
        for trip in trips {
            for id in trip.pinnedIDs { pins[id, default: []].insert(trip.pin) }
        }
        return pins
    }

    // Release removed members in the same transaction as an edit. A queue advance
    // must keep the currently playing file available through pause and relaunch.
    mutating func pruneTrips() {
        trips = trips.compactMap { trip in
            guard case .playlist(let id) = trip.pin else { return trip }
            guard let list = playlist(id) else { return nil }
            var retained = Set(list.episodeIDs)
            if id == queue.id, let currentID { retained.insert(currentID) }
            var updated = trip
            if updated.retainedCurrentID != currentID { updated.retainedCurrentID = nil }
            updated.episodeIDs.removeAll { !retained.contains($0) }
            updated.skipped.formIntersection(retained)
            return updated
        }
    }
}

struct TripSummary {
    var ready: [Episode] = []
    var missing: [Episode] = []
    var count: Int { ready.count + missing.count }
    var bytes: Int64 = 0
    var remainingBytes: Int64 = 0
    var unknownSizes = 0
    var seconds = 0.0
    var unknownDurations = 0

    var allPlayed: Bool { !ready.isEmpty && seconds == 0 && unknownDurations == 0 }

    // A verified copy can belong to a different trip or a manual download.
    func isPrepared(for plan: Trip?, previewing: Bool) -> Bool {
        guard let plan, !previewing, !ready.isEmpty, missing.isEmpty, plan.skipped.isEmpty else { return false }
        return plan.episodeIDs == ready.map(\.id)
    }

    func needsSpace(_ free: Int64?) -> Bool {
        guard let free, !missing.isEmpty else { return false }
        return free <= 0 || remainingBytes > free
    }
}

extension AppModel {
    func tripSummary(_ episodes: [Episode]) -> TripSummary {
        var summary = TripSummary()
        var seen = Set<String>()
        for episode in episodes where seen.insert(episode.id).inserted {
            let record = library.records[episode.id]
            let item = downloads.manifest[episode.id]
            if downloads.localURL(for: episode) != nil, let audio = item?.audio {
                summary.ready.append(episode)
                summary.bytes += audio.stamp.bytes
                guard record?.finished != true else { continue }
                if let remaining = SearchRepository.remainingSeconds(episode, in: library) {
                    summary.seconds += remaining
                } else {
                    summary.unknownDurations += 1
                }
            } else {
                summary.missing.append(episode)
                let observed = record?.duration ?? 0
                let duration = observed > 0 ? observed : episode.duration
                let transferred = item?.state == .pending ? item?.receivedBytes ?? 0 : 0
                let total = item?.expectedBytes ?? (duration > 0 && duration <= 31_536_000 ? Int64(duration * 16_000) : 0)
                if total > 0 { summary.remainingBytes += max(0, total - transferred) }
                else { summary.unknownSizes += 1 }
            }
        }
        return summary
    }

    func pinName(_ pin: DownloadManifest.Pin) -> String {
        switch pin {
        case .manual: "Manual download"
        case .show(let id): shows[id]?.title ?? "Show"
        case .playlist(let id): library.playlist(id)?.name ?? "Playlist"
        }
    }

    enum EmptyWindowPolicy { case cachedOnly, refreshIfEmpty }

    struct TripRefreshFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func tripWindow(for show: Podcast, limit: Int,
                    policy emptyWindow: EmptyWindowPolicy = .refreshIfEmpty) async throws -> TripSelection {
        guard Trip.windows.contains(limit) else { throw CocoaError(.fileReadUnknown) }
        func read() async throws -> TripSelection {
            let page = try await readListings { try await $0.newestEpisodes(showID: show.id, limit: limit) }
            guard page.publication == listingVersion else { throw EpisodeRepository.ExpiredCursor() }
            let window = TripWindow(showID: show.id, limit: limit, publication: page.publication)
            return TripSelection(source: .preview(window), episodes: page.episodes)
        }

        let cached = try await read()
        guard emptyWindow == .refreshIfEmpty, cached.episodes.isEmpty, policy.allowsNetwork else { return cached }
        let update = try await refresh(show, manual: true)
        try Task.checkCancellation()
        if let message = update.status.lastError { throw TripRefreshFailure(message: message) }
        return try await read()
    }

    func cancelTrip(_ pin: DownloadManifest.Pin) {
        guard let index = library.trips.firstIndex(where: { $0.pin == pin }) else { return }
        let unfinished = library.trips[index].episodeIDs.filter { id in
            guard let record = library.records[id] else { return true }
            return downloads.localURL(for: record.episode) == nil
        }
        library.trips[index].skipped.formUnion(unfinished)
    }

    func unpin(_ pin: DownloadManifest.Pin) {
        library.trips.removeAll { $0.pin == pin }
    }

    func release(_ pin: DownloadManifest.Pin, for episode: Episode) {
        if pin == .manual { downloads.remove(episode) }
        else if let index = library.trips.firstIndex(where: { $0.pin == pin }) {
            if library.trips[index].retainedCurrentID == episode.id {
                library.trips[index].retainedCurrentID = nil
            } else {
                library.trips[index].skipped.insert(episode.id)
            }
        }
    }
}
