#if DEBUG
import XCTest
@testable import BetterPodcasts

@MainActor
final class MixBuilderTests: XCTestCase {
    private func candidate(_ id: String, _ seconds: Double, show: String = "1050462261") -> MixBuilder.Candidate {
        let episode = Episode(id: id, showID: show, title: id, summary: "",
                              audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                              published: nil, duration: seconds)
        return .init(episode: episode, duration: seconds)
    }

    func testDurationBatchKeepsMissingAudioInRankOrderAndHonorsCancellation() async throws {
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "FixtureClip", withExtension: "m4a"))
        let missing = URL.temporaryDirectory.appending(component: UUID().uuidString + ".m4a")
        let files = [clip, missing, clip, clip, missing, clip, missing]
        let durations = try await AudioFiles.durations(of: files)
        let seconds = try XCTUnwrap(durations.first ?? nil)
        XCTAssertGreaterThan(seconds, 0)
        XCTAssertEqual(durations, [seconds, nil, seconds, seconds, nil, seconds, nil])
        let cancelled = Task { try await AudioFiles.durations(of: files) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("Cancelled measurements should not produce a preview")
        } catch is CancellationError {}
    }

    func testExactFitAfterFractionalResumeRejectsOneSecondAndFractionalOverflow() {
        var library = Library()
        let partial = candidate("partial", 60.625)
        library.remember(partial.episode)
        library.records[partial.episode.id]?.position = 10.125
        library.rate = 1.25
        // 40.4 seconds played at 1.25× leaves exactly 19.6 seconds.
        let ranked = [partial, candidate("one-second-over", 25.75), candidate("fraction-over", 24.501),
                      candidate("exact", 24.5)]
        let result = MixBuilder(ranked: ranked, minutes: 1, library: library)
        XCTAssertEqual(result.items.map(\.id), ["partial", "exact"])
        XCTAssertEqual(result.seconds, 60)
        XCTAssertEqual(result.unused, 0)
        XCTAssertEqual(result.tooLong, 2)
        library.rate = 1
        let slower = MixBuilder(ranked: ranked, minutes: 1, library: library)
        XCTAssertEqual(slower.items.map(\.id), ["partial"])
        XCTAssertEqual(slower.seconds, 50.5)
        XCTAssertEqual(slower.unused, 9.5)
    }

    func testDeterministicDiversityAndDuplicateRemoval() {
        let first = candidate("a", 10)
        let ranked = [candidate("over", 61), first, first, candidate("b", 10), candidate("c", 20, show: "394775318")]
        for _ in 0..<3 {
            let result = MixBuilder(ranked: ranked, minutes: 1, library: Library())
            XCTAssertEqual(result.items.map(\.id), ["a", "c", "b"])
            XCTAssertEqual(result.unused, 20)
        }
    }

    func testExcludingBeforeFittingPromotesAnotherShowAndUndoRestoresOrder() {
        let ranked = [candidate("a", 35), candidate("b", 30), candidate("c", 30, show: "other"),
                      candidate("d", 25), candidate("over", 61, show: "third")]
        func build(_ excluded: Set<String>) -> MixBuilder {
            MixBuilder(ranked: ranked, minutes: 1, library: Library(), maxMinutes: 1, excluding: excluded)
        }
        let original = build([])
        XCTAssertEqual(original.items.map(\.id), ["a", "d"])
        let edited = build(["a"])
        XCTAssertEqual(edited.items.map(\.id), ["b", "c"])
        XCTAssertEqual(edited.seconds, 60)
        XCTAssertEqual(edited.unused, 0)
        let one = build(["a", "b", "d"])
        XCTAssertEqual(one.items.map(\.id), ["c"])
        XCTAssertEqual(one.unused, 30)
        XCTAssertEqual(build([]).items.map(\.id), original.items.map(\.id))
    }

    func testUnknownLengthsStaleTimingAndNoEligibleItems() {
        var library = Library()
        let stale = candidate("stale", 10).episode
        let pastEnd = candidate("resume", 90).episode
        library.remember(stale)
        library.records[stale.id]?.duration = 20
        library.remember(pastEnd)
        library.records[pastEnd.id]?.position = 31
        let result = MixBuilder(ranked: [
            .init(episode: stale, duration: 61),
            .init(episode: pastEnd, duration: 30),
            .init(episode: candidate("unreadable", 50).episode, duration: nil),
            .init(episode: candidate("unknown", 0).episode, duration: 30),
            candidate("invalid", .infinity)
        ], minutes: 1, library: library)
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.unused, 60)
        XCTAssertEqual(result.tooLong, 1)
        XCTAssertEqual(result.unknown, 4)
    }

    private func prepared(_ services: AppServices) async throws -> AppModel {
        let app = AppModel(services: services)
        await app.load()
        let first = candidate("a", 30).episode
        let second = candidate("b", 10, show: "394775318").episode
        app.enqueue(second, next: false)
        app.enqueue(first, next: false)
        app.download(first)
        app.download(second)
        await app.checkpoint()
        app.library.records[first.id]?.position = 10.125
        app.setOffline(true)
        try await waitUntilOffline(app)
        return app
    }

    func testEmptyReasonsUseVerifiedFilesEvenWhenFiltersHideEveryHit() async throws {
        let services = offlineServices()
        let app = try await prepared(services)
        let dispatched = services.fixtures?.dispatched
        var query = SearchRepository.Query(unfinished: true)
        func preview(excluding ids: Set<String> = []) async throws -> MixPreview {
            try await app.previewMix(app.mixRequest(minutes: 1, query: query, excluding: ids))
        }
        let excluded = try await preview(excluding: ["a", "b"])
        XCTAssertEqual(excluded.emptyReason, .excluded)
        XCTAssertFalse(app.confirmMix(excluded, into: .queue))
        app.library.rate = 0.25
        let long = try await preview()
        XCTAssertEqual(long.emptyReason, .tooLong)
        app.library.rate = 1
        app.library.records["a"]?.finished = true
        let one = try await preview()
        XCTAssertNil(one.emptyReason)
        XCTAssertEqual(one.mix.items.map(\.id), ["b"])
        query.topicIDs = ["business"]
        let filtered = try await preview()
        XCTAssertEqual(filtered.emptyReason, .filtered)
        query.topicIDs = []
        app.library.records["b"]?.finished = true
        let finished = try await preview()
        XCTAssertEqual(finished.emptyReason, .finished)
        for id in ["a", "b"] {
            let episode = try XCTUnwrap(app.library.records[id]?.episode)
            try FileManager.default.removeItem(at: XCTUnwrap(app.downloads.localURL(for: episode)))
        }
        XCTAssertEqual(app.mixRequest(minutes: 1, query: query).files.count, 2)
        let missing = try await preview()
        XCTAssertEqual(missing.emptyReason, .noDownloads)
        XCTAssertEqual(app.library.queue.episodeIDs, ["b", "a"])
        XCTAssertNil(app.player.episode)
        XCTAssertEqual(app.policy.state, .offline)
        XCTAssertEqual(services.fixtures?.dispatched, dispatched)
    }

    func testReviewChangesRejectBothActionsAndSavingPreservesEveryManualDownload() async throws {
        let services = offlineServices()
        let app = AppModel(services: services)
        await app.load()
        let episodes = try BaselineFixture.seed().episodes.filter { $0.showID == "1050462261" }
        XCTAssertEqual(episodes.map(\.title), ["Local episode 1", "Local episode 2", "Local episode 3"])
        let excluded: Set<String> = [try XCTUnwrap(episodes.first?.id)]
        for episode in episodes {
            app.enqueue(episode, next: false)
            app.download(episode)
        }
        await app.checkpoint()
        app.setOffline(true)
        try await waitUntilOffline(app)
        let original = app.library
        let manifest = app.downloads.manifest
        let query = SearchRepository.Query(unfinished: true)
        let before = try await app.previewMix(app.mixRequest(minutes: 1, query: query))
        XCTAssertEqual(before.mix.items.map(\.episode.title), ["Local episode 1", "Local episode 3"])
        let edited = try await app.previewMix(app.mixRequest(minutes: 1, query: query, excluding: excluded))
        XCTAssertEqual(edited.mix.items.map(\.episode.title), ["Local episode 3", "Local episode 2"])
        XCTAssertFalse(app.confirmMix(before, into: .queue, excluding: excluded))
        XCTAssertFalse(app.confirmMix(edited, into: .playlist("Stale"), excluding: []))
        XCTAssertEqual(app.library, original)
        XCTAssertTrue(app.confirmMix(edited, into: .playlist("Commute"), excluding: excluded))
        XCTAssertEqual(app.library.playlists.first?.episodeIDs, edited.mix.items.map(\.id))
        XCTAssertEqual(app.library.queue, original.queue)
        XCTAssertNil(app.player.episode)
        let nextReview = try await app.previewMix(app.mixRequest(minutes: 1, query: query, excluding: excluded))
        XCTAssertTrue(app.confirmMix(nextReview, into: .queue, excluding: excluded))
        await app.checkpoint()
        XCTAssertEqual(app.library.queue.episodeIDs, edited.mix.items.map(\.id))
        XCTAssertEqual(app.downloads.manifest, manifest)
        for episode in episodes {
            XCTAssertTrue(app.play(episode, localOnly: true))
            try await waitForPlayback(app.player)
            XCTAssertEqual(app.player.episode?.id, episode.id)
            app.player.pause()
        }
    }

    func testOfflineTopicsCompletionAndBothDestinationsSurviveReopening() async throws {
        let services = offlineServices()
        do {
            let app = try await prepared(services)
            let requests = services.fixtures?.dispatched
            var query = SearchRepository.Query(topicIDs: ["business"], unfinished: true)
            let business = try await app.previewMix(app.mixRequest(minutes: 1, query: query))
            XCTAssertEqual(business.mix.items.map(\.id), ["a"])
            query.topicIDs.insert("arts")
            let both = try await app.previewMix(app.mixRequest(minutes: 1, query: query))
            XCTAssertEqual(both.mix.items.map(\.id), ["a", "b"])
            // Both downloads use the same 30-second AAC despite a stale ten-second listing.
            // The simulator trims about 0.07 seconds of encoder padding per clip.
            XCTAssertEqual(both.mix.seconds, 49.875, accuracy: 0.2)
            XCTAssertFalse(app.confirmMix(both, into: .playlist("  ")))
            XCTAssertTrue(app.confirmMix(both, into: .playlist(" Commute ")))
            XCTAssertEqual(app.library.queue.episodeIDs, ["b", "a"])
            XCTAssertNil(app.player.episode)
            app.library.records["b"]?.finished = true
            let unfinished = try await app.previewMix(app.mixRequest(minutes: 1, query: query))
            XCTAssertEqual(unfinished.mix.items.map(\.id), ["a"])
            query.unfinished = false
            app.player.setRate(2)
            let replay = try await app.previewMix(app.mixRequest(minutes: 1, query: query))
            XCTAssertEqual(replay.mix.seconds, 49.875 / 2, accuracy: 0.2)
            XCTAssertTrue(app.confirmMix(replay, into: .queue))
            XCTAssertNil(app.player.episode)
            await app.checkpoint()
            XCTAssertFalse(app.saveFailed)
            XCTAssertEqual(services.fixtures?.dispatched, requests)
        }
        let reopened = AppModel(services: services)
        await reopened.load()
        XCTAssertNil(reopened.startupError)
        XCTAssertEqual(reopened.library.queue.episodeIDs, ["a", "b"])
        XCTAssertEqual(reopened.library.playlists.map(\.name), ["Commute"])
        XCTAssertEqual(reopened.library.playlists.first?.episodeIDs, ["a", "b"])
        XCTAssertEqual(reopened.library.records["a"]?.position, 10.125)
        XCTAssertEqual(reopened.library.records["b"]?.finished, true)
        XCTAssertEqual(reopened.library.rate, 2)
    }

    func testFileLossSpeedProgressAndReorderInvalidateBothPrompts() async throws {
        let app = try await prepared(offlineServices())
        func preview() async throws -> MixPreview {
            let result = try await app.previewMix(app.mixRequest(minutes: 1, query: .init()))
            XCTAssertEqual(result.mix.items.map(\.id), ["a", "b"])
            return result
        }
        func reject(_ stale: MixPreview) {
            let before = app.library
            XCTAssertFalse(app.confirmMix(stale, into: .queue))
            XCTAssertFalse(app.confirmMix(stale, into: .playlist("Obsolete")))
            XCTAssertEqual(app.library, before)
        }
        let speed = try await preview()
        app.player.setRate(1.5)
        reject(speed)
        let progress = try await preview()
        app.library.records["a"]?.position = 12.375
        reject(progress)
        let order = try await preview()
        app.replaceEpisodes(in: app.library.queue.id, with: ["a", "b"])
        reject(order)
        let file = try await preview()
        let first = try XCTUnwrap(file.mix.items.first?.episode)
        try FileManager.default.removeItem(at: XCTUnwrap(app.downloads.localURL(for: first)))
        reject(file)
        await app.checkpoint()
        let regenerated = try await app.previewMix(app.mixRequest(minutes: 1, query: .init()))
        XCTAssertEqual(regenerated.mix.items.map(\.id), ["b"])
        XCTAssertEqual(regenerated.mix.unused, 40, accuracy: 0.2)
        XCTAssertEqual(app.library.queue.episodeIDs, ["a", "b"])
    }
}
#endif
