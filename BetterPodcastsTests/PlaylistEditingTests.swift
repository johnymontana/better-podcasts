import Relate
import XCTest
@testable import RelatedPodcasts

@MainActor
final class PlaylistEditingTests: XCTestCase {
    private func open(_ url: URL, catalog: Data) async throws -> AppModel {
        let store = try await LibraryStore.open(at: url)
        let (shows, library) = try await store.load(catalog: catalog)
        let app = AppModel()
        app.install(library, catalog: shows, store: store)
        return app
    }

    func testSharedEpisodesAndIndependentOrderSurviveReopenAndDeletion() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        let original = fixture.library
        let first = try XCTUnwrap(original.history.first)
        let second = try XCTUnwrap(original.history.last)
        let third = try XCTUnwrap(original.episodes(in: original.queue).first)
        let road = try XCTUnwrap(original.playlists.first)
        let id: String
        do {
            let app = try await open(url, catalog: fixture.catalog)
            app.createPlaylist("  \n")
            XCTAssertEqual(app.library.playlists, [road])
            app.createPlaylist(" Road ", episode: first)
            let list = try XCTUnwrap(app.library.playlists.last)
            id = list.id
            XCTAssertNotEqual(id, road.id)
            XCTAssertEqual(list.name, road.name)
            app.add(first, to: list)
            app.add([second, third, first, third], to: list.id)
            XCTAssertEqual(app.library.playlists.last?.episodeIDs, [first.id, second.id, third.id])
            app.renamePlaylist(id, to: " \t")
            XCTAssertEqual(app.library.playlists.last?.name, "Road")
            app.renamePlaylist(id, to: " Weekend ")
            app.replaceEpisodes(in: id, with: [third.id, third.id])
            XCTAssertEqual(app.library.playlists.last?.episodeIDs, [first.id, second.id, third.id])
            app.replaceEpisodes(in: id, with: [third.id, first.id])
            app.bookmark(first)
            await app.checkpoint()
            XCTAssertFalse(app.saveFailed)
        }
        let retired = Data("[]".utf8)
        do {
            let app = try await open(url, catalog: retired)
            XCTAssertEqual(app.shows[fixture.show.id], fixture.show)
            let list = try XCTUnwrap(app.library.playlists.last)
            XCTAssertEqual(list, Playlist(id: id, name: "Weekend", episodeIDs: [third.id, first.id]))
            XCTAssertEqual(app.library.playlists.first, road)
            XCTAssertEqual(app.library.queue, original.queue)
            for entry in app.library.playlists {
                let shared = try XCTUnwrap(app.library.episodes(in: entry).first { $0.id == first.id })
                XCTAssertEqual(app.library.records[shared.id]?.saved, true)
                XCTAssertEqual(app.library.records[shared.id]?.resumeAt, 23.125)
            }
            app.deletePlaylist(app.library.queue.id)
            app.deletePlaylist(id)
            await app.checkpoint()
        }
        let app = try await open(url, catalog: retired)
        XCTAssertEqual(app.library.playlists, [road])
        XCTAssertEqual(app.library.queue, original.queue)
        XCTAssertEqual(app.library.following, original.following)
        XCTAssertEqual(app.library.history, original.history)
        XCTAssertEqual(app.library.records[first.id]?.downloaded, true)
        XCTAssertEqual(app.library.records[first.id]?.saved, true)
    }

    func testFailureRollsBackAndRetriesTheSameEditOnce() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        let app = try await open(url, catalog: fixture.catalog)
        let store = try XCTUnwrap(app.episodes?.store)
        try await store.db.write("CREATE CONSTRAINT fail_name FOR (l:Playlist) REQUIRE l.name IS UNIQUE")
        app.createPlaylist("Road", episode: fixture.library.history.first)
        let pending = app.library
        await app.checkpoint()
        XCTAssertTrue(app.saveFailed)
        XCTAssertEqual(app.library, fixture.library)
        let (_, durable) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(durable, fixture.library)
        try await store.db.write("DROP CONSTRAINT fail_name")
        app.resolveSaveFailure(retry: true)
        await app.checkpoint()
        XCTAssertFalse(app.saveFailed)
        let (_, retried) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(retried, pending)
        XCTAssertEqual(app.library, retried)
    }

    func testChooserPagesAndSearchIncludeRetainedAndCachedEpisodes() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        let catalog = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "FixtureCatalog", withExtension: "json")))
        let app = try await open(url, catalog: catalog)
        let repo = try XCTUnwrap(app.episodes)
        let retained = try await repo.playlistPage(matching: "legacy", limit: 2)
        XCTAssertEqual(retained.episodes.count, 2)
        let next = try XCTUnwrap(retained.next)
        let last = try await repo.playlistPage(matching: "legacy", after: next, limit: 2)
        XCTAssertNil(last.next)
        XCTAssertEqual((retained.episodes + last.episodes).map(\.id), fixture.library.records.keys.sorted())
        let bundled = try await EpisodeRepository.Seed.bundled()
        try await repo.importSeed(XCTUnwrap(bundled))
        do {
            _ = try await repo.playlistPage(matching: "legacy", after: next)
            XCTFail("Should restart after publication")
        } catch is EpisodeRepository.ExpiredCursor {}
        let results = try await repo.playlistPage(matching: " FERRY ")
        XCTAssertEqual(results.episodes.map(\.title), ["Morning ferry"])

        let show = try XCTUnwrap(app.shows["394775318"])
        _ = try await app.refresh(show, manual: true)
        let refreshed = try await repo.playlistPage(matching: "99% Invisible")
        XCTAssertEqual(refreshed.episodes.map(\.title), ["Crossing the bay"])

        _ = try await repo.store.load(catalog: fixture.catalog)
        let retired = try await repo.playlistPage(matching: "")
        XCTAssertEqual(retired.episodes.map(\.id), fixture.library.records.keys.sorted())
        let empty = try await repo.playlistPage(matching: "No such episode")
        XCTAssertTrue(empty.episodes.isEmpty)
    }
}
