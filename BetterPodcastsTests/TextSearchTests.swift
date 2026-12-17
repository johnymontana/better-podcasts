import Relate
import XCTest
@testable import RelatedPodcasts

final class TextSearchTests: EpisodeFixtureTests {
    private func note(_ id: String, _ summary: String, tags: [String]? = nil) -> Episode {
        Episode(id: id, showID: show, title: "Crossing", summary: summary,
                audioURL: URL(string: "https://example.org/\(id)")!, published: nil,
                duration: 60, publisherTags: tags)
    }

    func testLiteralNamesAndPhrasesInFreshOfflineLibrary() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let search = SearchRepository(store: store)
        try await search.prepare()
        let summary = String(repeating: "Background ", count: 30) + "Ice floes off Greenland. Ice floes."
        try await EpisodeRepository(store: store).importSeed(seed([
            note("notes", summary), episode("title", title: "Morning ferry"), episode("han", title: "中文搜索"),
            note("long", String(repeating: "a", count: 4200) + " excluded")
        ]))
        try await DiscussionRepository(store: store).importSeed(DiscussionRepository.Seed.bundled())
        for (query, name) in [("99% Invisible", "99% Invisible"), ("Roman Mars", "99% Invisible"),
                              ("%", "99% Invisible"), ("acquired", "Acquired"), ("\"Acquired\"", "Acquired")] {
            let page = try await search.search(query)
            XCTAssertEqual(page.shows.map(\.title), [name])
        }
        let page = try await search.search("ferry")
        XCTAssertEqual(page.episodes.map(\.id), ["title"])
        XCTAssertEqual(page.comments.map(\.post), [50877348])
        XCTAssertTrue(page.comments.first?.snippet.contains("ferry") == true)
        let hits = try await search.search("\"Ice floes\"")
        XCTAssertEqual(hits.episodes.map(\.id), ["notes"])
        XCTAssertTrue(hits.episodes.first?.snippet?.contains("Ice floes off Greenland") == true)
        let han = try await search.search("搜索")
        XCTAssertEqual(han.episodes.map(\.id), ["han"])
        for query in ["excluded", "", " \t ", "*:*", "(", "\"\\", "слово", "term^x", "OR *", "title:Crossing"] {
            let miss = try await search.search(query)
            XCTAssertTrue(miss.episodes.isEmpty && miss.comments.isEmpty && miss.shows.isEmpty, query)
        }
    }

    func testFeedAndTopicChangesInvalidateStablePages() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (catalog, _) = try await store.load(catalog: catalog())
        let acquired = try XCTUnwrap(catalog.first { $0.id == show })
        let episodes = EpisodeRepository(store: store)
        let search = SearchRepository(store: store)
        try await search.prepare()
        let batch = [note("b", "Old dock", tags: ["Science"]), note("a", "Old dock")]
        let update = try await episodes.publish(batch, for: acquired, status: FeedStatus(checked: .now))
        let first = try await search.search("dock", limit: 1)
        XCTAssertEqual(first.episodes.map(\.id), ["a"])
        let next = try XCTUnwrap(first.next)
        let second = try await search.search("dock", after: next, limit: 1)
        XCTAssertEqual(second.episodes.map(\.id), ["b"])
        XCTAssertNil(second.next)
        let science = try await search.search("dock", topicID: "science")
        let business = try await search.search("dock", topicID: "business")
        XCTAssertEqual(science.episodes.map(\.id), ["b"])
        XCTAssertEqual(business.episodes.map(\.id), ["a"])
        let unchanged = try await episodes.publish(batch, for: acquired, status: update.status)
        XCTAssertNil(unchanged.revision)
        let repeatPage = try await search.search("dock", after: next, limit: 1)
        XCTAssertEqual(repeatPage.episodes.map(\.id), ["b"])
        let change = try await episodes.publish([note("b", "New jetty")], for: acquired, status: unchanged.status)
        XCTAssertEqual(change.changed.map(\.id), ["b"])
        let corrected = try await search.search("jetty", topicID: "business")
        let removed = try await search.search("dock", topicID: "science")
        XCTAssertEqual(corrected.episodes.map(\.id), ["b"])
        XCTAssertTrue(removed.episodes.isEmpty)
        do {
            _ = try await search.search("dock", after: next)
            XCTFail("The listing changed")
        } catch is EpisodeRepository.ExpiredCursor {}
    }

    func testWithdrawnAndRetiredSourcesAreIneligibleBeforePurge() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (catalog, _) = try await store.load(catalog: catalog())
        let search = SearchRepository(store: store)
        let discussion = DiscussionRepository(store: store)
        var original = try await DiscussionRepository.Seed.bundled()
        original.mentions[2].show = "unknown"
        try await discussion.importSeed(original)
        try await search.prepare()
        let unknown = try await search.search("ferry")
        XCTAssertTrue(unknown.comments.isEmpty)
        let linked = try await search.search("listener", topicID: "business")
        XCTAssertEqual(linked.comments.map(\.post), [50876509])
        let unrelated = try await search.search("listener", topicID: "arts")
        XCTAssertTrue(unrelated.comments.isEmpty)
        var revised = original
        revised.revision = "withdrawn"
        revised.posts[1].state = .deleted
        let previouslyVisible = await store.publication.current?.discussion
        XCTAssertEqual(previouslyVisible, original.revision)
        let published = try await discussion.importBatch(revised, limit: 64)
        XCTAssertTrue(published)
        let visible = await store.publication.current?.discussion
        XCTAssertEqual(visible, revised.revision)
        let removed = try await search.search("listener")
        let thread = try await discussion.thread(id: 50876509)
        XCTAssertTrue(removed.comments.isEmpty)
        XCTAssertNil(thread?.post.context)
        try await discussion.importSeed(revised)
        try await EpisodeRepository(store: store).importSeed(seed([episode("archived")]))
        _ = try await store.load(catalog: JSONEncoder().encode(catalog.filter { $0.id != show }))
        let retired = try await search.search("Acquired")
        let archived = try await search.search("archived")
        XCTAssertTrue(retired.shows.isEmpty && archived.episodes.isEmpty)
    }

    func testSecondaryContextOpensInReaderAndRetiredEvidenceIsHidden() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (catalog, _) = try await store.load(catalog: catalog())
        let discussion = DiscussionRepository(store: store)
        var seed = try await DiscussionRepository.Seed.bundled()
        seed.mentions[1] = .init(post: 50876509, show: "394775318", method: "title",
                                start: 13, end: 26, stance: "neutral", context: "An architecture show.")
        try await discussion.importSeed(seed)
        let search = SearchRepository(store: store)
        try await search.prepare()
        let matches = try await search.search("architecture")
        let selected = try XCTUnwrap(matches.comments.first)
        let reader = try await discussion.thread(id: selected.post)
        XCTAssertTrue(reader?.post.context?.contains(selected.snippet) == true)
        _ = try await store.load(catalog: JSONEncoder().encode(catalog.filter { $0.id != show }))
        let retired = try await search.search("listener")
        XCTAssertTrue(retired.comments.isEmpty)
        let current = try await discussion.thread(id: selected.post)
        let replies = try await discussion.threadPage(id: seed.story).replies
        XCTAssertEqual(current?.post.context, selected.snippet)
        XCTAssertEqual(replies.first?.context, selected.snippet)
    }

    func testBackfillReopensAndCancellationWins() async throws {
        let url = try temporaryStore()
        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog())
            try await EpisodeRepository(store: store).importSeed(seed([episode("recovered")]))
            try await store.db.write("MATCH (e:Episode) REMOVE e.searchTitleV1, e.searchNotesV1")
            try await store.checkpoint()
        }
        for _ in 0..<2 {
            let store = try await LibraryStore.open(at: url)
            let search = SearchRepository(store: store)
            try await search.prepare()
            let page = try await search.search("recovered")
            XCTAssertEqual(page.episodes.map(\.id), ["recovered"])
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await search.search("recovered")
            }
            do {
                _ = try await cancelled.value
                XCTFail("A cancelled task may not deliver results")
            } catch is CancellationError {}
            try await store.checkpoint()
        }
    }
}
