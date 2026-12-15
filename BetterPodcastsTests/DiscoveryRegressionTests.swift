import Relate
import XCTest
@testable import BetterPodcasts

final class DiscoveryRegressionTests: EpisodeFixtureTests {
    private func fixture<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    func testReviewedGraphAndWithdrawalAcrossReopen() async throws {
        let url = try temporaryStore()
        let references = try fixture("references", as: [DiscussionRepository.Reference].self)
        let publishers = try JSONDecoder().decode([Podcast].self, from: catalog())
        let ferry = try await FeedClient().episodes(for: XCTUnwrap(publishers.first { $0.id == show }))
        let crossing = try await FeedClient().episodes(for: XCTUnwrap(publishers.first { $0.id == "394775318" }))
        let episodes = ferry + crossing
        XCTAssertEqual(episodes.map(\.title), ["Morning ferry", "Crossing the bay"])
        let verified = references.filter(\.verified)
        XCTAssertEqual(verified.map(\.post), [50876509, 50876597])
        XCTAssertEqual(verified.map(\.episodeID), episodes.map(\.id))
        XCTAssertEqual(verified.map(\.show), episodes.map(\.showID))
        XCTAssertEqual(verified.map(\.publisher), [
            "https://fixtures.invalid/rss.xml#ferry", "https://fixtures.invalid/atom.xml#urn:local:crossing"
        ])

        for withdrawn in [false, true] {
            var snapshot = try fixture(withdrawn ? "withdrawn" : "seed", as: DiscussionRepository.Seed.self)
            // Leave stale and unverified rows in the input. Neither may become a destination.
            snapshot.references = references
            do {
                let store = try await LibraryStore.open(at: url)
                _ = try await store.load(catalog: catalog("Catalog"))
                try await EpisodeRepository(store: store).importSeed(seed(episodes))
                let discussion = DiscussionRepository(store: store)
                try await discussion.importSeed(snapshot, batchSize: 2)
                try await discussion.importSeed(snapshot)
                try await SearchRepository(store: store).prepare()
                try await store.checkpoint()
            }

            // Read before any startup reimport can repair missing evidence.
            let store = try await LibraryStore.open(at: url)
            let discussion = DiscussionRepository(store: store)
            let search = SearchRepository(store: store)
            let edges = try await counts(store)
            XCTAssertEqual(edges, ["PART_OF": 9, "REPLY_TO": 8, "PUBLISHED": 2, "WROTE": withdrawn ? 5 : 6,
                                   "MENTIONS": withdrawn ? 4 : 7, "VERIFIED_FOR": withdrawn ? 1 : 2,
                                   "REFERS_TO": withdrawn ? 1 : 2])
            let retired = try await store.db.read("""
                MATCH (n:DiscussionData) WHERE n.revision <> \(snapshot.revision) RETURN n LIMIT 1
                """)
            XCTAssertTrue(retired.isEmpty)
            let root = try await discussion.thread(id: 50876124)
            XCTAssertNil(try XCTUnwrap(root).post.parent)
            let original = try await discussion.thread(id: 50876509)
            XCTAssertEqual(original?.post.parent, 50876124)
            XCTAssertEqual(original?.post.state, withdrawn ? .deleted : .present)
            XCTAssertEqual(original?.episodes.map(\.id), withdrawn ? [] : ferry.map(\.id))
            let replies = try await discussion.replies(to: 50876509)
            XCTAssertEqual(replies.map(\.id), [50877348, 12, 50876597])
            let reply = try await discussion.thread(id: 50877348)
            XCTAssertEqual(reply?.mentions.map(\.method), withdrawn ? ["title"] : ["reply", "title"])
            XCTAssertEqual(reply?.episodes, [])
            let ambiguous = try await discussion.thread(id: 16)
            XCTAssertEqual(ambiguous?.mentions.count, 0)
            let criticism = try await discussion.thread(id: 12)
            XCTAssertEqual(criticism?.mentions.map(\.stance), ["neutral", "critical"])
            let other = try await discussion.thread(id: 50876597)
            XCTAssertEqual(other?.episodes.map(\.id), crossing.map(\.id))

            let ranked = try await discussion.recommendations(for: show)
            XCTAssertEqual(ranked, withdrawn ? [] : [
                .init(id: "173001861", supporters: [
                    .init(id: 1, seedPosts: [50876509], candidatePosts: [50876509]),
                    .init(id: 2, seedPosts: [50877348], candidatePosts: [50877348])
                ]),
                .init(id: "394775318", supporters: [
                    .init(id: 1, seedPosts: [50876509], candidatePosts: [50876597])
                ])
            ])
            let removed = try await search.search("ferry")
            XCTAssertEqual(removed.comments.map(\.id), withdrawn ? [] : ["50876509.1050462261"])
            if withdrawn {
                XCTAssertNil(original?.post.context)
            } else {
                let excerpt = try XCTUnwrap(removed.comments.first?.snippet)
                XCTAssertTrue(excerpt.contains("Morning ferry"))
                XCTAssertTrue(try XCTUnwrap(original?.post.context).contains(excerpt.trimmingCharacters(in: CharacterSet(charactersIn: "…"))))
            }
            XCTAssertEqual(removed.episodes.map(\.id), ferry.map(\.id))
            let kept = try await search.search("crossing")
            XCTAssertEqual(kept.comments.map(\.id), ["50876597.394775318"])
        }
    }

    func testKeywordTimings() async throws {
        let url = try temporaryStore()
        let bundled = AppServices(environment: [:])
        let starter = try await EpisodeRepository.Seed.bundled(services: bundled)
        let snapshot = try await DiscussionRepository.Seed.bundled(services: bundled)
        do {
            let store = try await LibraryStore.open(at: url)
            let (shows, _) = try await store.load(catalog: catalog("Catalog"))
            XCTAssertEqual(shows.count, 318)
            XCTAssertFalse(shows.contains { $0.id.hasPrefix("baseline-only-") })
            XCTAssertEqual(starter?.episodes.count, 977)
            XCTAssertEqual(starter?.addedListings, 80)
            XCTAssertEqual(snapshot.posts.count, 518)
            XCTAssertEqual(snapshot.mentions.count, 551)
            XCTAssertEqual(snapshot.episodeMentions?.count, 101)
            try await DiscussionRepository(store: store).importSeed(snapshot, starter: starter)
            try await SearchRepository(store: store).prepare()
            try await store.checkpoint()
        }
        for index in 0..<20 {
            let store = try await LibraryStore.open(at: url)
            let search = SearchRepository(store: store)
            let title = index.isMultiple(of: 2)
            let query = title ? "Acquired" : "Episode from"
            for metric in ["keyword_cold_us", "keyword_warm_us"] {
                let start = DispatchTime.now().uptimeNanoseconds
                let page = try await search.search(query)
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                await recordBaseline(metric, value: Int(elapsed / 1_000))
                if title {
                    XCTAssertEqual(page.shows.first?.id, show)
                } else {
                    XCTAssertEqual(page.episodes.count, 20)
                }
                XCTAssertTrue(page.comments.isEmpty)
            }
        }
    }
}
