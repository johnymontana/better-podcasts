#if DEBUG
import AVFoundation
import SwiftUI
import XCTest
@testable import BetterPodcasts

@MainActor
extension XCTestCase {
    func offlineServices(download: String = "normal") -> AppServices {
        let services = AppServices(environment: ["BP_TEST_LIBRARY": UUID().uuidString,
                                                 "BP_TEST_DOWNLOAD": download])
        addTeardownBlock {
            if let url = services.databaseURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            services.preferences.removePersistentDomain(forName: services.sessionID)
        }
        return services
    }

    @discardableResult
    func waitUntil(_ message: String = "Timed out waiting for test condition",
                   file: StaticString = #filePath, line: UInt = #line,
                   _ condition: @MainActor () async -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while await !condition() {
            guard .now < deadline else {
                XCTFail(message, file: file, line: line)
                return false
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    func waitUntilOffline(_ app: AppModel) async throws {
        try await waitUntil { app.policy.state != .stopping }
        XCTAssertEqual(app.policy.state, .offline)
    }
}

@MainActor
final class OfflinePolicyTests: XCTestCase {
    private func interrupt(_ type: AVAudioSession.InterruptionType) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), userInfo: [
                AVAudioSessionInterruptionTypeKey: type.rawValue,
                AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue
            ])
    }

    private func prepare(_ services: AppServices, episode: Episode) async throws -> Library {
        let url = try XCTUnwrap(Bundle.main.url(forResource: services.catalogName, withExtension: "json"))
        let (store, _) = try await openDownloads(services, catalog: Data(contentsOf: url))
        var state = Library()
        state.remember(episode)
        state.records[episode.id]?.position = 12.5
        state.currentID = episode.id
        state.queue.episodeIDs = [episode.id]
        try await store.save(state, replacing: Library())
        try await store.saveDownload(DownloadManifest(state: .pending, taskID: 7), for: episode)
        try await store.checkpoint()
        services.policy.setOffline(true)
        return state
    }

    func testColdLaunchWithPausedRemoteAndStaleRunningTask() async throws {
        let first = offlineServices()
        let seed = try await EpisodeRepository.Seed.bundled(services: first)
        let episode = try XCTUnwrap(seed?.episodes.first)
        let prior = try await prepare(first, episode: episode)
        let id = try XCTUnwrap(first.databaseURL?.deletingLastPathComponent().lastPathComponent)
        var restored = AppServices(environment: ["BP_TEST_LIBRARY": id])
        let spy = FixtureServices { _ in XCTFail("Attempted a handoff") }
        restored.fixtures = spy
        let task = FixtureTransfer(id: 7)
        task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
        task.state = .running
        spy.transfers = [task]

        XCTAssertFalse(restored.policy.allowsNetwork)
        let app = AppModel(services: restored)
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertEqual(app.policy.state, .offline)
        XCTAssertEqual(app.player.episode?.id, episode.id)
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(task.state, .suspended)
        let show = try XCTUnwrap(app.catalog.first)
        app.player.play() // Same entry point as MPRemoteCommandCenter.playCommand.
        interrupt(.ended)
        app.playNext()
        app.playList(prior.queue)
        XCTAssertEqual(app.missingDownload?.id, episode.id)
        app.authorizedLinks(using: spy.openURL)(Podcast.discussionURL(show.commentID))
        XCTAssertTrue(app.error?.contains("Offline mode") == true)
        let image = await ArtworkCache(services: restored).image(for: show)
        XCTAssertNil(image)
        do {
            _ = try await app.refresh(show, manual: true)
            XCTFail("Remote fetch permitted")
        } catch is CancellationError {}
        let status = try await app.episodes?.feedStatus(show)
        XCTAssertNil(status?.retry)

        // A delayed finish-events reconciliation cannot grant itself permission.
        app.downloads.setTransfersAllowed(true)
        try await app.downloads.reconcile(tasks: [task])
        app.downloads.progress(episode, taskID: 7, written: 10, expected: 100)
        await app.checkpoint()
        XCTAssertEqual(app.downloads.progress(for: episode), 0.1)
        XCTAssertEqual(task.resumes, 0)
        XCTAssertEqual(spy.dispatched, [:])
        XCTAssertEqual(app.library.queue, prior.queue)
        XCTAssertEqual(app.player.position, 12.5)
        XCTAssertEqual(app.library.records[episode.id]?.position, 12.5)
        XCTAssertFalse(app.player.isPlaying)
    }

