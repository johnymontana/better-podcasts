#if DEBUG
import AVFoundation
import os
import XCTest
@testable import RelatedPodcasts

@MainActor
final class LaunchBaselineTests: XCTestCase {
    func testEmptyOffline() async throws {
        let url = try temporaryStore()
        let data = try BaselineFixture.catalog()
        for phase in ["empty_open", "empty_reopen"] {
            let start = DispatchTime.now()
            let store = try await LibraryStore.open(at: url)
            let (catalog, state) = try await store.load(catalog: data)
            recordBaseline(phase, since: start)
            XCTAssertEqual(catalog.count, 324)
            XCTAssertEqual(state, Library())
            let page = try await EpisodeRepository(store: store).discover()
            XCTAssertTrue(page.episodes.isEmpty)
            try await store.checkpoint()
        }
    }

    func testUpgradeOffline() async throws {
        let url = try temporaryStore()
        let legacy = try await LegacyLibraryFixture.write(to: url)
        let data = try BaselineFixture.catalog()
        let seed = try BaselineFixture.seed()
        var expected = legacy.library
        expected.retainedShows = [legacy.show]
        for phase in ["upgrade_open", "upgrade_reopen"] {
            let start = DispatchTime.now()
            let store = try await LibraryStore.open(at: url)
            let (catalog, state) = try await store.load(catalog: data)
            recordBaseline(phase, since: start)
            XCTAssertEqual(catalog.count, 324)
            XCTAssertEqual(state, expected)
            let repository = EpisodeRepository(store: store)
            if phase == "upgrade_open" { try await repository.importSeed(seed) }
            let page = try await repository.discover()
            XCTAssertEqual(page.episodes.count, 30)
            let show = try await repository.page(showID: "1050462261")
            XCTAssertEqual(show.episodes.count, 3)
            try await store.checkpoint()
        }
    }

    func testFullImportAndRefreshDuringPlayback() async throws {
        let url = try temporaryStore()
        let services = AppServices(environment: ["BP_TEST_MODE": "baseline"])
        let data = try BaselineFixture.catalog()
        let bundled = try await EpisodeRepository.Seed.bundled(services: services)
        let seed = try XCTUnwrap(bundled)
        XCTAssertEqual(seed.episodes.count, 972)
        XCTAssertEqual(try BaselineFixture.seed().revision, seed.revision)
        let clip = try XCTUnwrap(seed.episodes.first { $0.showID == "1050462261" })
        var expected = Library()
        expected.remember(clip)
        expected.records[clip.id]?.saved = true
        expected.queue.episodeIDs = [clip.id]
        do {
            let store = try await LibraryStore.open(at: url)
            let (catalog, empty) = try await store.load(catalog: data)
            let show = try XCTUnwrap(catalog.first { $0.id == clip.showID })
            let repository = EpisodeRepository(store: store)
            try await store.save(expected, replacing: empty)

            let player = AVPlayer()
            let playback = Playback(player: player, services: services)
            defer { playback.pause() }
            playback.start(clip, show: show, localURL: nil, from: 0)
            try await waitForPlayback(playback)
            // Warm up the same media clock we measure below. The UI position
            // updates on a separate periodic callback that can arrive late.
            let item = try XCTUnwrap(player.currentItem)
            let deadline = ContinuousClock.now + .seconds(10)
            while playback.isPlaying, ContinuousClock.now < deadline {
                if player.timeControlStatus == .playing, item.currentTime().seconds >= 0.4 { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard playback.isPlaying, player.timeControlStatus == .playing,
                  item.currentTime().seconds >= 0.4 else {
                return XCTFail("The fixture playback clock did not advance before import")
            }
            let sample = try await measurePlayback(player) { start in
                try await repository.importSeed(seed)
                recordBaseline("full_import", since: start)
                let refresh = DispatchTime.now()
                let update = try await FeedRefresh(client: FeedClient(fixtures: services.fixtures))
                    .refresh(show, in: repository)
                recordBaseline("full_refresh", since: refresh)
                XCTAssertNotNil(update.revision)
            }
            recordBaseline("playback_window", value: sample.windowMS)
            recordBaseline("playback_lag", value: sample.lagMS)
            recordBaseline("stall_count", value: sample.stalls)
            XCTAssertEqual(services.fixtures?.blocked, [:])

            let (_, prior) = try await store.load(catalog: data)
            XCTAssertEqual(prior, expected)
            expected.records[clip.id]?.position = player.currentTime().seconds
            try await store.save(expected, replacing: prior)
            let checkpoint = DispatchTime.now()
            try await store.checkpoint()
            recordBaseline("full_checkpoint", since: checkpoint)
        }
        let start = DispatchTime.now()
        let reopened = try await LibraryStore.open(at: url)
        let (shows, state) = try await reopened.load(catalog: data)
        recordBaseline("full_reopen", since: start)
        XCTAssertEqual(shows.count, 324)
        XCTAssertEqual(state, expected)
        let repository = EpisodeRepository(store: reopened)
        let page = try await repository.discover()
        XCTAssertEqual(page.episodes.count, 30)
        let show = try await repository.page(showID: clip.showID)
        XCTAssertEqual(show.episodes.count, 4)
        XCTAssertEqual(show.episodes.first?.title, "Morning ferry")
        let rows = try await reopened.db.read("MATCH (:Podcast)-[:PUBLISHED]->(e:Episode) RETURN count(e) AS n")
        XCTAssertEqual(try rows.first?.get("n", as: Int.self), 973)
    }
}

struct PlaybackSample: Encodable {
    let windowMS, lagMS, stalls: Int
}

extension XCTestCase {
    @MainActor
    func measurePlayback(_ player: AVPlayer, during work: (DispatchTime) async throws -> Void) async throws -> PlaybackSample {
        let item = try XCTUnwrap(player.currentItem)
        let stalls = OSAllocatedUnfairLock(initialState: 0)
        let observer = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification, object: item, queue: nil
        ) { _ in stalls.withLock { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        let position = item.currentTime().seconds
        let start = DispatchTime.now()
        try await work(start)
        let elapsed = Int(milliseconds(start))
        let seconds = item.currentTime().seconds - position
        let advance = try XCTUnwrap(seconds.isFinite ? seconds : nil, "Invalid playback clock")
        let lag = max(0, elapsed - Int(advance * 1000))
        let count = stalls.withLock { $0 }
        XCTAssertEqual(count, 0)
        XCTAssertGreaterThan(advance, 0)
        XCTAssertLessThan(lag, 500)
        XCTAssertEqual(player.timeControlStatus, .playing)
        return PlaybackSample(windowMS: elapsed, lagMS: lag, stalls: count)
    }
}
#endif
