#if DEBUG
import XCTest
@testable import BetterPodcasts

@MainActor
final class TripPreparationTests: XCTestCase {
    private let first = Episode(id: "first", showID: "1050462261", title: "First", summary: "",
                                audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                                published: Date(timeIntervalSince1970: 100), duration: 6_000)
    private let second = Episode(id: "second", showID: "1050462261", title: "Second", summary: "",
                                 audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                                 published: nil, duration: 0)
    private let queue = DownloadManifest.Pin.playlist("queue")

    private func open(_ services: AppServices, free: Int64 = 500_000_000) async -> AppModel {
        let model = AppModel(services: services, now: { Date(timeIntervalSince1970: 123) }, capacity: { free })
        await model.load()
        XCTAssertNil(model.startupError)
        return model
    }

    func testDuplicateMembershipAndManualCopySurviveEitherListAndReopen() async throws {
        let services = offlineServices()
        do {
            let app = await open(services)
            app.download(first)
            app.createPlaylist("Ferry", episode: first)
            app.enqueue(first, next: false)
            let pin = DownloadManifest.Pin.playlist(try XCTUnwrap(app.library.playlists.first?.id))
            await app.prepareTrip(pin, episodes: [first, first])
            await app.prepareTrip(queue, episodes: [first])
            XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 1)
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [.manual, queue, pin])
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: services.downloadsDirectory.path).count, 1)
            app.unpin(pin)
            await app.checkpoint()
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [.manual, queue])
            app.unpin(queue)
            await app.checkpoint()
        }
        let restored = await open(services)
        XCTAssertEqual(restored.downloads.manifest[first.id]?.pins, [.manual])
        XCTAssertNotNil(restored.downloads.localURL(for: first))
        XCTAssertTrue(restored.library.trips.isEmpty)
        XCTAssertEqual(restored.library.queue.episodeIDs, [first.id])
    }

    func testEditsChangeWindowCancelAndRelaunchWithSharedTask() async throws {
        let services = offlineServices(download: "hanging")
        let show = DownloadManifest.Pin.show(first.showID)
        do {
            let app = await open(services)
            app.createPlaylist("Drive", episode: first)
            let id = try XCTUnwrap(app.library.playlists.first?.id)
            app.add([second], to: id)
            await app.prepareTrip(.playlist(id), episodes: [first, second])
            await app.prepareTrip(show, episodes: [first, second], window: 2)
            app.enqueue(first, next: true)
            await app.prepareTrip(queue, episodes: [first])
            guard let tasks = services.fixtures?.transfers, tasks.count == 2 else { return XCTFail("Expected two tasks") }
            app.downloads.progress(first, taskID: tasks[0].taskIdentifier, written: 30, expected: 100)
            app.renamePlaylist(id, to: "Drive home")
            app.replaceEpisodes(in: id, with: [second.id])
            await app.checkpoint()
            XCTAssertEqual(app.tripSummary([first]).remainingBytes, 70)
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [show, queue])
            await app.prepareTrip(show, episodes: [first], window: 1)
            XCTAssertEqual(app.downloads.manifest[second.id]?.pins, [.playlist(id)])
            app.deletePlaylist(id)
            app.cancelTrip(show)
            await app.checkpoint()
            XCTAssertEqual(tasks.map(\.state), [.running, .completed])
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [queue])
            XCTAssertEqual(app.downloads.manifest[second.id]?.pins, [])
        }
        let restored = await open(services)
        XCTAssertTrue(restored.library.playlists.isEmpty)
        XCTAssertEqual(restored.library.trip(show)?.window, 1)
        XCTAssertEqual(restored.library.trip(show)?.skipped, [first.id])
        XCTAssertEqual(restored.downloads.manifest[first.id]?.pins, [queue])
        XCTAssertEqual(restored.downloads.manifest[first.id]?.state, .pending)
        XCTAssertEqual(restored.downloads.manifest[second.id]?.pins, [])
        restored.cancelTrip(queue)
        await restored.checkpoint()
        XCTAssertEqual(services.fixtures?.transfers.map(\.state), [.completed, .completed])
    }

    func testVerifiedCountsBytesTimeSpeedAndMissingFile() async throws {
        let app = await open(offlineServices())
        app.enqueue(first, next: false)
        app.enqueue(second, next: false)
        await app.prepareTrip(queue, episodes: [first, second])
        app.library.records[first.id]?.position = 600
        let items = [first, second, first]
        XCTAssertEqual(app.tripSummary(items).seconds, 5_400)
        app.library.rate = 1.5
        let summary = app.tripSummary(items)
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.ready.count, 2)
        XCTAssertEqual(summary.unknownDurations, 1)
        XCTAssertEqual(summary.seconds, 3_600)
        let path = try XCTUnwrap(app.downloads.localURL(for: first))
        XCTAssertEqual(summary.bytes, 2 * Int64(try Data(contentsOf: path).count))
        app.library.records[first.id]?.position = 1_500
        XCTAssertEqual(app.tripSummary(items).seconds, 3_000)
        app.library.records[first.id]?.finished = true
        XCTAssertEqual(app.tripSummary(items).seconds, 0)
        try FileManager.default.removeItem(at: path)
        XCTAssertEqual(app.tripSummary(items).missing, [first])
        await app.checkpoint()
    }

    func testLowStorageAndOfflineRestoreBeforePartialFailureAndRetry() async throws {
        let services = offlineServices(download: "partial")
        let items = [first, second]
        do {
            let app = await open(services, free: 10)
            for episode in items { app.enqueue(episode, next: false) }
            await app.prepareTrip(queue, episodes: items)
            let summary = app.tripSummary(items)
            XCTAssertTrue(summary.needsSpace(10))
            XCTAssertEqual(summary.remainingBytes, 96_000_000)
            XCTAssertEqual(summary.unknownSizes, 1)
            XCTAssertNil(services.fixtures?.dispatched[.backgroundTransfer])
            await app.checkpoint()
        }
        services.policy.setOffline(true)
        let app = await open(services)
        XCTAssertEqual(app.library.trip(queue)?.lastSync, Date(timeIntervalSince1970: 123))
        let uncached = try XCTUnwrap(app.shows["394775318"])
        let missing = try await app.tripWindow(for: uncached, limit: 2)
        XCTAssertTrue(missing.isEmpty)
        await app.prepareTrip(queue, episodes: items)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        app.setOffline(false)
        let refreshed = try await app.tripWindow(for: uncached, limit: 1)
        XCTAssertEqual(refreshed.count, 1)
        XCTAssertEqual(services.fixtures?.dispatched[.feed], 1)
        await app.prepareTrip(queue, episodes: items)
        XCTAssertEqual(app.tripSummary(items).ready, [first])
        XCTAssertEqual(app.downloads.manifest[second.id]?.state, .failed)
        await app.prepareTrip(queue, episodes: items)
        XCTAssertEqual(app.tripSummary(items).ready, items)
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 3)
        app.release(queue, for: second)
        await app.checkpoint()
        XCTAssertEqual(app.tripSummary(items).ready, [first])
        XCTAssertEqual(app.library.queue.episodeIDs, items.map(\.id))
    }

    func testInterruptedLastUnpinRepairsManifestBeforeResume() async throws {
        let services = offlineServices()
        do {
            let app = await open(services)
            app.download(first)
            app.enqueue(first, next: false)
            app.enqueue(second, next: false)
            await app.prepareTrip(queue, episodes: [first, second])
            await app.checkpoint()
            let store = try XCTUnwrap(app.episodes?.store)
            var unpinned = app.library
            unpinned.trips = []
            // Kill point after the library edit but before updating either file.
            try await store.save(unpinned, replacing: app.library)
            try await store.checkpoint()
        }
        services.policy.setOffline(true)
        for _ in 0..<2 {
            let app = await open(services)
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [.manual])
            XCTAssertNotNil(app.downloads.localURL(for: first))
            XCTAssertEqual(app.downloads.manifest[second.id]?.pins, [])
            XCTAssertNil(app.downloads.localURL(for: second))
            XCTAssertEqual(app.library.records[second.id]?.downloaded, false)
            XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 2)
            await app.checkpoint()
        }
    }

    func testPlayNextAndPlayLastRetainPreparedAudioThroughReopen() async throws {
        let services = offlineServices()
        let file: URL
        do {
            let app = await open(services)
            app.enqueue(first, next: false)
            app.enqueue(second, next: false)
            await app.prepareTrip(queue, episodes: [first, second])
            file = try XCTUnwrap(app.downloads.localURL(for: second))
            app.setOffline(true)
            try await waitUntilOffline(app)
            for next in [true, false] {
                app.enqueue(second, next: next)
                await app.checkpoint()
                XCTAssertEqual(app.library.queue.episodeIDs, next ? [second.id, first.id] : [first.id, second.id])
                XCTAssertEqual(app.downloads.manifest[second.id]?.pins, [queue])
                XCTAssertEqual(app.downloads.localURL(for: second), file)
            }
        }
        let restored = await open(services)
        XCTAssertEqual(restored.library.queue.episodeIDs, [first.id, second.id])
        XCTAssertEqual(restored.library.trip(queue)?.episodeIDs, [first.id, second.id])
        XCTAssertEqual(restored.downloads.manifest[second.id]?.pins, [queue])
        XCTAssertEqual(restored.downloads.localURL(for: second), file)
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 2)
    }

    func testAdvancingQueueKeepsCurrentAudioDuringStrictPlayback() async throws {
        let services = offlineServices()
        let app = await open(services)
        app.enqueue(first, next: false)
        await app.prepareTrip(queue, episodes: [first])
        app.setOffline(true)
        app.playNext()
        try await waitForPlayback(app.player)
        await app.checkpoint()
        XCTAssertEqual(app.library.queue.episodeIDs, [])
        XCTAssertEqual(app.player.episode?.id, first.id)
        XCTAssertNotNil(app.downloads.localURL(for: first))
        XCTAssertNil(services.fixtures?.dispatched[.playerItem])
        app.player.clear()
    }
}
#endif
