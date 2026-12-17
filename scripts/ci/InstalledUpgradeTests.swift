// Appended only to the hosted tests in upgrade.sh's disposable source copies.
// The normal unit host uses a temporary UUID library. Exercise the installed
// app's default paths here, with requests intercepted by the fixture services.
@MainActor
final class InstalledUpgradeTests: XCTestCase {
    private let bundle = "com.johnymontana.BetterPodcasts"
    private let support = URL.applicationSupportDirectory

    private func open(seed: Bool) async throws -> AppModel {
        let environment = ProcessInfo.processInfo.environment
        guard let device = environment["SIMULATOR_UDID"], device == environment["BP_UPGRADE_DEVICE"] else {
            throw CocoaError(.fileWriteNoPermission)
        }
        XCTAssertEqual(Bundle.main.bundleIdentifier, bundle)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String],
                       [bundle + ".notes"])
        let host = try XCTUnwrap(AppServices.current.databaseURL)
        XCTAssertTrue(host.path.hasPrefix(URL.temporaryDirectory.path))
        XCTAssertNotNil(UUID(uuidString: host.deletingLastPathComponent().lastPathComponent))
        var services = AppServices(environment: [:])
        XCTAssertNil(services.databaseURL)
        XCTAssertTrue(services.preferences === UserDefaults.standard)
        XCTAssertEqual(services.sessionID, bundle + ".downloads")
        XCTAssertEqual(services.downloadsDirectory.path, support.appending(component: "Downloads").path)
        let store = support.appending(component: "BetterPodcasts.rl")
        guard FileManager.default.fileExists(atPath: store.path) != seed else {
            throw CocoaError(seed ? .fileWriteFileExists : .fileNoSuchFile)
        }
        services.fixtures = FixtureServices(variant: .init(environment: ["BP_TEST_MODE": "baseline"]),
                                             forbidRequests: !seed)
        services.reviewedDiscussion = true
        let player = AVPlayer()
        player.isMuted = true
        let app = AppModel(services: services, playback: Playback(player: player, services: services))
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertNil(app.snapshotError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.path))
        return app
    }

    private func check(_ app: AppModel) throws {
        let list = try XCTUnwrap(app.library.playlists.first)
        XCTAssertEqual(list.name, ProcessInfo.processInfo.environment["BP_UPGRADE_TRIP"])
        let ids = (1...6).map { Data("episode\($0)".utf8).sha256Hex }
        let current = try XCTUnwrap(app.library.records[ids[0]])
        XCTAssertEqual(app.library.following, [current.episode.showID])
        XCTAssertEqual(app.library.records[ids[1]]?.saved, true)
        XCTAssertEqual(app.library.queue.episodeIDs, [ids[2], ids[1]])
        XCTAssertEqual(app.library.currentID, ids[0])
        XCTAssertEqual(current.position, 9)
        XCTAssertEqual(app.player.episode?.id, ids[0])
        XCTAssertEqual(app.player.position, 9)
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(app.policy.state, .offline)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "offlineMode"))
        let pin = DownloadManifest.Pin.playlist(list.id)
        XCTAssertEqual(list.episodeIDs, [ids[3], ids[4], ids[5], ids[0]])
        XCTAssertEqual(app.library.trip(pin)?.episodeIDs, list.episodeIDs)
        XCTAssertEqual(app.downloads.manifest[ids[0]]?.pins, [pin])
        XCTAssertEqual(app.tripSummary(app.library.episodes(in: list)).ready.map(\.id), list.episodeIDs)
        let probe = support.appending(component: ids[0] + ".probe")
        XCTAssertGreaterThan(getxattr(probe.path, bundle + ".transfer.v1", nil, 0, 0, XATTR_NOFOLLOW), 0)
        XCTAssertEqual(try AudioFiles.Transfer.read(from: probe)?.taskID, 7)
    }

    #if canImport(RelatedPodcasts)
    func testFirstReopen() async throws {
        let app = try await open(seed: false)
        try check(app)
        XCTAssertNil(UserDefaults.standard.object(forKey: PostcardAppearance.key))
        UserDefaults.standard.set(PostcardAppearance.dark.rawValue, forKey: PostcardAppearance.key)
    }

    func testSecondReopen() async throws {
        let app = try await open(seed: false)
        try check(app)
        XCTAssertEqual(UserDefaults.standard.string(forKey: PostcardAppearance.key), "dark")
        XCTAssertNil(UserDefaults.standard.persistentDomain(forName: AppServices.current.sessionID)?[PostcardAppearance.key])
        let list = try XCTUnwrap(app.library.playlists.first)
        XCTAssertTrue(app.tripSummary(app.library.episodes(in: list))
            .isPrepared(for: app.library.trip(.playlist(list.id)), previewing: false))
        app.player.play()
        try await waitForPlayback(app.player)
        try await waitUntil { app.player.position > 9.5 }
        app.player.pause()
    }
    #else
    func testSeed() async throws {
        let app = try await open(seed: true)
        let items = try await preparePlayback(app)
        app.follow(try XCTUnwrap(app.shows[items[0].showID]))
        app.bookmark(items[1])
        app.replaceEpisodes(in: app.library.queue.id, with: [items[2].id, items[1].id])
        let list = try XCTUnwrap(app.library.playlists.first)
        app.renamePlaylist(list.id, to: try XCTUnwrap(ProcessInfo.processInfo.environment["BP_UPGRADE_TRIP"]))
        app.add(items[0], to: list)
        await app.prepareTrip(.playlist(list.id), episodes: Array(items.suffix(3)) + [items[0]])
        app.release(.manual, for: items[0])
        await app.checkpoint()
        let probe = support.appending(component: items[0].id + ".probe")
        try Data().write(to: probe)
        try AudioFiles.Transfer(episode: items[0], taskID: 7).attach(to: probe)
        try check(app)
    }
    #endif
}
