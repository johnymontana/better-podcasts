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
