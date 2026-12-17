import XCTest
@testable import RelatedPodcasts

final class SharedRecommendationTests: EpisodeFixtureTests {
    private let history = "173001861"
    private let pair = "FixturePairCatalog"

    private func review(_ name: String = "pair") async throws -> DiscussionRepository.Seed {
        try await .bundled(services: AppServices(environment: [
            "BP_TEST_MODE": "fixtures", "BP_TEST_DISCUSSION": name
        ]))
    }

    func testPairFixtureCannotSupplyVotesToTheLiveCatalog() async throws {
        let live = AppServices(environment: ["BP_TEST_MODE": "live", "BP_TEST_DISCUSSION": "retracted"])
        XCTAssertEqual(live.resources.catalog, "Catalog")
        let seed = try await DiscussionRepository.Seed.bundled(services: live)
        let release = try await DiscussionRepository.Seed.bundled(services: AppServices(environment: [:]))
        XCTAssertEqual(seed.revision, release.revision)
        XCTAssertEqual(seed.mentions.count, 551)
        XCTAssertEqual(seed.mentions.filter { $0.stance == "positive" }.count, 273)
        XCTAssertEqual(seed.mentions.map(\.post), release.mentions.map(\.post))
        XCTAssertFalse(seed.mentions.contains { $0.post == 11 || $0.post == 12 })
    }

