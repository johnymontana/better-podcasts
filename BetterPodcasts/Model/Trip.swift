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

/// A library selection follows a confirmed pin. A preview belongs to the publication that supplied it.
enum TripSelection: Equatable, Sendable {
    case library([Episode])
    case preview([Episode], publication: LibraryStore.Revision)

    var episodes: [Episode] {
        switch self {
        case .library(let items), .preview(let items, _): items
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
    private var revision = UUID()

    init(choice: DownloadManifest.Pin? = nil) { self.choice = choice }

    func pin(in library: Library) -> DownloadManifest.Pin {
        choice ?? .playlist(library.queue.id)
    }

    func limit(in library: Library) -> Int {
        window ?? library.trip(pin(in: library))?.window ?? 5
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
            let unchanged = switch (pin, selection) {
            case (.playlist(let id), .library):
                app.library.playlist(id)?.episodeIDs == episodes.map(\.id)
            case (.show, .library):
                window == nil && previous?.episodeIDs == episodes.map(\.id)
            case (.show, .preview(_, let publication)):
                publication == app.listingVersion && (window != nil || previous == nil)
            default:
                false
            }
            guard current(), unchanged, previous == app.library.trip(pin) else {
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
        func read() async throws -> TripSelection {
            guard Trip.windows.contains(limit), let publication = listingVersion else {
                throw CocoaError(.fileReadUnknown)
            }
            let page = try await readListings { try await $0.page(showID: show.id, limit: limit) }
            return .preview(page.episodes, publication: publication)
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
