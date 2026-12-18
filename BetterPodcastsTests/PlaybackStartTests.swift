#if DEBUG
import AVFoundation
import MediaPlayer
import XCTest
@testable import RelatedPodcasts

extension XCTestCase {
    @MainActor
    func preparePlayback(_ app: AppModel) async throws -> [Episode] {
        let show = try XCTUnwrap(app.catalog.first)
        let items = (1...6).map {
            Episode(id: Data("episode\($0)".utf8).sha256Hex, showID: show.id, title: "Episode \($0)",
                    summary: "", audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                    published: nil, duration: 30)
        }
        for item in items { app.download(item) }
        await app.downloads.waitForIdle()
        app.setOffline(true)
        try await waitUntilOffline(app)
        for item in items { XCTAssertNotNil(app.downloads.localURL(for: item)) }
        app.enqueue(items[1], next: false)
        app.enqueue(items[2], next: false)
        app.createPlaylist("Trip", episode: items[3])
        app.add(Array(items.suffix(2)), to: try XCTUnwrap(app.library.playlists.first?.id))
        app.play(items[0])
        try await waitForPlayback(app.player)
        app.player.seek(to: 9)
        app.player.pause()
        await app.checkpoint()
        return items
    }

    @MainActor
    func waitForPlayback(_ player: Playback, file: StaticString = #filePath, line: UInt = #line) async throws {
        // The first AVPlayer start can take longer than eight seconds on a
        // hosted simulator. Stop waiting immediately on completion or failure.
        let deadline = ContinuousClock.now + .seconds(20)
        while player.startingID != nil, .now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        XCTAssertNil(player.startingID, "Playback start did not resolve", file: file, line: line)
        XCTAssertTrue(player.isPlaying, file: file, line: line)
    }
}

@MainActor
final class PlaybackStartTests: XCTestCase {
    func testPauseBeforeReadyCannotRecordAStart() async throws {
        let services = offlineServices()
        let app = await open(services)
        let seed = try await EpisodeRepository.Seed.bundled(services: services)
        let episode = try XCTUnwrap(seed?.episodes.first)
        app.enqueue(episode, next: true)
        let prior = app.library
        app.playNext()
        app.player.seek(to: 7)
        app.player.pause()
        await app.checkpoint()
        XCTAssertEqual(app.library.queue, prior.queue)
        XCTAssertEqual(app.library.currentID, prior.currentID)
        XCTAssertEqual(app.library.history, prior.history)
    }

    private final class HeldSeekPlayer: AVPlayer {
        var seekCompletion: (@Sendable (Bool) -> Void)?

