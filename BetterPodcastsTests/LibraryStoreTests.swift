import XCTest
@testable import BetterPodcasts

final class LibraryStoreTests: XCTestCase {
    func testLibraryRoundTrip() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.rl")
        let catalog = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "Catalog", withExtension: "json")))
        let shows = try JSONDecoder().decode([Podcast].self, from: catalog)
        let show = try XCTUnwrap(shows.first)
        XCTAssertEqual(Set(shows.map(\.id)).count, shows.count)
        XCTAssertEqual(Set(shows.map(\.feed)).count, shows.count)
        XCTAssertTrue(shows.allSatisfy { $0.commentID > 0 && $0.feed.scheme == "https" && $0.artwork.scheme == "https" })

        var state = Library()
        let first = Episode(id: "a", showID: show.id, title: "First", summary: "A ‘quote’",
                            audioURL: show.feed, published: Date(timeIntervalSince1970: 1000), duration: 42)
        let second = Episode(id: "b", showID: show.id, title: "Second", summary: "",
                             audioURL: show.feed, published: nil, duration: 99)
        state.remember(first)
        state.remember(second)
        state.following.insert(show.id)
        state.records[first.id]?.downloaded = true
        state.records[first.id]?.position = 23.5
        state.records[first.id]?.duration = 42
        state.records[first.id]?.lastPlayed = 100
        state.records[second.id]?.saved = true
        state.queue.episodeIDs = ["b"]
        state.playlists = [Playlist(id: "1", name: "O'Brien’s picks", episodeIDs: ["b", "a"])]
        state.rate = 1.25
        state.currentID = "a"
        do {
            let store = try await LibraryStore.open(at: url)
            let (loaded, empty) = try await store.load(catalog: catalog)
            XCTAssertEqual(Set(loaded), Set(shows))
            XCTAssertEqual(empty, Library())
            try await store.save(state, replacing: empty)
            try await store.checkpoint()
        }
        let store = try await LibraryStore.open(at: url)
        var (_, restored) = try await store.load(catalog: catalog)
        XCTAssertEqual(state, restored)
        restored.playlists[0].episodeIDs.reverse()
        restored.playlists[0].name = "Commute"
        restored.currentID = nil
        restored.queue.episodeIDs.removeAll()
        restored.records[first.id]?.finished = true
        restored.following.removeAll()
        try await store.save(restored, replacing: state)
        let (_, edited) = try await store.load(catalog: catalog)
        XCTAssertEqual(restored, edited)
        restored.playlists.removeAll()
        try await store.save(restored, replacing: edited)
        let (_, deleted) = try await store.load(catalog: catalog)
        XCTAssertEqual(restored, deleted)
    }
}
