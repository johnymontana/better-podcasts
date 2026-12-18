#if DEBUG
import AVFoundation
import XCTest
@testable import RelatedPodcasts

@MainActor
final class TripPreparationTests: TripTestCase {
    func testPreparationIsExclusivePerPinUntilCancellationDrains() async throws {
        let services = offlineServices()
        let capacity = HeldCapacity()
        let app = AppModel(services: services, capacity: { await capacity.check() })
        await app.load()
        capacity.armed = true
        app.enqueue(first, next: false)
        let start = app.tripDraft.preparation(for: .init(source: .playlist(app.library.queue), episodes: [first]), in: app)
        let operation = Task { await start() }
        defer { capacity.release() }
        guard try await waitUntil("Capacity check never started", { capacity.calls == 1 }) else { return }
        let original = try XCTUnwrap(app.library.trip(queue))
        XCTAssertTrue(app.isPreparingTrip(queue))
        XCTAssertNil(services.fixtures?.dispatched[.backgroundTransfer])
        await app.prepareTrip(queue, episodes: [first])
        XCTAssertEqual(app.library.trip(queue), original)
        XCTAssertEqual(capacity.calls, 1)

        let show = DownloadManifest.Pin.show(first.showID)
        await app.prepareTrip(show, episodes: [second], window: 1)
        XCTAssertFalse(app.isPreparingTrip(show))
        XCTAssertNotNil(app.downloads.localURL(for: second))
        XCTAssertTrue(app.isPreparingTrip(queue))
        app.cancelTrip(queue)
        await app.prepareTrip(queue, episodes: [first])
        XCTAssertEqual(capacity.calls, 2)
        XCTAssertEqual(app.library.trip(queue)?.skipped, [first.id])
        capacity.release()
        await operation.value
        XCTAssertFalse(app.isPreparingTrip(queue))
        XCTAssertNil(app.downloads.localURL(for: first))
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 1)