        nonisolated override func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime,
                                       completionHandler: @escaping @Sendable (Bool) -> Void) {
            MainActor.assumeIsolated { seekCompletion = completionHandler }
        }
    }

    func testReadyItemAndInitialClockCannotCommitBeforeResumeSeekCompletes() async throws {
        let services = offlineServices()
        let expected: Library
        do {
            let transport = HeldSeekPlayer()
            let app = await open(services, player: transport)
            let seed = try await EpisodeRepository.Seed.bundled(services: services)
            let episode = try XCTUnwrap(seed?.episodes.first)
            app.enqueue(episode, next: false)
            app.library.records[episode.id]?.position = 15
            expected = app.library
            app.playLatest(try XCTUnwrap(app.shows[episode.showID]))
            let deadline = ContinuousClock.now + .seconds(8)
            while transport.seekCompletion == nil, .now < deadline {
                try await Task.sleep(for: .milliseconds(15))
            }
            let seek = try XCTUnwrap(transport.seekCompletion)
            let request = try XCTUnwrap(app.pendingStart)
            XCTAssertEqual(transport.currentItem?.status, .readyToPlay)
            XCTAssertEqual(transport.rate, 0)
            XCTAssertFalse(app.player.isPlaying)
            app.player.seek(to: 0)
            await app.checkpoint()
            XCTAssertEqual(app.library, expected)
            seek(false)
            while app.pendingStart != nil, .now < deadline { try await Task.sleep(for: .milliseconds(15)) }
            XCTAssertEqual(app.failedStart?.id, request.id)
            seek(true)
            app.player.onStart?(request.id, .started)
            await app.checkpoint()
            XCTAssertNil(app.player.episode)
            XCTAssertEqual(app.library, expected)
        }
        let restored = await open(services)
        XCTAssertEqual(restored.library, expected)
        XCTAssertNil(restored.player.episode)
    }

    func testSwitchToOfflineCancelsStreamBeforeStartAndLatestCannotBypassPolicy() async throws {
        let services = offlineServices()
        let transport = AVPlayer()
        let app = await open(services, player: transport)
        let seed = try await EpisodeRepository.Seed.bundled(services: services)
        let episode = try XCTUnwrap(seed?.episodes.first)
        app.enqueue(episode, next: false)
        let prior = app.library
        app.playNext()
        let request = try XCTUnwrap(app.pendingStart)
        XCTAssertNotNil(transport.currentItem)
        app.setOffline(true)
        XCTAssertNil(transport.currentItem)
        XCTAssertNil(app.pendingStart)
        app.player.onStart?(request.id, .started)
        app.playLatest(try XCTUnwrap(app.shows[episode.showID]))
        let deadline = ContinuousClock.now + .seconds(5)
        while app.fetchingLatest != nil, .now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        XCTAssertEqual(app.missingDownload?.id, episode.id)
        XCTAssertEqual(services.fixtures?.dispatched[.playerItem], 1)
        await app.checkpoint()
        XCTAssertEqual(app.library, prior)
    }

    private func open(_ services: AppServices, player: AVPlayer = AVPlayer()) async -> AppModel {
        let app = AppModel(services: services, playback: Playback(player: player, services: services))
        await app.load()
        XCTAssertNil(app.startupError)
        return app
    }

    private func assertReopened(_ expected: Library, _ services: AppServices) async {
        let app = await open(services)
        XCTAssertEqual(app.library, expected)
        XCTAssertEqual(app.player.episode?.id, expected.currentID)
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertNil(app.pendingStart)
        if let id = expected.currentID { XCTAssertEqual(app.player.position, expected.records[id]?.position) }
        XCTAssertNil(services.fixtures?.dispatched[.playerItem])
    }

    func testMissingFilePreservesQueueAndRetryChecksAgainOnce() async throws {
        let services = offlineServices()
        let expected: Library
        do {
            let app = await open(services)
            let items = try await preparePlayback(app)
            let next = items[1]
            app.library.records[next.id]?.position = 6
            let file = try XCTUnwrap(app.downloads.localURL(for: next))
            try FileManager.default.removeItem(at: file)
            app.player.onNext?()
            XCTAssertEqual(app.failedStart?.episode.id, next.id)
            XCTAssertEqual(app.library.queue.episodeIDs, [next.id, items[2].id])
            XCTAssertEqual(app.player.position, 9)
            XCTAssertEqual(app.library.records[next.id]?.position, 6)
            XCTAssertEqual(app.library.history, [items[0]])
            await app.checkpoint()
            app.setOffline(false)
            app.download(next)
            await app.downloads.waitForIdle()
            app.setOffline(true)
            XCTAssertNotNil(app.downloads.localURL(for: next))
            app.retryPlayback()
            let request = try XCTUnwrap(app.pendingStart)
            app.retryPlayback()
            XCTAssertEqual(app.pendingStart?.id, request.id)
            try await waitForPlayback(app.player)
            XCTAssertGreaterThanOrEqual(app.player.position, 6)
            app.player.pause()
            XCTAssertEqual(app.library.queue.episodeIDs, [items[2].id])
            XCTAssertEqual(app.library.history, [next, items[0]])
            await app.checkpoint()
            expected = app.library
        }
        await assertReopened(expected, services)
    }

    func testFailedAndCancelledPlayAndShuffleLeavePreviousLibraryIntact() async throws {
        let services = offlineServices()
        let expected: Library
        do {
            let transport = AVPlayer()
            let app = await open(services, player: transport)
            let items = try await preparePlayback(app)
            expected = app.library
            let trip = try XCTUnwrap(expected.playlists.first)
            let deliver = try XCTUnwrap(app.player.onStart)
            for shuffle in [false, true] {
                for cancel in [false, true] {
                    app.playList(trip, shuffle: shuffle)
                    let request = try XCTUnwrap(app.pendingStart)
                    let candidate = try XCTUnwrap(transport.currentItem)
                    XCTAssertEqual(app.library, expected)
                    XCTAssertFalse(app.player.isPlaying)
                    app.player.seek(to: 0)
                    if cancel {
                        app.player.pause()
                        XCTAssertNil(app.failedStart)
                    } else {
                        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification,
                                                        object: candidate)
                        XCTAssertEqual(app.failedStart?.id, request.id)
                    }
                    XCTAssertNil(app.pendingStart)
                    deliver(request.id, .started)
                    deliver(request.id, .failed("Late"))
                    NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: candidate)
                    await app.checkpoint()
                    XCTAssertEqual(app.player.episode?.id, items[0].id)
                    XCTAssertEqual(app.player.position, 9)
                    XCTAssertFalse(app.player.isPlaying)
                    XCTAssertEqual(app.library, expected)
                }
            }
        }
        await assertReopened(expected, services)
    }

    func testRetryCommitsOnlyTheOriginalStagedOrder() async throws {
        let services = offlineServices()
        let expected: Library
        do {
            let transport = AVPlayer()
            let app = await open(services, player: transport)
            _ = try await preparePlayback(app)
            let trip = try XCTUnwrap(app.library.playlists.first)
            app.playList(trip, shuffle: true)
            let failed = try XCTUnwrap(app.pendingStart)
            let item = try XCTUnwrap(transport.currentItem)
            NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            let before = app.library
            app.retryPlayback()
            let retry = try XCTUnwrap(app.pendingStart)
            XCTAssertNotEqual(retry.id, failed.id)
            XCTAssertEqual(retry.episode, failed.episode)
            XCTAssertEqual(retry.remaining, failed.remaining)
            app.player.onStart?(failed.id, .started)
            app.player.onStart?(failed.id, .cancelled)
            XCTAssertEqual(app.library, before)
            try await waitForPlayback(app.player)
            XCTAssertEqual(app.library.queue.episodeIDs, failed.remaining)
            XCTAssertEqual(app.library.currentID, failed.episode.id)
            XCTAssertEqual(app.library.history.first, failed.episode)
            let committed = app.library
            app.player.onStart?(retry.id, .started)
            app.player.onStart?(retry.id, .failed("Duplicate"))
            XCTAssertNil(app.failedStart)
            XCTAssertEqual(app.library, committed)
            app.player.pause()
            await app.checkpoint()
            expected = app.library
        }
        await assertReopened(expected, services)
    }

    func testSkipStagesTheSuccessorUntilItPlays() async throws {
        let services = offlineServices()
        let transport = AVPlayer()
        let app = await open(services, player: transport)
        let items = try await preparePlayback(app)
        let prior = app.library
        app.player.onNext?()
        let failed = try XCTUnwrap(transport.currentItem)
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: failed)
        app.skipFailedPlayback()
        XCTAssertEqual(app.pendingStart?.episode, items[2])
        XCTAssertEqual(app.library, prior)
        try await waitForPlayback(app.player)
        app.player.pause()
        await app.checkpoint()
        XCTAssertTrue(app.library.queue.episodeIDs.isEmpty)
        XCTAssertEqual(app.library.history, [items[2], items[0]])
        XCTAssertNil(services.fixtures?.dispatched[.playerItem])
    }

    func testFinishAndRemoteNextConsumeOneItemAndRetainReorderedQueue() async throws {
        let services = offlineServices()
        let expected: Library
        do {
            let transport = AVPlayer()
            let app = await open(services, player: transport)
            let items = try await preparePlayback(app)
            app.replaceEpisodes(in: app.library.queue.id, with: [items[2].id, items[1].id])
            app.player.play()
            try await waitForPlayback(app.player)
            let finished = try XCTUnwrap(transport.currentItem)
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: finished)
            let pending = try XCTUnwrap(app.pendingStart)
            app.player.onNext?()
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: finished)
            XCTAssertEqual(app.pendingStart?.id, pending.id)
            try await waitForPlayback(app.player)
            XCTAssertEqual(app.library.records[items[0].id]?.finished, true)
            XCTAssertEqual(app.library.records[items[0].id]?.position, 0)
            XCTAssertEqual(app.library.queue.episodeIDs, [items[1].id])
            XCTAssertEqual(app.library.currentID, items[2].id)
            app.player.seek(to: 12)
            app.player.pause()
            await app.checkpoint()
            XCTAssertEqual(app.library.records[items[2].id]?.position, 12)
            expected = app.library
        }
        await assertReopened(expected, services)
    }

    func testRapidRequestsIgnoreLateResultsAndRestorePlayingItemAfterError() async throws {
        let services = offlineServices()
        let transport = AVPlayer()
        let app = await open(services, player: transport)
        let items = try await preparePlayback(app)
        app.player.play()
        try await waitForPlayback(app.player)
        let prior = try XCTUnwrap(transport.currentItem)
        let queue = app.library.queue
        app.play(items[1])
        let first = try XCTUnwrap(app.pendingStart)
        app.play(items[2])
        let second = try XCTUnwrap(app.pendingStart)
        app.player.onStart?(first.id, .started)
        app.player.onStart?(first.id, .failed("Late failure"))
        XCTAssertEqual(app.pendingStart?.id, second.id)
        let candidate = try XCTUnwrap(transport.currentItem)
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: candidate)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertTrue(transport.currentItem === prior)
        XCTAssertGreaterThanOrEqual(transport.currentTime().seconds, 9)
        XCTAssertTrue(app.player.isPlaying)
        XCTAssertEqual(app.player.episode, items[0])
        XCTAssertGreaterThanOrEqual(app.player.position, 9)
        XCTAssertEqual(app.library.queue, queue)
        XCTAssertEqual(app.library.history, [items[0]])
        app.player.pause()
        await app.checkpoint()
        XCTAssertNil(services.fixtures?.dispatched[.playerItem])
    }
}

