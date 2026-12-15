import Foundation

struct MixBuilder {
    struct Candidate {
        let episode: Episode
        let duration: Double? // Measured from the verified local file.
    }

    struct Item: Identifiable, Equatable {
        let episode: Episode
        let seconds: Double
        var id: String { episode.id }
    }

    private(set) var items: [Item] = []
    private(set) var seconds = 0.0
    private(set) var unknown = 0
    private(set) var tooLong = 0
    private(set) var excluded = 0
    let budget: Double
    var unused: Double { budget - seconds }

    // Input rank resolves ties by episode ID. Give every show a turn before
    // revisiting repeat shows, preserving input order within each pass.
    init(ranked: [Candidate], minutes: Int, library: Library, maxMinutes: Int? = nil,
         excluding ids: Set<String> = []) {
        budget = Double(minutes) * 60
        let itemLimit = min(budget, Double(maxMinutes ?? minutes) * 60)
        var seen = Set<String>()
        var shows = Set<String>()
        var deferred: [Item] = []
        for candidate in ranked {
            let episode = candidate.episode
            guard seen.insert(episode.id).inserted else { continue }
            guard let duration = candidate.duration,
                  let cost = SearchRepository.remainingSeconds(episode, in: library, verifiedDuration: duration)
            else { unknown += 1; continue }
            if cost > itemLimit { tooLong += 1; continue }
            if ids.contains(episode.id) { excluded += 1; continue }
            let item = Item(episode: episode, seconds: cost)
            if shows.contains(episode.showID) {
                deferred.append(item)
            } else if include(item) {
                shows.insert(episode.showID)
            }
        }
        for item in deferred { include(item) }
    }

    @discardableResult
    private mutating func include(_ item: Item) -> Bool {
        guard item.seconds <= unused, seconds + item.seconds <= budget else { tooLong += 1; return false }
        items.append(item)
        seconds += item.seconds
        return true
    }
}

struct MixPreview {
    struct Request: Equatable {
        let minutes: Int
        let query: SearchRepository.Query
        let excluded: Set<String>
        let library: Library
        let files: [String: VerifiedAudio]
        let seed: String?
        let feed: String?
        let discussion: String?
    }

    enum Destination { case playlist(String), queue }
    enum EmptyReason { case noDownloads, finished, filtered, tooLong, unknown, excluded }

    let request: Request
    let mix: MixBuilder
    let emptyReason: EmptyReason?
}

extension AppModel {
    func mixRequest(minutes: Int, query: SearchRepository.Query, excluding ids: Set<String> = []) -> MixPreview.Request {
        var query = query
        query.localOnly = true
        return .init(minutes: minutes, query: query, excluded: ids, library: library,
                     files: downloads.manifest.compactMapValues { $0.state == .ready ? $0.audio : nil },
                     seed: snapshot?.id, feed: feedRevision, discussion: discussionRevision)
    }

    func previewMix(_ request: MixPreview.Request) async throws -> MixPreview {
        guard let search else { throw CocoaError(.fileReadUnknown) }
        // Measure individual limits against the same verified audio as the total.
        var filters = request.query
        filters.maxMinutes = nil
        let hits = try await search.ranked(filters, library: request.library, downloads: downloads,
                                           limit: request.files.count)
        var candidates: [MixBuilder.Candidate] = []
        for hit in hits {
            try Task.checkCancellation()
            guard let media = downloads.verifiedMedia(for: hit.episode) else { continue }
            let duration = await AudioFiles.duration(of: media.url)
            candidates.append(.init(episode: hit.episode, duration: duration))
        }
        try Task.checkCancellation()
        let mix = MixBuilder(ranked: candidates, minutes: request.minutes, library: request.library,
                             maxMinutes: request.query.maxMinutes, excluding: request.excluded)
        return MixPreview(request: request, mix: mix, emptyReason: emptyReason(for: mix, request: request))
    }

    private func emptyReason(for mix: MixBuilder, request: MixPreview.Request) -> MixPreview.EmptyReason? {
        guard mix.items.isEmpty else { return nil }
        if mix.excluded > 0 { return .excluded }
        if mix.tooLong > 0 { return .tooLong }
        if mix.unknown > 0 { return .unknown }
        // Filters may have hidden every hit before search checked the files.
        let audio = verifiedEpisodes
        guard !audio.isEmpty else { return .noDownloads }
        if request.query.unfinished, audio.allSatisfy({ request.library.records[$0.id]?.finished == true }) {
            return .finished
        }
        return .filtered
    }

    // Compare with the snapshot captured when the listener opened the prompt.
    // Recheck stamps at the point of use, with no suspension before the edit.
    func confirmMix(_ preview: MixPreview, into destination: MixPreview.Destination,
                    excluding excluded: Set<String> = []) -> Bool {
        let request = preview.request
        let items = preview.mix.items
        guard !items.isEmpty, !saveFailed, pendingStart == nil,
              request == mixRequest(minutes: request.minutes, query: request.query, excluding: excluded),
              items.allSatisfy({ library.records[$0.id] != nil && downloads.verifiedMedia(for: $0.episode) != nil })
        else { return false }
        let ids = items.map(\.id)
        switch destination {
        case .playlist(let name):
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return false }
            library.playlists.append(Playlist(id: UUID().uuidString, name: title, episodeIDs: ids))
        case .queue:
            library.queue.episodeIDs = ids
        }
        return true
    }
}
