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
        let publication: LibraryStore.Revision?

        var filtered: Bool { !title.isEmpty || finished != nil || audio != nil }
    }

    struct Page {
        let lookup: Lookup
        let verified: Set<String>?
        let episodes: [Episode]
        let next: EpisodeRepository.Cursor?
        let source: EpisodeRepository.Page.Source
        let revision: EpisodeRepository.Revision?

        var empty: Bool { episodes.isEmpty && !lookup.filtered }
    }

    private enum Phase: Equatable {
        case idle, reading(UUID), failed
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
        await read(input, in: app, previous: nil, retaining: result(for: input)?.verified)
    }

    func append(_ current: Page, in app: AppModel) async {
        guard !reading, current.next != nil, current.next == page?.next else { return }
        await read(current.lookup, in: app, previous: current)
    }

    private func read(_ input: Lookup, in app: AppModel, previous: Page?,
                      retaining verified: Set<String>? = nil) async {
        guard input.publication == app.listingVersion, !Task.isCancelled else { return }
        let request = Phase.reading(UUID())
        phase = request
        defer { if phase == request { phase = .idle } }
        do {
            let filter = try await app.showFilter(for: input)
            guard phase == request, !Task.isCancelled, input.publication == app.listingVersion else { return }
            // A remount or foreground check still verifies the files, but an
            // unchanged local selection keeps every loaded page and its cursor.
            if let verified, verified == filter.verified { return }
            let batch = try await app.readListings {
                try await $0.page(showID: input.showID, filter: filter, after: previous?.next)
            }
            guard phase == request, !Task.isCancelled else { return }
            page = Page(lookup: input, verified: filter.verified,
                        episodes: (previous?.episodes ?? []) + batch.episodes,
                        next: batch.next, source: batch.source, revision: batch.revision)
        } catch is CancellationError {
            return
        } catch is EpisodeRepository.ExpiredCursor {
            if phase == request, previous != nil { await read(input, in: app, previous: nil) }
        } catch {
            if phase == request, !Task.isCancelled { phase = .failed }
        }
    }
}

extension AppModel {
    func showLookup(_ showID: String, title: String, oldestFirst: Bool,
                    unplayed: Bool, localOnly: Bool) -> ShowListing.Lookup {
        let finished = unplayed ? library.records.finished(in: showID) : nil
        return .init(showID: showID, title: title, oldestFirst: oldestFirst, finished: finished,
                     audio: localOnly ? downloads.readyAudio(for: showID) : nil,
                     publication: listingVersion)
    }

    fileprivate func showFilter(for input: ShowListing.Lookup) async throws -> EpisodeRepository.ShowFilter {
        var filter = EpisodeRepository.ShowFilter(title: input.title, oldestFirst: input.oldestFirst,
                                                 finished: input.finished, includeLibraryFallback: true)
        if let audio = input.audio { filter.verified = try await downloads.verifiedIDs(in: audio) }
        return filter
    }
}