@MainActor
final class PlayerControlTests: XCTestCase {
    func testUnknownDurationHasNoScrubOrSkip() async throws {
        let app = AppModel(services: offlineServices())
        await app.load()
        let show = try XCTUnwrap(app.catalog.first)
        let episode = Episode(id: "untimed", showID: show.id, title: "Untimed", summary: "",
                              audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!, published: nil, duration: 0)
        let player = app.player
        player.start(episode, show: show, localURL: nil, from: 8, autoplay: false)
        XCTAssertNil(player.seekSession)
        XCTAssertFalse(MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled)
        player.seek(to: 14)
        player.skip(-15)
        XCTAssertEqual(player.position, 8)
    }

    func testRapidSeeksAndRateSurviveCheckpointWithPausedMetadata() async throws {
        let services = offlineServices()
        let expected: Library
        do {
            let app = AppModel(services: services)
            await app.load()
            let episodes = try await preparePlayback(app)
            let player = app.player
            let first = try XCTUnwrap(player.seekSession)
            player.seek(to: 22, session: first)
            player.skip(-15)
            XCTAssertEqual(player.position, 7)
            player.skip(30)
            XCTAssertEqual(player.position, player.duration)
            player.seek(to: 12.5, session: first)
            player.setRate(1.5)
            XCTAssertEqual(player.position, 12.5)
            XCTAssertEqual(app.library.rate, 1.5)
            let info = try XCTUnwrap(MPNowPlayingInfoCenter.default().nowPlayingInfo)
            XCTAssertEqual(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 12.5)
            XCTAssertEqual(info[MPNowPlayingInfoPropertyDefaultPlaybackRate] as? Float, 1.5)
            XCTAssertEqual(info[MPNowPlayingInfoPropertyPlaybackRate] as? Float, 0)
            app.replaceEpisodes(in: app.library.queue.id, with: [episodes[2].id, episodes[1].id])
            await app.checkpoint()
            expected = app.library
            XCTAssertEqual(expected.records[episodes[0].id]?.position, 12.5)
        }
        let restored = AppModel(services: services)
        await restored.load()
        XCTAssertEqual(restored.library, expected)
        XCTAssertEqual(restored.player.rate, 1.5)
        XCTAssertNil(restored.player.seekSession)
        restored.player.seek(to: 0)
        XCTAssertEqual(restored.player.position, 12.5)
        XCTAssertFalse(restored.player.isPlaying)
        XCTAssertNil(restored.player.sleepUntil)
    }