        app.tripDraft.choice = queue
        let retry = app.tripDraft.preparation(for: .init(source: .playlist(app.library.queue), episodes: [first]), in: app)
        await retry()
        XCTAssertFalse(app.isPreparingTrip(queue))
        XCTAssertEqual(app.library.trip(queue)?.skipped, [])
        XCTAssertNotNil(app.downloads.localURL(for: first))
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 2)
        await app.prepareTrip(queue, episodes: [second])
        XCTAssertFalse(app.isPreparingTrip(queue))
        XCTAssertEqual(capacity.calls, 3)
    }

    func testRemovingTheHeldQueueReleasesOnlyThatFixture() async throws {
        let held = offlineServices(download: "before-transfer")
        let other = offlineServices()
        let app = await open(held)
        app.enqueue(first, next: false)
        let operation = Task { await app.prepareTrip(queue, episodes: [first]) }
        defer { operation.cancel() }
        guard try await waitUntil("Queue never reached the hold", { held.fixtures?.heldQueue == true }) else { return }
        XCTAssertTrue(app.isPreparingTrip(queue))
        XCTAssertEqual(try XCTUnwrap(other.fixtures).variant.download, .normal)
        let independent = await open(other)
        await prepareTwoEpisodeQueue(independent)
        XCTAssertEqual(other.fixtures?.dispatched[.backgroundTransfer], 2)
        app.unpin(queue)
        guard try await waitUntil("Removed pin still held", { !app.isPreparingTrip(queue) }) else { return }
        await app.checkpoint()
        XCTAssertNil(app.library.trip(queue))
        XCTAssertNil(held.fixtures?.dispatched[.backgroundTransfer])
        await app.prepareTrip(queue, episodes: [first])
        XCTAssertEqual(held.fixtures?.dispatched[.backgroundTransfer], 1)
    }

    func testDownloadedQueueDoesNotHoldACompletedPreparation() async throws {
        let services = offlineServices(download: "before-transfer")
        let app = await open(services)
        app.enqueue(first, next: false)
        app.download(first)
        await app.downloads.waitForIdle()
        XCTAssertNotNil(app.downloads.localURL(for: first))
        let operation = Task { await app.prepareTrip(queue, episodes: [first]) }
        defer { operation.cancel() }
        try await waitUntil { app.library.trip(self.queue) != nil && !app.isPreparingTrip(self.queue) }
        XCTAssertFalse(try XCTUnwrap(services.fixtures).heldQueue)
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 1)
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
            app.downloads.progress(first.id, taskID: tasks[0].taskIdentifier, written: 30, expected: 100)
            app.renamePlaylist(id, to: "Drive home")
            app.replaceEpisodes(in: id, with: [second.id])
            await app.checkpoint()
            XCTAssertEqual(app.tripSummary([first]).remainingBytes, 70)
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [show, queue])
            await app.prepareTrip(show, episodes: [first], window: 1)
            XCTAssertEqual(app.downloads.manifest[second.id]?.pins, [.playlist(id)])
            app.tripDraft.choice = .playlist(id)
            app.deletePlaylist(id)
            XCTAssertNil(app.tripDraft.choice)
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

    private func prepareTwoEpisodeQueue(_ app: AppModel) async {
        app.enqueue(first, next: false)
        app.enqueue(second, next: false)
        await app.prepareTrip(queue, episodes: [first, second])
    }

    func testTripReadinessRequiresTheConfirmedSelectionAndEveryFile() async throws {
        let app = await open(offlineServices())
        let items = [first, second]
        func ready(_ selection: [Episode]) -> Bool {
            app.tripSummary(selection).isPrepared(for: app.library.trip(queue), previewing: false)
        }
        XCTAssertFalse(ready([]))
        app.download(first)
        await app.downloads.waitForIdle()
        XCTAssertFalse(ready([first])) // A manual download isn't a confirmed trip.
        XCTAssertFalse(ready(items))

        await prepareTwoEpisodeQueue(app)
        XCTAssertTrue(ready(items))
        XCTAssertFalse(ready([second, first]))
        XCTAssertFalse(ready([first]))
        let show = DownloadManifest.Pin.show(first.showID)
        await app.prepareTrip(show, episodes: items, window: 2)
        let summary = app.tripSummary(items)
        XCTAssertTrue(summary.isPrepared(for: app.library.trip(show), previewing: false))
        XCTAssertFalse(summary.isPrepared(for: app.library.trip(show), previewing: true))
        app.release(queue, for: first)
        XCTAssertFalse(ready(items)) // Still available through other pins.
        XCTAssertEqual(app.tripSummary(items).ready, items)
        try FileManager.default.removeItem(at: XCTUnwrap(app.downloads.localURL(for: second)))
        XCTAssertFalse(app.tripSummary(items).isPrepared(for: app.library.trip(show), previewing: false))
        await app.checkpoint()
    }

    func testOnlyVerifiedUnfinishedAudioContributesRemainingTime() async throws {
        let services = offlineServices()
        let file: URL
        do {
            let app = await open(services)
            XCTAssertTrue(app.tripSummary([]).ready.isEmpty)
            XCTAssertFalse(app.tripSummary([first]).allPlayed)
            app.download(first)
            await app.downloads.waitForIdle()
            let ready = app.tripSummary([first, second])
            XCTAssertEqual(ready.ready, [first])
            XCTAssertEqual(ready.seconds, first.duration)
            XCTAssertFalse(ready.allPlayed)
            app.markPlayed(first)
            XCTAssertTrue(app.tripSummary([first, second]).allPlayed)
            app.setOffline(true)
            try await waitUntilOffline(app)
            file = try XCTUnwrap(app.downloads.localURL(for: first))
            await app.checkpoint()
        }
        try FileManager.default.removeItem(at: file)
        let restored = await open(services)
        let missing = restored.tripSummary([first])
        XCTAssertTrue(missing.ready.isEmpty)
        XCTAssertEqual(missing.missing, [first])
        XCTAssertFalse(missing.allPlayed)
        XCTAssertEqual(missing.seconds, 0)
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 1)
    }

    func testPendingTransferDoesNotCountWhilePaused() async throws {
        let services = offlineServices(download: "hanging")
        let app = await open(services)
        app.download(first)
        await app.downloads.waitForIdle()
        app.setOffline(true)
        try await waitUntilOffline(app)
        XCTAssertEqual(services.fixtures?.transfers.first?.state, .suspended)
        let summary = app.tripSummary([first])
        XCTAssertTrue(summary.ready.isEmpty)
        XCTAssertEqual(summary.missing, [first])
        XCTAssertFalse(summary.allPlayed)
        XCTAssertEqual(summary.bytes, 0)
    }

    func testVerifiedCountsBytesTimeSpeedAndMissingFile() async throws {
        let app = await open(offlineServices())
        await prepareTwoEpisodeQueue(app)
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
        XCTAssertFalse(app.tripSummary(items).allPlayed)
        app.markPlayed(second)
        XCTAssertTrue(app.tripSummary(items).allPlayed)
        XCTAssertEqual(app.tripSummary(items).unknownDurations, 0)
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
            XCTAssertFalse(app.isPreparingTrip(queue))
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
        let missing = try await app.tripWindow(for: uncached, limit: 2).episodes
        XCTAssertTrue(missing.isEmpty)
        await app.prepareTrip(queue, episodes: items)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        app.setOffline(false)
        let shortcut = try await app.tripWindow(for: uncached, limit: 1, policy: .cachedOnly).episodes
        XCTAssertTrue(shortcut.isEmpty)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        let refreshed = try await app.tripWindow(for: uncached, limit: 1).episodes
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
            await prepareTwoEpisodeQueue(app)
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
            await prepareTwoEpisodeQueue(app)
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

    private func pausePreparedQueue(_ app: AppModel) async throws {
        await prepareTwoEpisodeQueue(app)
        app.setOffline(true)
        try await waitUntilOffline(app)
        app.playNext()
        try await waitForPlayback(app.player)
        app.player.seek(to: 9)
        app.player.pause()
        await app.checkpoint()
    }

    func testPreparingAgainKeepsCurrentUntilConfirmedAdvanceAcrossReopens() async throws {
        let services = offlineServices()
        let file: URL
        do {
            let app = await open(services)
            try await pausePreparedQueue(app)
            file = try XCTUnwrap(app.downloads.localURL(for: first))
            await app.prepareTrip(queue, episodes: [second])
            await app.checkpoint()
            XCTAssertEqual(app.library.trip(queue)?.episodeIDs, [second.id])
            XCTAssertEqual(app.downloads.localURL(for: first), file)
        }
        do {
            let player = AVPlayer()
            let app = await open(services, playback: Playback(player: player, services: services))
            await app.prepareTrip(queue, episodes: [second])
            let paused = app.library
            XCTAssertEqual(paused.currentID, first.id)
            XCTAssertEqual(paused.queue.episodeIDs, [second.id])
            XCTAssertEqual(paused.records[first.id]?.position, 9)
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [queue])
            XCTAssertEqual(app.downloads.localURL(for: first), file)

            app.playNext()
            XCTAssertEqual(app.pendingStart?.episode.id, second.id)
            app.player.cancelStart()
            XCTAssertNil(app.pendingStart)
            XCTAssertEqual(app.library, paused)
            app.playNext()
            NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification,
                                            object: try XCTUnwrap(player.currentItem))
            XCTAssertEqual(app.failedStart?.episode.id, second.id)
            await app.checkpoint()
            XCTAssertEqual(app.library, paused)
            XCTAssertEqual(app.player.position, 9)
            XCTAssertEqual(app.downloads.localURL(for: first), file)
        }
        do {
            let app = await open(services)
            XCTAssertEqual(app.library.queue.episodeIDs, [second.id])
            XCTAssertEqual(app.player.episode?.id, first.id)
            XCTAssertEqual(app.player.position, 9)
            XCTAssertEqual(app.downloads.localURL(for: first), file)
            app.playNext()
            try await waitForPlayback(app.player)
            app.player.pause()
            await app.checkpoint()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
        let app = await open(services)
        XCTAssertEqual(app.library.currentID, second.id)
        XCTAssertTrue(app.library.queue.episodeIDs.isEmpty)
        XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [])
        XCTAssertNotNil(app.downloads.localURL(for: second))
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 2)
        XCTAssertNil(services.fixtures?.dispatched[.playerItem])
    }

    func testFailedReleaseKeepsBookmarkAndExplicitReleaseStaysReleased() async throws {
        let services = offlineServices()
        let file: URL
        do {
            let app = await open(services)
            try await pausePreparedQueue(app)
            await app.prepareTrip(queue, episodes: [second])
            file = try XCTUnwrap(app.downloads.localURL(for: first))
            let paused = app.library
            let store = try XCTUnwrap(app.episodes?.store)
            try await store.db.write("CREATE CONSTRAINT fail_name FOR (l:Playlist) REQUIRE l.name IS UNIQUE")
            app.createPlaylist(app.library.queue.name)
            app.release(queue, for: first)
            await app.checkpoint()
            XCTAssertTrue(app.saveFailed)
            XCTAssertEqual(app.library, paused)
            XCTAssertEqual(app.downloads.localURL(for: first), file)
            try await store.db.write("DROP CONSTRAINT fail_name")
        }
        do {
            let app = await open(services)
            XCTAssertEqual(app.library.currentID, first.id)
            XCTAssertEqual(app.player.position, 9)
            XCTAssertEqual(app.library.queue.episodeIDs, [second.id])
            XCTAssertEqual(app.downloads.localURL(for: first), file)
            app.release(queue, for: first)
            await app.prepareTrip(queue, episodes: [second])
            await app.checkpoint()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
        let app = await open(services)
        XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [])
        XCTAssertEqual(app.downloads.manifest[second.id]?.pins, [queue])
    }

    func testSharedCurrentHonorsSkippedQueuePinAndKeepsIndependentPinsOnAdvance() async throws {
        for release in [false, true] {
            let services = offlineServices()
            let pin: DownloadManifest.Pin
            do {
                let app = await open(services)
                app.download(first)
                app.createPlaylist("Road", episode: first)
                pin = .playlist(try XCTUnwrap(app.library.playlists.first?.id))
                await app.prepareTrip(pin, episodes: [first])
                try await pausePreparedQueue(app)
                if release { app.release(queue, for: first) }
                await app.prepareTrip(queue, episodes: [second])
                await app.checkpoint()
            }
            let app = await open(services)
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, release ? [.manual, pin] : [.manual, pin, queue])
            XCTAssertNotNil(app.downloads.localURL(for: first))
            if release {
                // A fresh queue preparation cannot acquire an unrelated current file either.
                app.unpin(queue)
                await app.prepareTrip(queue, episodes: [second])
                XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [.manual, pin])
            }
            app.playNext()
            try await waitForPlayback(app.player)
            app.player.pause()
            await app.checkpoint()
            XCTAssertEqual(app.downloads.manifest[first.id]?.pins, [.manual, pin])
            XCTAssertNotNil(app.downloads.localURL(for: first))
        }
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
