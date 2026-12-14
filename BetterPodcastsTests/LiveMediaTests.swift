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
        let feed = try await FeedClient().episodes(for: show)
        let clip = try XCTUnwrap(feed.first { $0.title == "Revolutions Launch" })
        XCTAssertEqual(clip.showID, show.id)
        XCTAssertEqual(clip.audioURL.scheme, "https")
        XCTAssertTrue((10...60).contains(clip.duration))

        // A separate ID protects any existing download and keeps test records out of the library.
        let episode = Episode(id: UUID().uuidString, showID: show.id, title: clip.title,
                              summary: clip.summary, audioURL: clip.audioURL,
                              published: clip.published, duration: clip.duration)
        let downloads = Downloads.shared
        let launch = ContinuousClock.now + .seconds(10)
        while downloads.onChange == nil, ContinuousClock.now < launch {
            try await Task.sleep(for: .milliseconds(100))
        }
        let originalChange = try XCTUnwrap(downloads.onChange, "The host app did not finish loading.")
        downloads.onChange = { changed, saved in
            if changed.id != episode.id { originalChange(changed, saved) }
        }
        defer {
            downloads.remove(episode)
            downloads.onChange = originalChange
            XCTAssertNil(downloads.localURL(for: episode))
        }
        downloads.start(episode)
        let deadline = ContinuousClock.now + .seconds(90)
        while downloads.progress(for: episode) != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let file = try XCTUnwrap(downloads.localURL(for: episode), "The background download did not finish.")
        XCTAssertTrue(file.isFileURL)
        XCTAssertGreaterThan(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 0)

        let player = AVPlayer()
        player.isMuted = true
        let playback = Playback(player: player)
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
    }
}