    func testStaleDragDuringInterruptionResumeAndTrackChange() async throws {
        let services = offlineServices()
        let app = AppModel(services: services)
        await app.load()
        let episodes = try await preparePlayback(app)
        let player = app.player
        player.play()
        try await waitForPlayback(player)
        let initial = try XCTUnwrap(player.seekSession)
        interrupt(.began)
        XCTAssertFalse(player.isPlaying)
        interrupt(.ended)
        XCTAssertNil(player.seekSession)
        try await waitForPlayback(player)
        let resumed = try XCTUnwrap(player.seekSession)
        XCTAssertNotEqual(resumed, initial)
        player.seek(to: 25, session: initial)
        XCTAssertLessThan(player.position, 25)
        player.onNext?()
        try await waitForPlayback(player)
        player.pause()
        let current = player.position
        player.seek(to: 18, session: resumed)
        XCTAssertEqual(player.episode, episodes[1])
        XCTAssertEqual(player.position, current)
        await app.checkpoint()
        XCTAssertEqual(app.library.records[episodes[1].id]?.position, current)
    }

    @MainActor
    final class Clock {
        private var wake: CheckedContinuation<Void, Never>?
        private let expected: Duration

        init(expected: Duration = .seconds(300)) { self.expected = expected }

        func sleep(_ duration: Duration) async {
            XCTAssertEqual(duration, expected)
            await withCheckedContinuation { wake = $0 }
        }

