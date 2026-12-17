#if DEBUG
import MediaPlayer
import SwiftUI
import XCTest
@testable import BetterPodcasts

@MainActor
final class OfflineArtworkTests: XCTestCase {
    func testDiscoverDoesNotFetchTheEntireShelfAtLaunch() async throws {
        let services = AppServices(environment: ["BP_TEST_MODE": "baseline", "BP_TEST_FEED": "offline"])
        let fixtures = try XCTUnwrap(services.fixtures)
        let app = AppModel(services: services)
        let store = try await LibraryStore.open(at: temporaryStore())
        app.install(Library(), catalog: try BaselineFixture.shows(), store: store)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        var scroll: ScrollViewProxy?
        let shelf = NavigationStack {
            ScrollViewReader { proxy in
                FeaturedShelf(tile: 128, inset: 20).frame(width: 390)
                    .onAppear { scroll = proxy }
            }
        }.environment(app)
        window.rootViewController = UIHostingController(rootView: shelf)
        window.isHidden = false
        defer { window.isHidden = true }

        let shows = app.featuredCatalog.prefix(15)
        let first = try XCTUnwrap(shows.first)
        XCTAssertEqual(first.id, "1050462261")
        let distant = try XCTUnwrap(shows.last)
        func checkLoaded(_ show: Podcast) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while await app.artwork.cachedCover(show) == nil {
                guard ContinuousClock.now < deadline else { return XCTFail("Visible cover did not load") }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        // At 390 points, two tiles are fully visible and a third is partly visible.
        for show in shows.prefix(3) { try await checkLoaded(show) }
        let offscreen = await app.artwork.cachedCover(distant)
        XCTAssertNil(offscreen)
        XCTAssertEqual(fixtures.dispatched[.artwork], 3)
        try XCTUnwrap(scroll).scrollTo(distant.id, anchor: .trailing)
        try await checkLoaded(distant)
    }

    private func open(_ services: AppServices) async -> AppModel {
        let app = AppModel(services: services)
        await app.load()
        XCTAssertNil(app.startupError)
        return app
    }

    private func episode(_ show: Podcast) -> Episode {
        Episode(id: show.id, showID: show.id, title: "Episode \(show.id)", summary: "",
                audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!, published: nil, duration: 30)
    }

    private func pins(_ services: AppServices) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: services.pinnedArtworkDirectory,
                                                       includingPropertiesForKeys: nil)) ?? []
    }

    private var metadata: [String: Any] { MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:] }
    private var artwork: MPMediaItemArtwork? { metadata[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork }

    private func sample(width: CGFloat) -> Data {
        let size = CGSize(width: width, height: width / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testChangedURLCannotReuseAnOlderShowCover() async throws {
        let services = offlineServices()
        let app = await open(services)
        let show = try XCTUnwrap(app.catalog.first)
        let revised = Podcast(id: show.id, title: show.title, author: show.author,
                              artwork: URL(string: "https://fixtures.invalid/revision.png")!,
                              feed: show.feed, category: show.category, commentID: show.commentID)
        let original = await app.artwork.image(for: show)
        XCTAssertNotNil(original)
        app.setOffline(true)
        try await waitUntilOffline(app)
        let result = await app.artwork.image(for: revised)
        XCTAssertNil(result)
        XCTAssertEqual(services.fixtures?.dispatched[.artwork], 1)
    }

    func testConcurrentConsumersShareOneBoundedThumbnailAndHandleEviction() async throws {
        var services = offlineServices()
        let bytes = sample(width: 2048)
        services.artworkResponse = {
            try await Task.sleep(for: .milliseconds(75))
            return bytes
        }
        let app = await open(services)
        let show = try XCTUnwrap(app.catalog.first)
        async let first = app.artwork.image(for: show)
        async let second = app.artwork.image(for: show)
        let (one, two) = await (first, second)
        XCTAssertEqual(one?.size, CGSize(width: 512, height: 256))
        XCTAssertTrue(one === two)
        let local = await app.artwork.cachedCover(show)
        XCTAssertEqual(local?.size, one?.size)
        app.setOffline(true)
        try await waitUntilOffline(app)
        try FileManager.default.removeItem(at: services.artworkDirectory)
        let missing = await app.artwork.image(for: show)
        XCTAssertNil(missing)
        XCTAssertEqual(services.fixtures?.dispatched[.artwork], 1)
    }

    func testOverlappingPlaylistsRetainOneCoverAcrossStrictColdLaunch() async throws {
        let services = offlineServices()
        let item: Episode
        let expected: Data
        let audio: URL
        do {
            let app = await open(services)
            let show = try XCTUnwrap(app.catalog.first)
            item = episode(show)
            let browse = await app.artwork.image(for: show)
            expected = try XCTUnwrap(browse?.pngData())
            for title in ["Ferry", "Train"] {
                app.createPlaylist(title, episode: item)
                let id = try XCTUnwrap(app.library.playlists.last?.id)
                await app.prepareTrip(.playlist(id), episodes: [item])
            }
            try await waitUntil { self.pins(services).count == 1 }
            XCTAssertEqual(services.fixtures?.dispatched[.artwork], 1)
            audio = try XCTUnwrap(app.downloads.localURL(for: item))
            app.deletePlaylist(try XCTUnwrap(app.library.playlists.first?.id))
            await app.checkpoint()
            XCTAssertEqual(pins(services).count, 1)
            XCTAssertEqual(app.downloads.localURL(for: item), audio)
            try FileManager.default.removeItem(at: services.artworkDirectory)
            app.setOffline(true)
            try await waitUntilOffline(app)
        }
        let id = try XCTUnwrap(services.databaseURL?.deletingLastPathComponent().lastPathComponent)
        let restored = AppServices(environment: ["BP_TEST_LIBRARY": id])
        let app = await open(restored)
        XCTAssertEqual(app.policy.state, .offline)
        let show = try XCTUnwrap(app.shows[item.showID])
        let local = await app.artwork.image(for: show)
        XCTAssertEqual(local?.pngData(), expected)
        XCTAssertEqual(app.downloads.localURL(for: item), audio)
        XCTAssertTrue(app.play(item))
        defer { app.player.clear() }
        try await waitForPlayback(app.player)
        try await waitUntil { self.artwork?.bounds.size == local?.size }
        XCTAssertEqual(metadata[MPMediaItemPropertyTitle] as? String, item.title)
        XCTAssertEqual(artwork?.image(at: try XCTUnwrap(local).size)?.pngData(), expected)
        XCTAssertEqual(restored.fixtures?.dispatched, [:])
        app.player.pause()
        app.deletePlaylist(try XCTUnwrap(app.library.playlists.first?.id))
        await app.checkpoint()
        try await waitUntil { self.pins(restored).isEmpty }
        XCTAssertNil(app.downloads.localURL(for: item))
    }

    func testCorruptPinnedFileShowsPlaceholderWithoutChangingReadiness() async throws {
        let services = offlineServices()
        let app = await open(services)
        let show = try XCTUnwrap(app.catalog.first)
        let item = episode(show)
        app.download(item)
        await app.downloads.waitForIdle()
        try await waitUntil { self.pins(services).count == 1 }
        app.setOffline(true)
        try await waitUntilOffline(app)
        let file = try XCTUnwrap(pins(services).first)
        try Data("broken".utf8).write(to: file, options: .atomic)
        let bad = await app.artwork.image(for: show)
        XCTAssertNil(bad)
        XCTAssertTrue(app.play(item))
        defer { app.player.clear() }
        try await waitForPlayback(app.player)
        try await waitUntil { self.artwork != nil }
        XCTAssertEqual(metadata[MPMediaItemPropertyArtist] as? String, show.title)
        XCTAssertEqual(app.tripSummary([item]).ready, [item])
        XCTAssertEqual(services.fixtures?.dispatched[.artwork], 1)
        app.player.skip(3)
        XCTAssertEqual(app.player.position, 3, accuracy: 0.25)
    }

    func testInvalidResponseIsNeverInstalled() async throws {
        var services = offlineServices()
        services.artworkResponse = { Data("not an image".utf8) }
        let app = await open(services)
        let show = try XCTUnwrap(app.catalog.first)
        let result = await app.artwork.image(for: show)
        XCTAssertNil(result)
        XCTAssertFalse(FileManager.default.fileExists(atPath: services.artworkDirectory.path))
        XCTAssertTrue(pins(services).isEmpty)
    }

    private actor DelayedCover {
        private var held: CheckedContinuation<Data, Never>?
        var started: Bool { held != nil }
        func response(next: Data) async -> Data {
            if started { return next }
            return await withCheckedContinuation { held = $0 }
        }
        func finish(with bytes: Data) { held?.resume(returning: bytes) }
    }

    func testReleasingLastPinWhileImageIsPendingCannotRecreateIt() async throws {
        var services = offlineServices()
        let gate = DelayedCover()
        services.artworkResponse = { await gate.response(next: Data()) }
        let app = await open(services)
        let show = try XCTUnwrap(app.catalog.first)
        let item = episode(show)
        app.download(item)
        await app.downloads.waitForIdle()
        try await waitUntil { await gate.started }
        XCTAssertEqual(app.tripSummary([item]).ready, [item])
        let revision = app.artworkRevision
        app.release(.manual, for: item)
        await app.checkpoint()
        try await waitUntil { app.artworkRevision > revision }
        await gate.finish(with: sample(width: 64))
        let available = await app.artwork.image(for: show)
        XCTAssertNotNil(available)
        XCTAssertEqual(services.fixtures?.dispatched[.artwork], 1)
        XCTAssertTrue(pins(services).isEmpty)
    }

    func testRapidTrackChangeIgnoresLateArtworkInNowPlaying() async throws {
        var services = offlineServices()
        let gate = DelayedCover()
        let next = sample(width: 64)
        services.artworkResponse = { await gate.response(next: next) }
        let app = await open(services)
        let first = try XCTUnwrap(app.catalog.first)
        let second = try XCTUnwrap(app.catalog.last)
        XCTAssertEqual(first.artwork, second.artwork)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertTrue(app.play(episode(first)))
        defer { app.player.clear() }
        try await waitForPlayback(app.player)
        try await waitUntil { await gate.started }
        XCTAssertNil(artwork)
        let current = episode(second)
        XCTAssertTrue(app.play(current))
        try await waitForPlayback(app.player)
        try await waitUntil { self.artwork?.bounds.width == 64 }
        await gate.finish(with: sample(width: 128))
        let late = await app.artwork.image(for: first)
        XCTAssertEqual(late?.size.width, 128)
        app.player.pause()
        XCTAssertEqual(metadata[MPMediaItemPropertyTitle] as? String, current.title)
        XCTAssertEqual(metadata[MPMediaItemPropertyArtist] as? String, second.title)
        XCTAssertEqual(artwork?.bounds.width, 64)
        XCTAssertEqual(services.fixtures?.dispatched[.artwork], 2)
    }
}
#endif
