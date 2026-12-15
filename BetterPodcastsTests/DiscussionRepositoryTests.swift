import Relate
import XCTest
@testable import BetterPodcasts

extension EpisodeFixtureTests {
    func counts(_ store: LibraryStore) async throws -> [String: Int] {
        // Catalog loading also creates topic links, covered by TopicGraphTests.
        let rows = try await store.db.read("""
            MATCH ()-[r]->() WHERE type(r) <> 'ABOUT'
            RETURN type(r) AS kind, count(*) AS total
            """)
        var result: [String: Int] = [:]
        for row in rows { result[try row.get("kind")] = try row.get("total") }
        return result
    }
}

final class DiscussionRepositoryTests: EpisodeFixtureTests {
    func testReviewedSourcesNeedExactShowAndCurrentParent() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let catalog = try catalog()
        let (shows, _) = try await store.load(catalog: catalog)
        let acquired = try XCTUnwrap(shows.first { $0.id == show })
        let otherShow = try XCTUnwrap(shows.first { $0.id != show })
        let discussion = DiscussionRepository(store: store)
        let episodes = EpisodeRepository(store: store)
        let target = episode("target", title: "Interview")
        let other = episode("different", title: target.title, showID: otherShow.id)
        let possible = episode("possible", title: "Second interview")
        let starter = try seed([other, target, possible], addedListings: 2)
        let unavailable = DiscussionRepository.EpisodeMention(post: 11, start: 8, end: 12, show: show,
            publisher: "https://example.org/exclusive", label: "Exclusive", certainty: .confirmed,
            listing: .unavailable)
        var later = reviewed(target)
        later.start = 9
        later.end = 11
        let seed = try reviewSeed("first", catalog: catalog, starter: starter, entries: [
            later, reviewed(target), reviewed(target, post: 11, possible: true),
            reviewed(possible, possible: true), unavailable
        ])
        try await discussion.importSeed(seed, starter: starter, batchSize: 1)
        let edges = try await counts(store)
        XCTAssertEqual(edges["REFERS_TO"], 1)
        XCTAssertEqual(edges["VERIFIED_FOR"], 1)
        XCTAssertEqual(edges["MENTIONS"], 1)
        XCTAssertEqual(edges["EPISODE_MENTION"], 4)
        XCTAssertEqual(edges["PUBLISHED"], 3)
        XCTAssertNil(edges["FEATURES"])
        let evidence = try await store.db.read("""
            MATCH (n:Post)-[m:EPISODE_MENTION]->() RETURN m, n.preorder AS position ORDER BY position, m.start
            """)
        let rows = try evidence.map { try $0.decode(DiscussionRepository.EpisodeMention.self, column: "m") }
        XCTAssertEqual(rows.filter { $0.certainty == .possible }.count, 2)
        XCTAssertTrue(rows.contains(unavailable))
        XCTAssertTrue(rows.contains(reviewed(target)))
        XCTAssertFalse(rows.contains(later))
        let source = try await discussion.source(show: acquired, episodeID: target.id)
        XCTAssertTrue(source.isEpisode)
        let otherSource = try await discussion.source(show: otherShow, episodeID: other.id)
        XCTAssertFalse(otherSource.isEpisode)
        let tentative = try await discussion.source(show: acquired, episodeID: possible.id)
        XCTAssertFalse(tentative.isEpisode)
        let (_, library) = try await store.load(catalog: catalog)
        XCTAssertEqual(library, Library())