        func nextAlarm() async throws -> CheckedContinuation<Void, Never> {
            let deadline = ContinuousClock.now + .seconds(2)
            while wake == nil, .now < deadline { await Task.yield() }
            defer { wake = nil }
            return try XCTUnwrap(wake)
        }
    }

    func testLateAndCurrentSleepCallbacksAfterReplacement() async throws {
        let services = offlineServices()
        let clock = Clock()
        let player = Playback(services: services, sleep: clock.sleep)
        let app = AppModel(services: services, playback: player)
        await app.load()
        let episodes = try await preparePlayback(app)
        player.setSleepTimer(minutes: 5)
        let stale = try await clock.nextAlarm()
        player.onNext?()
        try await waitForPlayback(player)
        player.setSleepTimer(minutes: 5)
        let active = try await clock.nextAlarm()
        stale.resume()
        await Task.yield()
        XCTAssertTrue(player.isPlaying)
        XCTAssertNotNil(player.sleepUntil)
        active.resume()
        let deadline = ContinuousClock.now + .seconds(2)
        while player.isPlaying, .now < deadline { await Task.yield() }
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.sleepUntil)
        XCTAssertEqual(player.episode, episodes[1])
        XCTAssertEqual(app.library.queue.episodeIDs, [episodes[2].id])
        await app.checkpoint()
    }

    func testPreparedPlaylistMissingFirstKeepsQueueUntilSkipStarts() async throws {
        let app = AppModel(services: offlineServices())
        await app.load()
        let episodes = try await preparePlayback(app)
        let trip = try XCTUnwrap(app.library.playlists.first)
        await app.prepareTrip(.playlist(trip.id), episodes: app.library.episodes(in: trip))
        let previous = app.library.queue
        try FileManager.default.removeItem(at: XCTUnwrap(app.downloads.localURL(for: episodes[3])))
        app.playList(trip)
        XCTAssertEqual(app.missingDownload, episodes[3])
        XCTAssertEqual(app.library.queue, previous)
        app.retryPlayback()
        XCTAssertTrue(app.canSkipFailure)
        XCTAssertEqual(app.library.queue, previous)
        app.skipFailedPlayback()
        XCTAssertEqual(app.library.queue, previous)
        try await waitForPlayback(app.player)
        app.player.pause()
        await app.checkpoint()
        XCTAssertEqual(app.library.currentID, episodes[4].id)
        XCTAssertEqual(app.library.queue.episodeIDs, [episodes[5].id])
    }

    func testRemoteNextRetiresOldTimerAndDuplicateFinishAdvancesOnlyOnce() async throws {
        let services = offlineServices()
        let transport = AVPlayer()
        let app = AppModel(services: services, playback: Playback(player: transport, services: services))
        await app.load()
        let episodes = try await preparePlayback(app)
        let player = app.player
        XCTAssertTrue(MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled)
        player.setSleepTimer(minutes: 15)
        let old = try XCTUnwrap(transport.currentItem)
        player.onNext?()
        player.onNext?()
        try await waitForPlayback(player)
        XCTAssertEqual(player.episode, episodes[1])
        XCTAssertNil(player.sleepUntil)
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: old)
        let playing = try XCTUnwrap(transport.currentItem)
        for _ in 0..<2 {
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: playing)
        }
        try await waitForPlayback(player)
        XCTAssertEqual(player.episode, episodes[2])
        XCTAssertEqual(app.library.records[episodes[1].id]?.finished, true)
        XCTAssertTrue(app.library.queue.episodeIDs.isEmpty)
        XCTAssertFalse(MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled)
        player.pause()
        await app.checkpoint()
    }
}
#endif
