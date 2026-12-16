import Relate
import XCTest
@testable import BetterPodcasts

final class TopicGraphTests: EpisodeFixtureTests {
    func testInterruptedRebuildReplacesEdgesAcrossCatalogBatches() async throws {
        let url = try temporaryStore()
        let catalog = try catalog("Catalog")
        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog)
            // Simulate a stopped rebuild before its completion marker.
            try await store.db.write("MATCH (s:Player) REMOVE s.taxonomy")
            try await store.checkpoint()
        }
        let store = try await LibraryStore.open(at: url)
        let (shows, _) = try await store.load(catalog: catalog)
        let linked = try await store.db.read("MATCH (p:Podcast)-[:ABOUT]->(:Topic) RETURN p.id AS id")
        XCTAssertEqual(try linked.map { try $0.get("id", as: String.self) }.sorted(), shows.map(\.id).sorted())
    }

    func testRenameAndRetirementOnReopenedLibrary() async throws {
        let url = try temporaryStore()
        let original = try catalog()
        let renamed = Topic(id: "business", label: "Commerce", aliases: ["Business", "Trade"])
        let revised = TopicTaxonomy(revision: 2, topics: [renamed], episodeTags: [:])
        let cursor: EpisodeRepository.Cursor
        let ferry: Episode
        do {
            let store = try await LibraryStore.open(at: url)
            let (shows, empty) = try await store.load(catalog: original)
            let acquired = try XCTUnwrap(shows.first { $0.id == show })
            let repository = EpisodeRepository(store: store)
            let entries = try await FeedClient(response: .topics).episodes(for: acquired)
            ferry = try XCTUnwrap(entries.first)
            let seed = try seed([episode("older"), ferry])
            try await repository.importSeed(seed)
            try await repository.importSeed(seed)
            _ = try await repository.publish(entries, for: acquired, status: FeedStatus(checked: .now))
            var edits = empty
            edits.remember(ferry)
            edits.records[ferry.id]?.position = 21.25
            edits.queue.episodeIDs = [ferry.id]
            try await store.save(edits, replacing: empty)
            let page = try await repository.discover(limit: 1)
            cursor = try XCTUnwrap(page.next)
            try await store.checkpoint()
        }

        for taxonomy in [TopicTaxonomy.reviewed, revised, revised] {
            let store = try await LibraryStore.open(at: url, taxonomy: taxonomy)
            _ = try await store.load(catalog: original)
            let (shows, state) = try await store.load(catalog: original)
            XCTAssertEqual(shows.count, 2)
            XCTAssertEqual(state.records[ferry.id]?.position, 21.25)
            XCTAssertEqual(state.queue.episodeIDs, [ferry.id])
            let repository = EpisodeRepository(store: store)
            let evidence = try await repository.topics(for: ferry.id)
            let options = await store.selectableTopics()
            let business = try await repository.discover(topicID: "business")
            let science = try await repository.discover(topicID: "science")
            let edges = try await store.db.read("""
                MATCH ()-[r:ABOUT]->(t:Topic)
                RETURN r.source AS origin, r.revision AS revision, t.revision AS version, t.source AS editor
                """)
            for edge in edges {
                XCTAssertEqual(try edge.get("revision", as: Int.self), taxonomy.revision)
                XCTAssertEqual(try edge.get("version", as: Int.self), taxonomy.revision)
                XCTAssertEqual(try edge.get("editor", as: String.self), "editorial")
            }
            let sources = try edges.map { try $0.get("origin", as: String.self) }.sorted()
            if taxonomy.revision == 1 {
                XCTAssertEqual(sources, ["Episode.category", "Podcast.category", "Podcast.category"])
                XCTAssertEqual(options.map(\.id), ["arts", "business", "science"])
                XCTAssertEqual(science.episodes, [ferry])
                XCTAssertEqual(business.episodes.map(\.id), ["older"])
                XCTAssertEqual(evidence.map(\.inherited), [false])
                XCTAssertEqual(evidence.map(\.source), ["Episode.category"])
            } else {
                XCTAssertEqual(sources, ["Podcast.category"])
                XCTAssertEqual(options, [renamed])
                XCTAssertEqual(taxonomy.topic(named: "Trade"), renamed)
                XCTAssertEqual(taxonomy.topic(named: "Business"), renamed)
                XCTAssertEqual(evidence, [TopicEvidence(topic: renamed, source: "Podcast.category", inherited: true)])
                XCTAssertEqual(business.episodes.map(\.id), [ferry.id, "older"])
                XCTAssertTrue(science.episodes.isEmpty)
                let vocabulary = try await store.db.read("MATCH (t:Topic) RETURN t.label AS label")
                XCTAssertEqual(try vocabulary.map { try $0.get("label", as: String.self) }, ["Commerce"])
                do {
                    _ = try await repository.discover(after: cursor)
                    XCTFail("A taxonomy change must invalidate the cursor")
                } catch is EpisodeRepository.ExpiredCursor {}
            }
            try await store.checkpoint()
        }
    }

    func testReviewedTopicsOutsideTheFeedWindowSurviveCorrectionsAndRebuild() async throws {
        let url = try temporaryStore()
        let catalog = try catalog()
        // The added Acquired listing from item 50877348, with synthetic publisher data.
        var visa = episode("38dfc25e9a08dccf6566c807276580c9519a7a11d9422b5855cb189ce27ff3f3",
                           title: "How Visa built its payment network")
        var possible = episode("possible")
        let starter = try seed([visa, possible], addedListings: 2)
        let review = try reviewSeed("both", catalog: catalog, starter: starter,
                                    entries: [reviewed(visa), reviewed(possible, possible: true)])

        func assertDirect(_ repo: EpisodeRepository, _ item: Episode, _ topic: String,
                          alsoMatching: [String] = []) async throws {
            let evidence = try await repo.topics(for: item.id)
            XCTAssertEqual(evidence.map(\.topic.id), [topic])
            XCTAssertEqual(evidence.map(\.source), ["Episode.category"])
            XCTAssertEqual(evidence.map(\.inherited), [false])
            let matches = try await repo.discover(topicID: topic)
            XCTAssertEqual(matches.episodes.map(\.id), alsoMatching + [item.id])
        }

        do {
            let store = try await LibraryStore.open(at: url)
            let (shows, _) = try await store.load(catalog: catalog)
            let acquired = try XCTUnwrap(shows.first { $0.id == show })
            let repo = EpisodeRepository(store: store)
            try await DiscussionRepository(store: store).importSeed(review, starter: starter)
            let newer = (0..<100).map { episode("new\($0)", time: 200) }
            visa.publisherTags = ["Science"]
            possible.publisherTags = ["Tech", "Technology"]
            var update = try await repo.publish(newer + [visa, possible], for: acquired, status: FeedStatus(checked: .now))
            try await assertDirect(repo, visa, "science")
            try await assertDirect(repo, possible, "technology")
            let business = try await repo.discover(topicID: "business", limit: 100)
            XCTAssertEqual(business.episodes.count, 100)
            XCTAssertNil(business.next)

            visa.publisherTags = ["History"]
            update = try await repo.publish([visa], for: acquired, status: update.status)
            let old = try await repo.discover(topicID: "science")
            XCTAssertTrue(old.episodes.isEmpty)
            try await assertDirect(repo, visa, "history")
            visa.publisherTags = ["Unknown"]
            update = try await repo.publish([visa], for: acquired, status: update.status)
            let inherited = try await repo.topics(for: visa.id)
            XCTAssertEqual(inherited.map(\.topic.id), ["business"])
            XCTAssertEqual(inherited.map(\.inherited), [true])
            let history = try await repo.discover(topicID: "history")
            XCTAssertTrue(history.episodes.isEmpty)

            visa.publisherTags = ["History"]
            var newest = episode("newest", time: 300)
            newest.publisherTags = ["Technology"]
            _ = try await repo.publish([newest, visa], for: acquired, status: update.status)
            try await store.checkpoint()
        }

        // A different catalog digest invalidates the discussion before the topic rebuild.
        let changed = catalog + Data("\n".utf8)
        let replacement = try reviewSeed("replacement", catalog: changed, starter: starter,
                                         entries: [reviewed(visa), reviewed(possible, possible: true)])
        func assertHidden(_ store: LibraryStore) async throws {
            let repo = EpisodeRepository(store: store)
            let options = await store.selectableTopics()
            XCTAssertEqual(options.map(\.id), ["arts", "business", "technology"])
            for id in [visa.id, possible.id] {
                let evidence = try await repo.topics(for: id)
                XCTAssertTrue(evidence.isEmpty)
            }
            let history = try await repo.discover(topicID: "history")
            XCTAssertTrue(history.episodes.isEmpty)
            let technology = try await repo.discover(topicID: "technology")
            XCTAssertEqual(technology.episodes.map(\.id), ["newest"])
            let remaining = try await repo.discover(limit: 100)
            XCTAssertEqual(remaining.episodes.count, 100)
            XCTAssertNil(remaining.next)
        }

        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog)
            let repo = EpisodeRepository(store: store)
            let discussion = DiscussionRepository(store: store)
            try await assertDirect(repo, visa, "history")
            _ = try await store.load(catalog: changed)
            try await assertHidden(store)
            // Stage the first of two associations without publishing it.
            let published = try await discussion.importBatch(replacement, starter: starter,
                                                             limit: replacement.posts.count + replacement.mentions.count + 1)
            XCTAssertFalse(published)
            try await assertHidden(store)
            try await discussion.importSeed(replacement, starter: starter)
            let retained = try await store.db.read("MATCH (e:Episode) WHERE e.inFeed = false RETURN e.id AS id")
            XCTAssertEqual(try Set(retained.map { try $0.get("id", as: String.self) }), [visa.id, possible.id])
            let mentions = try await discussion.mentionedEpisodes()
            XCTAssertEqual(mentions.items.map(\.certainty), [.confirmed, .possible])
            try await assertDirect(repo, visa, "history")
            try await assertDirect(repo, possible, "technology", alsoMatching: ["newest"])
            let options = await store.selectableTopics()
            XCTAssertEqual(options.map(\.id), ["arts", "business", "history", "technology"])

            let withdrawn = try reviewSeed("none", catalog: changed, starter: starter, entries: [])
            try await discussion.importSeed(withdrawn, starter: starter)
            try await assertHidden(store)
            try await store.checkpoint()
        }
        let reopened = try await LibraryStore.open(at: url)
        _ = try await reopened.load(catalog: changed)
        try await assertHidden(reopened)
    }

    @MainActor
    func testTopicChoicesFollowReviewPublicationAndLocalRetryWithSameStarter() async throws {
        let services = episodeFixture("episodes")
        let path = try XCTUnwrap(services.databaseURL)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let seed = try await EpisodeRepository.Seed.bundled(services: services)
        let starter = try XCTUnwrap(seed)
        let review = try await DiscussionRepository.Seed.bundled(services: services)
        var withdrawn = review
        withdrawn.revision = "withdrawn"
        withdrawn.episodeMentions = []
        var target = try XCTUnwrap(starter.episodes.first { $0.title == "Night crossing" })
        target.publisherTags = ["Science"]
        do {
            let store = try await LibraryStore.open(at: path)
            let (shows, _) = try await store.load(catalog: catalog(services.catalogName))
            let show = try XCTUnwrap(shows.first { $0.id == target.showID })
            let discussion = DiscussionRepository(store: store)
            try await discussion.importSeed(review, starter: starter)
            let newer = (0..<100).map { episode("new\($0)", showID: show.id) }
            _ = try await EpisodeRepository(store: store).publish(newer + [target], for: show, status: FeedStatus())
            try await discussion.importSeed(withdrawn, starter: starter)
            try await store.checkpoint()
        }

        let app = AppModel(services: services)
        await app.load()
        let discussion = try XCTUnwrap(app.discussion)
        XCTAssertEqual(app.discussionRevision, review.revision)
        XCTAssertEqual(app.selectableTopics.map(\.id), ["science"])
        let delayed = try await discussion.store.db.write { tx in
            try discussion.store.capturePublication(in: tx)
        }
        try await discussion.importSeed(withdrawn, starter: starter)
        // A delivery suspended between commit and the main actor must not
        // restore either the withdrawn discussion or its last selectable topic.
        discussion.store.publication.install(delayed)
        XCTAssertEqual(app.discussionRevision, withdrawn.revision)
        XCTAssertTrue(app.selectableTopics.isEmpty)
        await app.prepareSnapshot()
        XCTAssertEqual(app.discussionRevision, review.revision)
        XCTAssertEqual(app.snapshot?.id, starter.revision)
        XCTAssertNil(app.feedRevision)
        XCTAssertEqual(app.selectableTopics.map(\.id), ["science"])
    }

    func testTagOnlyCorrectionsAndUnmappedPublisherValues() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, _) = try await store.load(catalog: catalog())
        let acquired = try XCTUnwrap(shows.first { $0.id == show })
        let repository = EpisodeRepository(store: store)
        let xml = """
            <feed><category term="History"/><entry><id>one</id><title>One</title>
            <category term="Tech"/><category term="Technology"/><category term="Science"/>
            <link rel="enclosure" href="/clip.m4a"/></entry></feed>
            """
        let entries = try FeedClient.parse(XMLParser(data: Data(xml.utf8)), for: acquired)
        var item = try XCTUnwrap(entries.first)
        var update = try await repository.publish(entries, for: acquired, status: FeedStatus(checked: .now))
        let direct = try await repository.topics(for: item.id)
        XCTAssertEqual(direct.map(\.topic.id), ["science", "technology"])
        XCTAssertFalse(direct.contains(where: \.inherited))
        let unchanged = try await repository.publish(entries, for: acquired, status: update.status)
        XCTAssertNil(unchanged.revision)
        item.publisherTags = ["Art", "Unreviewed"]
        update = try await repository.publish([item], for: acquired, status: unchanged.status)
        XCTAssertEqual(update.changed, [item])
        XCTAssertNotNil(update.revision)
        let matched = try await repository.discover(topicID: "business")
        XCTAssertEqual(matched.episodes, [item])
        let previous = try await repository.discover(topicID: "science")
        XCTAssertTrue(previous.episodes.isEmpty)
        let invalid = try await repository.discover(topicID: "Unreviewed")
        XCTAssertTrue(invalid.episodes.isEmpty)
        let inherited = try await repository.topics(for: item.id)
        XCTAssertEqual(inherited.map(\.inherited), [true])
        XCTAssertEqual(inherited.map(\.topic.id), ["business"])
        item.publisherTags = nil
        _ = try await repository.publish([item], for: acquired, status: update.status)
        let cleared = try await repository.episode(id: item.id)
        XCTAssertEqual(cleared, item)
    }

    func testUnknownCatalogValueAndInactiveShowsCannotCreateTopicsOrMembership() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let original = try catalog()
        let changed = String(decoding: original, as: UTF8.self).replacingOccurrences(of: "Business", with: "Unmapped")
        let (shows, _) = try await store.load(catalog: Data(changed.utf8))
        let acquired = try XCTUnwrap(shows.first { $0.id == show })
        XCTAssertEqual(acquired.category, "Unmapped")
        let repository = EpisodeRepository(store: store)
        let entries = try await FeedClient(response: .topics).episodes(for: acquired)
        _ = try await repository.publish(entries, for: acquired, status: FeedStatus(checked: .now))
        let topics = await store.selectableTopics()
        XCTAssertEqual(topics.map(\.id), ["arts", "science"])
        let (active, _) = try await store.load(catalog: Data("[]".utf8))
        XCTAssertTrue(active.isEmpty)
        let links = try await store.db.read("MATCH ()-[r:ABOUT]->(:Topic) RETURN r")
        XCTAssertTrue(links.isEmpty)
        let noShows = try await repository.discover(topicID: "science")
        XCTAssertTrue(noShows.episodes.isEmpty)
        let restored = try await store.load(catalog: original)
        XCTAssertEqual(restored.0.count, 2)
        let science = try await repository.discover(topicID: "science")
        XCTAssertEqual(science.episodes, entries)
    }
}