    func testTransitionWaitsForLateFeedWithoutChangingPublisherStatus() async throws {
        let services = offlineServices()
        let app = AppModel(services: services)
        await app.load()
        let repository = try XCTUnwrap(app.episodes)
        let show = try XCTUnwrap(app.catalog.first)
        let gate = Gate()
        let client = FeedClient(policy: app.policy, transport: { _ in
            await gate.hold()
            throw URLError(.cancelled)
        })
        let feeds = FeedRefresh(client: client)
        let refresh = Task { try await feeds.refresh(show, in: repository, manual: true) }
        guard try await waitUntil("Fixture request never started", { await gate.started }) else {
            refresh.cancel()
            return
        }
        let handoff = app.authorizedLinks(using: try XCTUnwrap(services.fixtures).openURL)
        app.setOffline(true)
        handoff(Podcast.discussionURL(show.commentID))
        await app.downloads.waitForIdle()
        XCTAssertEqual(app.policy.state, .stopping)
        XCTAssertFalse(app.policy.allowsNetwork)
        app.setOffline(false)
        XCTAssertFalse(app.policy.allowsNetwork)
        await gate.release()
        do {
            _ = try await refresh.value
            XCTFail("Late response escaped cancellation")
        } catch is CancellationError {}
        try await waitUntilOffline(app)
        let status = try await repository.feedStatus(show)
        XCTAssertNil(status.generation)
        XCTAssertNil(status.retry)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    private actor Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        var started: Bool { continuation != nil }
        func hold() async { await withCheckedContinuation { continuation = $0 } }
        func release() { continuation?.resume() }
    }

    func testOnlyEligibleTransfersResumeAndCanceledCallbacksStayCanceled() async throws {
        let services = offlineServices(download: "hanging")
        let app = AppModel(services: services)
        await app.load()
        let fixtures = try XCTUnwrap(services.fixtures)
        let first = try XCTUnwrap(app.catalog.first)
        let second = try XCTUnwrap(app.catalog.last)
        let client = FeedClient(policy: app.policy, fixtures: fixtures)
        let episodes = try await client.episodes(for: first) + client.episodes(for: second)
        for episode in episodes { app.download(episode) }
        await app.downloads.waitForIdle()
        let active = fixtures.transfers
        guard active.count == 2 else { return XCTFail("Expected two active transfers") }
        XCTAssertEqual(active.map(\.resumes), [1, 1])
        app.setOffline(true)
        try await waitUntilOffline(app)
        XCTAssertEqual(active.map(\.state), [.suspended, .suspended])
        app.downloads.start(Episode(id: "blocked", showID: first.id, title: "", summary: "",
                                    audioURL: episodes[0].audioURL, published: nil, duration: 0))
        await app.downloads.waitForIdle()
        XCTAssertEqual(fixtures.transfers.count, 2)
        app.downloads.cancel(episodes[0])
        app.setOffline(false)
        app.downloads.received(episodes[0], taskID: 1, result: .failure(URLError(.cancelled)))
        await app.downloads.waitForIdle()
        XCTAssertEqual(active.map(\.resumes), [1, 2])
        XCTAssertEqual(active.map(\.state), [.completed, .running])
        XCTAssertNil(app.downloads.progress(for: episodes[0]))
        XCTAssertEqual(app.downloads.progress(for: episodes[1]), 0)
        XCTAssertEqual(fixtures.transfers.count, 2)
    }

    func testInterruptedStreamStopsAndVerifiedPlaybackContinues() async throws {
        let services = offlineServices()
        let app = AppModel(services: services)
        await app.load()
        let seed = try await EpisodeRepository.Seed.bundled(services: services)
        let episode = try XCTUnwrap(seed?.episodes.first)
        let fixtures = try XCTUnwrap(services.fixtures)
        XCTAssertTrue(app.play(episode))
        try await waitForPlayback(app.player)
        app.player.seek(to: 7)
        interrupt(.began)
        XCTAssertFalse(app.player.isPlaying)
        let starts = fixtures.dispatched
        XCTAssertEqual(starts[.playerItem], 1)
        app.setOffline(true)
        try await waitUntilOffline(app)
        interrupt(.ended)
        app.player.play()
        XCTAssertEqual(fixtures.dispatched, starts)
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(app.player.position, 7)
        app.setOffline(false)
        XCTAssertFalse(app.player.isPlaying)
        app.download(episode)
        await app.downloads.waitForIdle()
        XCTAssertNotNil(app.downloads.localURL(for: episode))
        app.player.play()
        try await waitForPlayback(app.player)
        XCTAssertTrue(app.player.isPlaying)
        app.setOffline(true)
        try await waitUntilOffline(app)
        XCTAssertTrue(app.player.isPlaying)
        app.player.pause()
        let url = try XCTUnwrap(app.downloads.localURL(for: episode))
        try FileManager.default.removeItem(at: url)
        app.missingDownload = nil
        app.player.play()
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(app.missingDownload?.id, episode.id)
        XCTAssertEqual(fixtures.dispatched[.playerItem], 1)
        app.player.clear()
    }
}
#endif
