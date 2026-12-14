#if DEBUG
import AVFoundation
import XCTest
@testable import BetterPodcasts

final class LiveMediaTests: XCTestCase {
    @MainActor
    func testDownloadAndPlayLocalEpisode() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BP_LIVE_TESTS"] == "1",
                          "Set BP_LIVE_TESTS=1 to fetch a real feed and play muted audio.")

        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "Catalog", withExtension: "json"))
        let shows = try JSONDecoder().decode([Podcast].self, from: Data(contentsOf: catalog))
        let show = try XCTUnwrap(shows.first { $0.id == "261654474" }) // The History of Rome
        let services = AppServices(environment: ["BP_TEST_LIBRARY": UUID().uuidString, "BP_TEST_MODE": "live"])
        let feed: [Episode]
        do {
            if ProcessInfo.processInfo.environment["BP_FAIL_PUBLISHER"] == "1" {
                throw URLError(.cannotConnectToHost)
            }
            feed = try await FeedClient(fixtures: services.fixtures).episodes(for: show)
        } catch {
            return XCTFail("Publisher unavailable or feed changed (The History of Rome)")
        }
        let clip = try XCTUnwrap(feed.first { $0.title == "Revolutions Launch" }, "Publisher removed the test clip")
        XCTAssertEqual(clip.showID, show.id)
        XCTAssertEqual(clip.audioURL.scheme, "https")
        XCTAssertTrue((10...60).contains(clip.duration))

        // A separate ID protects any existing download and keeps test records out of the library.
        let episode = Episode(id: UUID().uuidString, showID: show.id, title: clip.title,
                              summary: clip.summary, audioURL: clip.audioURL,
                              published: clip.published, duration: clip.duration)
        let url = try XCTUnwrap(services.databaseURL)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = try await LibraryStore.open(at: url)
        let (_, library) = try await store.load(catalog: Data(contentsOf: catalog))
        let downloads = Downloads(services: services)
        try await downloads.restore(store: store, library: library)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        let deadline = ContinuousClock.now + .seconds(90)
        while downloads.progress(for: episode) != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let file = try XCTUnwrap(downloads.localURL(for: episode), "The background download did not finish.")
        XCTAssertTrue(file.isFileURL)
        XCTAssertGreaterThan(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 0)

        let player = AVPlayer()
        player.isMuted = true
        let playback = Playback(player: player, services: services)
        defer { if playback.isPlaying { playback.pause() } }
        var savedPosition: Double?
        playback.onProgress = { _, position, _ in savedPosition = position }
        playback.onError = { XCTFail($0) }
        playback.start(episode, show: show, localURL: file, from: 0)
        let asset = try XCTUnwrap(player.currentItem?.asset as? AVURLAsset)
        XCTAssertEqual(asset.url.standardizedFileURL, file.standardizedFileURL)

        let ready = ContinuousClock.now + .seconds(15)
        while playback.position < 0.4, playback.isPlaying, ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(playback.position, 0)
        playback.seek(to: 8)
        let sought = ContinuousClock.now + .seconds(5)
        while playback.position < 8.5, playback.isPlaying, ContinuousClock.now < sought {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(player.currentTime().seconds, 8)
        XCTAssertGreaterThan(playback.position, 8)
        playback.pause()
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(player.rate, 0)
        XCTAssertEqual(savedPosition, playback.position)
        downloads.remove(episode)
        await downloads.waitForIdle()
        XCTAssertNil(downloads.localURL(for: episode))
    }
}
#endif
