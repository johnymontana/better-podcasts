import Foundation
import Observation

/// The rows, cursor and source always belong to the same completed read.
@MainActor @Observable
final class ShowListing {
    struct Lookup: Equatable {
        let showID: String
        let title: String
        let oldestFirst: Bool
        let finished: Set<String>?
        let audio: [String: VerifiedAudio]?
        let snapshot: String?
        let feed: String?

        var filtered: Bool { !title.isEmpty || finished != nil || audio != nil }
    }

    struct Page {
        let lookup: Lookup
        let episodes: [Episode]
        let next: EpisodeRepository.Cursor?
        let source: EpisodeRepository.Page.Source
        let revision: EpisodeRepository.Revision?

        var empty: Bool { episodes.isEmpty && !lookup.filtered }
    }

    private enum Phase: Equatable {
        case idle, loading(UUID), appending(UUID), failed
    }

    private var phase = Phase.idle
    private var page: Page?

    var reading: Bool { phase != .idle && phase != .failed }
    var failed: Bool { phase == .failed }

    func opened(_ showID: String) -> Bool { page?.lookup.showID == showID }

    func result(for lookup: Lookup) -> Page? {
        page?.lookup == lookup ? page : nil
    }

    func cancel() { phase = .idle }

    func load(_ input: Lookup, in app: AppModel) async {
        await read(input, in: app, previous: nil)
    }

    func append(_ current: Page, in app: AppModel) async {
        guard !reading, current.next != nil, current.next == page?.next else { return }
        await read(current.lookup, in: app, previous: current)
    }

    private func read(_ input: Lookup, in app: AppModel, previous: Page?) async {
        guard let repository = app.episodes, !Task.isCancelled else { return }
        let request: Phase = previous == nil ? .loading(UUID()) : .appending(UUID())
        phase = request
        defer { if phase == request { phase = .idle } }
        do {
            let filter = try await app.showFilter(for: input)
            guard phase == request else { return }
            let batch = try await repository.page(showID: input.showID, filter: filter, after: previous?.next)
            guard phase == request, !Task.isCancelled else { return }
            page = Page(lookup: input, episodes: (previous?.episodes ?? []) + batch.episodes,
                        next: batch.next, source: batch.source, revision: batch.revision)
        } catch is EpisodeRepository.ExpiredCursor {
            if phase == request, previous != nil { await load(input, in: app) }
        } catch {
            if phase == request, !Task.isCancelled { phase = .failed }
        }
    }
}

extension AppModel {
    func showLookup(_ showID: String, title: String, oldestFirst: Bool,
                    unplayed: Bool, localOnly: Bool) -> ShowListing.Lookup {
        let finished = unplayed ? Set(library.records.values.compactMap { record in
            record.episode.showID == showID && record.finished ? record.episode.id : nil
        }) : nil
        return .init(showID: showID, title: title, oldestFirst: oldestFirst, finished: finished,
                     audio: localOnly ? downloads.readyAudio(for: showID) : nil,
                     snapshot: snapshot?.id, feed: feedRevision)
    }

    fileprivate func showFilter(for input: ShowListing.Lookup) async throws -> EpisodeRepository.ShowFilter {
        var filter = EpisodeRepository.ShowFilter(title: input.title, oldestFirst: input.oldestFirst,
                                                 finished: input.finished, includeLibraryFallback: true)
        if let audio = input.audio { filter.verified = try await downloads.verifiedIDs(in: audio) }
        return filter
    }
}