        let page = try await episodes.page(showID: show, limit: 1)
        let cursor = try XCTUnwrap(page.next)
        var deleted = seed
        deleted.revision = "deleted-parent"
        deleted.posts[1].state = .deleted
        try await discussion.importSeed(deleted, starter: starter, batchSize: 1)
        let retired = try await counts(store)
        XCTAssertNil(retired["EPISODE_MENTION"])
        XCTAssertNil(retired["VERIFIED_FOR"])
        XCTAssertNil(retired["REFERS_TO"])
        let current = try await episodes.discover()
        XCTAssertEqual(current.episodes, [other])
        do {
            _ = try await episodes.page(showID: show, after: cursor)
            XCTFail("Reusing the same starter cannot preserve a withdrawn source's cursor")
        } catch is EpisodeRepository.ExpiredCursor {}
    }

    func testWrongDigestsAndCrossShowReviewLeaveThePublishedPairAvailable() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let catalog = try catalog()
        _ = try await store.load(catalog: catalog)
        let repo = DiscussionRepository(store: store)
        let ordinary = episode("featured")
        let item = episode("interview")
        let starter = try seed([ordinary, item], addedListings: 1)
        let good = try reviewSeed("good", catalog: catalog, starter: starter, entries: [reviewed(item)])
        try await repo.importSeed(good, starter: starter)
        let other = try seed([ordinary])
        let wrongCatalog = try reviewSeed("catalog", catalog: Data(), starter: starter, entries: [])
        let wrongStarter = try reviewSeed("starter", catalog: catalog, starter: other, entries: [])
        let crossShow = try reviewSeed("wrong", catalog: catalog, starter: starter,
            entries: [reviewed(episode(item.id, showID: "394775318"), post: 11)])
        for bad in [wrongCatalog, wrongStarter, crossShow] {
            do {
                try await repo.importSeed(bad, starter: starter)
                XCTFail("Cannot publish incompatible evidence")
            } catch is CocoaError {}
            let prior = try await repo.thread(id: 12)
            XCTAssertEqual(prior?.episodes, [item])
        }
        // Both discussions have five records. Fail only the transaction
        // publishing the last cursor, after the starter is completely staged.
        let correction = episode("interview", title: "New label")
        let changed = try seed([ordinary, correction], addedListings: 1)
        let revised = try reviewSeed("changed", catalog: catalog, starter: changed, entries: [reviewed(correction)])
        try await store.db.write("CREATE CONSTRAINT block_cursor FOR (d:Discussion) REQUIRE d.cursor IS UNIQUE")
        do {
            try await repo.importSeed(revised, starter: changed, batchSize: 1)
            XCTFail("The final transaction should roll back")
        } catch RelateError.engine(let error) where error.isConstraintViolation {}
        let prior = try await repo.thread(id: 12)
        XCTAssertEqual(prior?.episodes, [item])
        let published = try await EpisodeRepository(store: store).publishedRevision()
        XCTAssertEqual(published?.id, starter.revision)
        try await store.db.write("DROP CONSTRAINT block_cursor")
        try await repo.importSeed(revised, starter: changed, batchSize: 1)
        let retried = try await repo.thread(id: 12)
        XCTAssertEqual(retried?.episodes, [correction])

        _ = try await store.load(catalog: catalog + Data([10]))
        let stale = try await repo.thread(id: 12)
        XCTAssertNil(stale)
        let page = try await EpisodeRepository(store: store).page(showID: show)
        XCTAssertEqual(page.episodes, [ordinary])
    }

    func testRejectMixedAndUnknownSeedVersions() {
        for extensionFields in [#""format":3"#, #""episodeMentions":[]"#,
                                #""format":2,"episodeMentions":[],"references":[],"catalogSHA256":"x","starterSHA256":"y""#] {
            let data = Data("""
                {"story":50876124,"revision":"x","posts":[],"mentions":[],\(extensionFields)}
                """.utf8)
            XCTAssertThrowsError(try JSONDecoder().decode(DiscussionRepository.Seed.self, from: data))
        }
    }

    func testInterruptedRevisionPurgesEvidenceAndPreservesListeningState() async throws {
        let url = try temporaryStore()
        let original = try await DiscussionRepository.Seed.bundled()
        var replacement = original
        replacement.revision = "withdrawn"
        replacement.posts[1].state = .deleted
        replacement.posts[2].state = .unavailable
        replacement.mentions = []
        replacement.references = nil
        var library = Library()
        library.following.insert(show)
        let item = episode("saved")
        library.records[item.id] = ListeningRecord(episode: item, position: 19, saved: true)
        library.queue.episodeIDs = [item.id]
        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog())
            let repo = DiscussionRepository(store: store)
            try await repo.importSeed(original, batchSize: 1)
            try await repo.importSeed(original)
            let edges = try await counts(store)
            XCTAssertEqual(edges, ["PART_OF": 7, "REPLY_TO": 6, "WROTE": 4, "MENTIONS": 3, "VERIFIED_FOR": 1])
            try await store.save(library, replacing: Library())
            try await store.db.write("""
                CREATE (:DiscussionData {revision: \(original.revision), context: 'derived from a withdrawn source'})
                """)
            let done = try await repo.importBatch(replacement, limit: 3)
            XCTAssertFalse(done)
            try await store.checkpoint()
        }
        do {
            let store = try await LibraryStore.open(at: url)
            let repo = DiscussionRepository(store: store)
            let current = try await repo.thread(id: 50876509)
            XCTAssertEqual(current?.post.context, "A listener suggests a pair of shows.")
            XCTAssertEqual(current?.mentions.map(\.stance), ["positive", "neutral"])
            XCTAssertEqual(current?.mentions.first?.method, "title")
            XCTAssertEqual(current?.mentions.first?.end, 8)
            let first = try await repo.replies(to: 50876509, limit: 1)
            XCTAssertEqual(first.map(\.id), [50877348])
            let next = try await repo.replies(to: 50876509, after: 0, limit: 1)
            XCTAssertEqual(next.map(\.id), [15])
            try await repo.importSeed(replacement, batchSize: 2)
        }
        let store = try await LibraryStore.open(at: url)
        let repo = DiscussionRepository(store: store)
        try await repo.importSeed(replacement)
        let deleted = try await repo.thread(id: 50876509)
        XCTAssertEqual(deleted?.post.state, .deleted)
        XCTAssertNil(deleted?.post.author)
        let positions = try await store.db.read("MATCH (n:Post) RETURN n.id AS id ORDER BY n.id")
        XCTAssertEqual(try positions.map { try $0.get("id", as: Int.self) }, original.posts.map(\.id).sorted())
        let edges = try await counts(store)
        XCTAssertEqual(edges, ["PART_OF": 7, "REPLY_TO": 6, "WROTE": 2, "PUBLISHED": 1, "CONTAINS": 1])
        let stale = try await store.db.read("""
            MATCH (n:DiscussionData) WHERE n.context IS NOT NULL OR n.revision <> \(replacement.revision)
            RETURN n LIMIT 1
            """)
        XCTAssertTrue(stale.isEmpty)
        let (_, restored) = try await store.load(catalog: catalog())
        XCTAssertEqual(restored, library)
    }

    func testPendingReferenceResolvesOnPublisherChangeThenDisappears() async throws {
        try await checkWithdrawal(beforeRefresh: false)
    }

    func testWithdrawnPendingReferenceCannotReappearOnPublisherChange() async throws {
        try await checkWithdrawal(beforeRefresh: true)
    }

    private func checkWithdrawal(beforeRefresh: Bool) async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (catalog, _) = try await store.load(catalog: catalog())
        let acquired = try XCTUnwrap(catalog.first { $0.id == show })
        let repo = DiscussionRepository(store: store)
        let seed = try await DiscussionRepository.Seed.bundled()
        let target = try XCTUnwrap(seed.references?.first?.episodeID)
        try await repo.importSeed(seed)
        let pending = try await repo.thread(id: 50877348)
        XCTAssertEqual(pending?.episodes, [])
        var removed = seed
        removed.revision = "without-reference"
        removed.references = nil
        if beforeRefresh { try await repo.importSeed(removed) }
        let update = try await FeedRefresh().refresh(acquired, in: EpisodeRepository(store: store))
        XCTAssertEqual(update.changed.map(\.id), [target])
        let after = try await repo.thread(id: 50877348)
        XCTAssertEqual(after?.episodes.map(\.id), beforeRefresh ? [] : [target])
        let source = try await repo.source(show: acquired, episodeID: target)
        XCTAssertEqual(source.isEpisode, !beforeRefresh)
        XCTAssertEqual(source.id, beforeRefresh ? acquired.commentID : 50877348)
        if !beforeRefresh { try await repo.importSeed(removed) }
        let edges = try await counts(store)
        XCTAssertNil(edges["VERIFIED_FOR"])
        XCTAssertNil(edges["REFERS_TO"])
        let fallback = try await repo.source(show: acquired, episodeID: target)
        XCTAssertFalse(fallback.isEpisode)
        XCTAssertEqual(fallback.id, acquired.commentID)
    }

    func testUnverifiedAndUnmatchedRowsCannotCreateDestinations() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, _) = try await store.load(catalog: catalog())
        let repo = DiscussionRepository(store: store)
        var seed = try await DiscussionRepository.Seed.bundled()
        seed.references?[0].verified = false
        seed.mentions[0].show = "unknown"
        let starter = try await EpisodeRepository.Seed.bundled()
        try await EpisodeRepository(store: store).importSeed(XCTUnwrap(starter))
        try await repo.importSeed(seed)
        let current = try await repo.thread(id: 50876509)
        XCTAssertEqual(current?.mentions.map(\.show), ["394775318"])
        XCTAssertNil(current?.post.context)
        let reply = try await repo.thread(id: 50877348)
        XCTAssertEqual(reply?.episodes, [])
        let (active, _) = try await store.load(catalog: catalog())
        XCTAssertEqual(active, shows)
    }

    func testVerifiedStarterAppearsWithThePublicationAndDoesNotDuplicate() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let starter = try await EpisodeRepository.Seed.bundled()
        try await EpisodeRepository(store: store).importSeed(XCTUnwrap(starter))
        let repo = DiscussionRepository(store: store)
        let seed = try await DiscussionRepository.Seed.bundled()
        let published = try await repo.importBatch(seed, limit: 64)
        XCTAssertTrue(published)
        let thread = try await repo.thread(id: 50877348)
        XCTAssertEqual(thread?.episodes, starter?.episodes)
        try await repo.importSeed(seed)
        let edges = try await counts(store)
        XCTAssertEqual(edges["REFERS_TO"], 1)
    }

    func testAuditedReleaseSeedHasPositionsWithoutUnapprovedTextOrLinks() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, _) = try await store.load(catalog: catalog("Catalog"))
        let repo = DiscussionRepository(store: store)
        let seed = try await DiscussionRepository.Seed.bundled(services: AppServices(environment: [:]))
        try await repo.importSeed(seed)
        let edges = try await counts(store)
        XCTAssertEqual(edges, ["PART_OF": 455, "REPLY_TO": 454, "WROTE": 455, "MENTIONS": 518])
        XCTAssertTrue(seed.mentions.allSatisfy { $0.context == nil })
        let ranked = try await repo.recommendations(for: show)
        XCTAssertEqual(ranked.first?.id, "173001861")
        XCTAssertEqual(ranked.first?.supporters, [
            .init(id: 2, seedPosts: [50876509], candidatePosts: [50876509]),
            .init(id: 7, seedPosts: [50877348], candidatePosts: [50877348])
        ])
        let authors = try await store.db.read("MATCH (u:HNUser) RETURN count(u) AS total")
        XCTAssertEqual(try authors.first?.get("total", as: Int.self), 357)
        let acquired = try XCTUnwrap(shows.first { $0.id == show })
        let source = try await repo.source(show: acquired)
        XCTAssertEqual(source.id, 50876509)
        let current = try await repo.thread(id: source.id)
        XCTAssertEqual(current?.post.parent, seed.story)
        XCTAssertNil(current?.post.context)
        let replies = try await repo.replies(to: source.id)
        XCTAssertTrue(replies.contains { $0.id == 50877348 })
        let root = try await repo.replies(to: seed.story, limit: 1000)
        XCTAssertEqual(root.count, 100)
    }
}