    func testBundledSupportersUseOnlyIndependentPositiveShowEvidence() async throws {
        let services = AppServices(environment: [:])
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog("Catalog"))
        let repo = DiscussionRepository(store: store)
        let seed = try await DiscussionRepository.Seed.bundled(services: services)
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        try await repo.importSeed(seed, starter: starter)
        let ranked = try await repo.recommendations(for: show)
        XCTAssertEqual(ranked, [
            .init(id: history, supporters: [
                .init(id: 2, seedPosts: [50876509], candidatePosts: [50876509]),
                .init(id: 7, seedPosts: [50877348], candidatePosts: [50877348])
            ]),
            .init(id: "1253186678", supporters: [.init(id: 6, seedPosts: [50876718], candidatePosts: [50876698])]),
            .init(id: "1434243584", supporters: [.init(id: 331, seedPosts: [50885967], candidatePosts: [50885967])]),
            .init(id: "1469759170", supporters: [.init(id: 385, seedPosts: [50890663], candidatePosts: [50890663])]),
            .init(id: "1704972975", supporters: [.init(id: 6, seedPosts: [50876718], candidatePosts: [50876698])])
        ])
    }

    func testSingleCommentAndRepeatBySameContributor() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog(pair))
        let repo = DiscussionRepository(store: store)
        var seed = try await review("retracted")
        try await repo.importSeed(seed)
        let first = try await repo.recommendations(for: show)
        XCTAssertEqual(first.map(\.id), [history])
        XCTAssertEqual(first.first?.supporters, [.init(id: 2, seedPosts: [50876509], candidatePosts: [50876509])])

        seed = try await review()
        seed.posts[2].author = 2
        seed.posts[3].author = 2
        try await repo.importSeed(seed)
        let repeated = try await repo.recommendations(for: show)
        XCTAssertEqual(repeated.first?.supporters, [
            .init(id: 2, seedPosts: [11, 50876509], candidatePosts: [12, 50876509])
        ])
    }

    func testOnlyANewReviewPromotesAnEpisodeAndNeverChangesSupporters() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let catalog = try catalog(pair)
        _ = try await store.load(catalog: catalog)
        let repo = DiscussionRepository(store: store)
        let original = try await review()
        try await repo.importSeed(original)
        let ranked = try await repo.recommendations(for: show)
        XCTAssertEqual(ranked.first?.supporters.map(\.id), [2, 3])
        let item = episode("guest")
        let starter = try seed([item], addedListings: 1)
        for possible in [true, false] {
            var replacement = try reviewSeed(possible ? "possible" : "confirmed", catalog: catalog, starter: starter,
                                              entries: [reviewed(item, possible: possible)])
            replacement.posts = original.posts
            replacement.mentions = original.mentions
            try await repo.importSeed(replacement, starter: starter)
            let promoted = try await repo.mentionedEpisodes()
            XCTAssertEqual(promoted.items.map(\.certainty), [possible ? .possible : .confirmed])
            let edges = try await counts(store)
            XCTAssertEqual(edges["VERIFIED_FOR"] ?? 0, possible ? 0 : 1)
            XCTAssertEqual(edges["REFERS_TO"] ?? 0, possible ? 0 : 1)
            let same = try await repo.recommendations(for: show)
            XCTAssertEqual(same, ranked)
            let sources = try await repo.answerSources(show: show, post: 12, term: "guest")
            XCTAssertFalse(sources.contains { $0.post?.id == 12 })
        }
    }

    func testIndependentEvidenceAndWithdrawalAcrossReopen() async throws {
        let url = try temporaryStore()
        let original = try await review()
        let withdrawal = try await review("retracted")
        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog(pair))
            let repo = DiscussionRepository(store: store)
            try await repo.importSeed(original, batchSize: 1)
            let ranked = try await repo.recommendations(for: show)
            XCTAssertEqual(ranked.first?.supporters, [
                .init(id: 2, seedPosts: [50876509], candidatePosts: [50876509]),
                .init(id: 3, seedPosts: [11], candidatePosts: [12])
            ])
            let version = await store.publication.current
            let originalVersion = try XCTUnwrap(version)
            let staged = try await repo.importBatch(withdrawal, limit: 6)
            XCTAssertFalse(staged)
            let duringImport = try await repo.recommendations(for: show, at: originalVersion)
            XCTAssertEqual(duringImport, ranked)
            try await repo.importSeed(withdrawal)
            do {
                _ = try await repo.recommendations(for: show, at: originalVersion)
                XCTFail("The new publication must invalidate an open pair")
            } catch is EpisodeRepository.ExpiredCursor {}
            try await store.checkpoint()
        }
        let store = try await LibraryStore.open(at: url)
        let repo = DiscussionRepository(store: store)
        try await repo.importSeed(withdrawal)
        let after = try await repo.recommendations(for: show)
        XCTAssertEqual(after.first?.supporters, [.init(id: 2, seedPosts: [50876509], candidatePosts: [50876509])])
        let retracted = try await repo.thread(id: 12)
        XCTAssertEqual(retracted?.mentions.count, 0)
        let surviving = try await repo.thread(id: 11)
        XCTAssertEqual(surviving?.mentions.map(\.show), [show])
    }

    func testNoVoteWithoutAuthorAndTwoPositiveMentionsOrAfterCatalogRemoval() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, _) = try await store.load(catalog: catalog(pair))
        let repo = DiscussionRepository(store: store)
        var mixed = try await review()
        mixed.posts[1].author = nil
        for stance in ["neutral", "critical", "unclear"] {
            for side in [2, 3] {
                mixed.revision = "\(stance)-\(side)"
                let original = mixed.mentions[side]
                mixed.mentions[side] = .init(post: original.post, show: original.show, method: "alias",
                                             start: 0, end: 2, stance: stance, context: nil)
                try await repo.importSeed(mixed)
                let none = try await repo.recommendations(for: show)
                XCTAssertTrue(none.isEmpty)
                mixed.mentions[side] = original
            }
        }
        try await repo.importSeed(review())
        _ = try await store.load(catalog: JSONEncoder().encode(shows.filter { $0.id == show }))
        for id in [show, history] {
            let retired = try await repo.recommendations(for: id)
            XCTAssertTrue(retired.isEmpty)
        }
    }

    func testTopTenDistinctCountsAndIDTiesSurviveRelaunchAndReimport() async throws {
        let url = try temporaryStore()
        var seed = try await review()
        let shows = try JSONDecoder().decode([Podcast].self, from: catalog("Catalog"))
        let ids = shows.map(\.id).filter { $0 != show && $0 != history }.sorted().prefix(12)
        for id in ids.reversed() {
            seed.mentions.append(.init(post: 11, show: id, method: "title", start: 0, end: 8,
                                       stance: "positive", context: nil))
        }
        for _ in 0..<2 {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: JSONEncoder().encode(shows))
            let repo = DiscussionRepository(store: store)
            try await repo.importSeed(seed)
            let ranked = try await repo.recommendations(for: show)
            XCTAssertEqual(ranked.map(\.id), [history] + ids.prefix(9))
            XCTAssertEqual(ranked.map { $0.supporters.count }, [2] + Array(repeating: 1, count: 9))
            try await store.checkpoint()
        }
    }
}
