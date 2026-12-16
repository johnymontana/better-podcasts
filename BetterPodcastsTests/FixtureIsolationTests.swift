#if DEBUG
import AVFoundation
import XCTest
@testable import BetterPodcasts

@MainActor
final class FixtureIsolationTests: XCTestCase {
    private func testServices(mode: String = "fixtures") -> AppServices {
        let services = AppServices(environment: ["BP_TEST_MODE": mode, "BP_TEST_LIBRARY": UUID().uuidString])
        addTeardownBlock {
            if let root = services.databaseURL?.deletingLastPathComponent() {
                try? FileManager.default.removeItem(at: root)
            }
            services.preferences.removePersistentDomain(forName: services.sessionID)
        }
        return services
    }

    private func catalog() throws -> [Podcast] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "FixtureCatalog", withExtension: "json"))
        return try JSONDecoder().decode([Podcast].self, from: Data(contentsOf: url))
    }

    func testLaunchFixturesAreRestrictedToIsolatedBaselines() {
        var environment = ["BP_TEST_RETURNING_LISTENER": "legacy", "BP_TEST_TRIP_QUEUE": "3"]
        for mode in ["fixtures", "live"] {
            environment["BP_TEST_MODE"] = mode
            let services = AppServices(environment: environment)
            XCTAssertNil(services.returningListener)
            XCTAssertTrue(services.tripQueue.isEmpty)
        }
        environment["BP_TEST_MODE"] = "baseline"
        let baseline = AppServices(environment: environment)
        XCTAssertEqual(baseline.returningListener, .legacy)
        XCTAssertEqual(baseline.tripQueue.count, 3)
        environment["BP_TEST_TRIP_QUEUE"] = "21"
        XCTAssertTrue(AppServices(environment: environment).tripQueue.isEmpty)
    }

    func testUnitHostAndLibraryIdentities() throws {
        let host = AppServices.current
        XCTAssertNotNil(host.databaseURL)
        XCTAssertEqual(host.catalogName, "FixtureCatalog")
        XCTAssertEqual(try XCTUnwrap(host.fixtures).blocked, [:])

        let first = testServices()
        let second = testServices()
        let live = testServices(mode: "live")
        XCTAssertNil(live.fixtures)
        XCTAssertEqual(live.catalogName, "Catalog")
        let all = [first, second, live, host]
        XCTAssertTrue(all.allSatisfy { $0.localModel is FixtureModel })
        XCTAssertEqual(Set(all.compactMap(\.databaseURL)).count, all.count)
        XCTAssertEqual(Set(all.map(\.downloadsDirectory)).count, all.count)
        XCTAssertEqual(Set(all.map(\.artworkDirectory)).count, all.count)
        XCTAssertEqual(Set(all.map(\.pinnedArtworkDirectory)).count, all.count)
        XCTAssertEqual(Set(all.map(\.sessionID)).count, all.count)
        first.preferences.set(true, forKey: "fixtureMarker")
        let id = try XCTUnwrap(first.databaseURL?.deletingLastPathComponent().lastPathComponent)
        let relaunch = AppServices(environment: ["BP_TEST_LIBRARY": id])
        XCTAssertEqual(first.databaseURL, relaunch.databaseURL)
        XCTAssertEqual(first.sessionID, relaunch.sessionID)
        XCTAssertTrue(relaunch.preferences.bool(forKey: "fixtureMarker"))
        XCTAssertFalse(second.preferences.bool(forKey: "fixtureMarker"))
        XCTAssertFalse(live.preferences.bool(forKey: "fixtureMarker"))
    }

    func testBaselineFeedsStayIsolated() async throws {
        let services = testServices(mode: "baseline")
        let fixtures = try XCTUnwrap(services.fixtures)
        let shows = try BaselineFixture.shows()
        XCTAssertEqual(Set(shows.map(\.feed)).count, 324)
        XCTAssertEqual(Set(shows.map(\.id)).count, 324)
        let standIns = shows.filter { $0.id.hasPrefix("baseline-only-") }
        XCTAssertEqual(standIns.count, 6)
        XCTAssertTrue(shows.allSatisfy { $0.feed.host == "fixtures.invalid" && $0.artwork.host == "fixtures.invalid" })
        let show = try XCTUnwrap(shows.first { $0.id != "1050462261" })
        let results = try await FeedClient(fixtures: fixtures).episodes(for: show)
        XCTAssertEqual(results.map(\.showID), [show.id])
        XCTAssertEqual(fixtures.blocked, [:])
        let spy = FixtureServices(isBaseline: true) { _ in }
        do {
            _ = try await spy.feed(from: URL(string: "https://fixtures.invalid/unknown.xml")!, response: .normal)
            XCTFail("Unexpected feed accepted")
        } catch FixtureServices.Service.feed {}
        XCTAssertEqual(spy.blocked, [.feed: 1])
    }

    func testLocalFeedsArtworkTransferAndPlayerItem() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let shows = try catalog()
        let client = FeedClient(fixtures: fixtures)
        let episodes = try await client.episodes(for: shows[0])
        XCTAssertEqual(episodes.map(\.title), ["Morning ferry"])
        let atom = try await client.episodes(for: shows[1])
        XCTAssertEqual(atom.map(\.title), ["Crossing the bay"])
        let cover = await ArtworkCache(services: services).image(for: shows[0])
        XCTAssertNotNil(cover)
        let episode = try XCTUnwrap(episodes.first)
        let file: URL
        let catalogData = try JSONEncoder().encode(shows)
        do {
            let (_, downloads) = try await openDownloads(services, catalog: catalogData)
            downloads.setTransfersAllowed(true)
            downloads.onError = { XCTFail($0) }
            downloads.start(episode)
            await downloads.waitForIdle()
            file = try XCTUnwrap(downloads.localURL(for: episode))
            XCTAssertEqual(file.deletingLastPathComponent(), services.downloadsDirectory)
        }
        let (_, downloads) = try await openDownloads(services, catalog: catalogData)
        XCTAssertEqual(downloads.localURL(for: episode), file)
        let (_, independent) = try await openDownloads(testServices(), catalog: catalogData)
        XCTAssertNil(independent.localURL(for: episode))

        let player = AVPlayer()
        let playback = Playback(player: player, services: services)
        defer { playback.pause() }
        playback.start(episode, show: shows[0], localURL: file, from: 0)
        XCTAssertTrue(player.isMuted)
        XCTAssertEqual((player.currentItem?.asset as? AVURLAsset)?.url.standardizedFileURL, file.standardizedFileURL)
        XCTAssertEqual(fixtures.blocked, [:])
    }

    func testMalformedOfflineSlowAndCancelledFeeds() async throws {
        let fixtures = try XCTUnwrap(testServices().fixtures)
        let show = try XCTUnwrap(catalog().first)
        do {
            _ = try await FeedClient(fixtures: fixtures, response: .malformed).episodes(for: show)
            XCTFail("Malformed XML parsed")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The publisher's podcast feed couldn’t be read.")
        }
        do {
            _ = try await FeedClient(fixtures: fixtures, response: .offline).episodes(for: show)
            XCTFail("Offline request succeeded")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        let start = ContinuousClock.now
        _ = try await FeedClient(fixtures: fixtures, response: .slow(.milliseconds(50))).episodes(for: show)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(50))
        let task = Task {
            try await FeedClient(fixtures: fixtures, response: .slow(.seconds(10))).episodes(for: show)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled feed completed")
        } catch is CancellationError {}
        XCTAssertEqual(fixtures.blocked, [:])
    }

    func testTripPreviewAndCachedArtworkNeverDispatchBeforeExplicitDownloads() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let app = AppModel(services: services)
        await app.load()
        let show = try XCTUnwrap(app.shows["1050462261"])
        let items = FixtureServices.tripEpisodes(count: 20, showID: show.id)
        for episode in items { app.enqueue(episode, next: false) }
        let cover = await app.artwork.cachedCover(show)
        XCTAssertNil(cover)
        XCTAssertEqual(app.tripSummary(items).missing, items)
        XCTAssertEqual(fixtures.dispatched, [:])
        XCTAssertTrue(fixtures.transfers.isEmpty)
        XCTAssertTrue(app.downloads.manifest.isEmpty)
        XCTAssertNil(app.pendingStart)
        XCTAssertTrue(app.policy.allowsNetwork)

        for (index, episode) in items.enumerated() {
            app.download(episode)
            await app.downloads.waitForIdle()
            let summary = app.tripSummary(items)
            XCTAssertEqual(summary.ready, Array(items.prefix(index + 1)))
            XCTAssertEqual(summary.missing, Array(items.dropFirst(index + 1)))
            XCTAssertEqual(fixtures.dispatched[.backgroundTransfer], index + 1)
        }
        await app.checkpoint()
    }

    func testListingRecoveryRequiresCurrentConfirmationAtDispatch() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let app = AppModel(services: services)
        await app.load()
        let seed = try await EpisodeRepository.Seed.bundled(services: services)
        let episode = try XCTUnwrap(seed?.episodes.first)
        app.setOffline(true)
        app.download(episode)
        app.confirmDownload(episode) // Still stopping.
        try await waitUntilOffline(app)
        app.dismissPlaybackFailure()
        app.confirmDownload(episode) // Dismissed.
        await app.downloads.waitForIdle()
        XCTAssertEqual(app.policy.state, .offline)
        XCTAssertTrue(app.downloads.manifest.isEmpty)
        XCTAssertEqual(fixtures.dispatched, [:])

        app.download(episode)
        app.confirmDownload(episode)
        app.setOffline(true) // Permission withdrawn before the transfer can run.
        try await waitUntilOffline(app)
        XCTAssertEqual(fixtures.dispatched, [:])
        XCTAssertNil(app.downloads.localURL(for: episode))
        XCTAssertTrue(app.library.history.isEmpty)
        XCTAssertTrue(app.library.queue.episodeIDs.isEmpty)
    }

    func testQueuedRecoveryVerifiesOnlyRequestedFileBeforeExplicitPlay() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let app = AppModel(services: services)
        await app.load()
        let items = try await preparePlayback(app)
        let episode = items[1]
        app.downloads.remove(episode)
        await app.downloads.waitForIdle()
        let prior = app.library
        let transfers = fixtures.dispatched[.backgroundTransfer, default: 0]
        app.download(episode)
        app.confirmDownload(items[2])
        XCTAssertEqual(app.policy.state, .offline)
        XCTAssertEqual(app.missingDownload, episode)
        app.confirmDownload(episode)
        app.confirmDownload(episode)
        await app.checkpoint()
        XCTAssertNotNil(app.downloads.verifiedMedia(for: episode))
        XCTAssertEqual(fixtures.dispatched[.backgroundTransfer], transfers + 1)
        XCTAssertNil(fixtures.dispatched[.playerItem])
        XCTAssertNil(app.pendingStart)
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(app.player.position, 9)
        XCTAssertEqual(app.player.episode, items[0])
        XCTAssertEqual(app.library.queue, prior.queue)
        XCTAssertEqual(app.library.history, prior.history)

        app.toggle(episode, localOnly: true)
        XCTAssertEqual(app.library.queue, prior.queue)
        XCTAssertEqual(app.library.history, prior.history)
        try await waitForPlayback(app.player)
        app.player.pause()
        XCTAssertEqual(app.library.queue.episodeIDs, [items[2].id])
        XCTAssertEqual(app.library.history, [episode, items[0]])
        XCTAssertNil(fixtures.dispatched[.playerItem])
    }

    func testFlightGuardRejectsFixtureRequest() throws {
        // Let this one denial return instead of terminating the app under test.
        let spy = FixtureServices(forbidRequests: true) { _ in }
        let url = URL(string: "https://fixtures.invalid/clip.m4a")!
        XCTAssertThrowsError(try spy.audio(from: url, for: .backgroundTransfer)) {
            XCTAssertEqual($0 as? FixtureServices.Service, .backgroundTransfer)
        }
        XCTAssertEqual(spy.blocked, [.backgroundTransfer: 1])
    }

    func testEveryOutboundPathIsBlockedBeforeDispatch() async throws {
        var services = testServices()
        let spy = FixtureServices { _ in }
        services.fixtures = spy
        let url = URL(string: "https://forbidden.invalid/never-send")!
        let show = Podcast(id: "blocked", title: "", author: "", artwork: url, feed: url,
                           category: "", commentID: 50876124)
        let episode = Episode(id: "blocked", showID: show.id, title: "", summary: "",
                              audioURL: url, published: nil, duration: 0)
        do {
            _ = try await FeedClient(fixtures: spy).episodes(for: show)
            XCTFail("Unexpected feed")
        } catch let service as FixtureServices.Service {
            XCTAssertEqual(service, .feed)
        }
        XCTAssertThrowsError(try spy.transcript(from: url)) { error in
            XCTAssertEqual(error as? FixtureServices.Service, .transcript)
        }
        let image = await ArtworkCache(services: services).image(for: show)
        XCTAssertNil(image)
        let (_, transfers) = try await openDownloads(services, catalog: JSONEncoder().encode([show]))
        transfers.setTransfersAllowed(true)
        var errorMessage: String?
        transfers.onError = { errorMessage = $0 }
        transfers.start(episode)
        await transfers.waitForIdle()
        XCTAssertEqual(errorMessage, FixtureServices.Service.backgroundTransfer.localizedDescription)
        XCTAssertNil(transfers.progress(for: episode))
        XCTAssertNil(transfers.localURL(for: episode))

        let avPlayer = AVPlayer()
        let playback = Playback(player: avPlayer, services: services)
        playback.onError = { errorMessage = $0 }
        playback.start(episode, show: show, localURL: nil, from: 0)
        XCTAssertEqual(errorMessage, FixtureServices.Service.playerItem.localizedDescription)
        XCTAssertNil(avPlayer.currentItem)
        XCTAssertFalse(playback.isPlaying)
        spy.openURL(url) { accepted in XCTAssertFalse(accepted) }
        XCTAssertEqual(spy.blocked, Dictionary(uniqueKeysWithValues: FixtureServices.Service.allCases.map { ($0, 1) }))
    }
}
#endif
