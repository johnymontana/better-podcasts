import Relate
import XCTest
@testable import RelatedPodcasts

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

    func episodeFixture(_ mode: String, feed: String = "normal") -> AppServices {
        let services = AppServices(environment: ["BP_TEST_MODE": "fixtures", "BP_TEST_LIBRARY": UUID().uuidString,
                                                 "BP_TEST_DISCUSSION": mode, "BP_TEST_FEED": feed])
        addTeardownBlock {
            services.preferences.removePersistentDomain(forName: services.sessionID)
            if let folder = services.databaseURL?.deletingLastPathComponent() {
                try? FileManager.default.removeItem(at: folder)
            }
        }
        return services
    }
}

final class DiscussionRepositoryTests: EpisodeFixtureTests {
    func testThreadPagesFollowSiblingOrderWithoutDuplicatesAndExpireOnPublication() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let repo = DiscussionRepository(store: store)
        var seed = try await DiscussionRepository.Seed.bundled()
        let parent = 50876509
        for ordinal in (2...40).reversed() {
            seed.posts.append(.init(id: 100 + ordinal, parent: parent, ordinal: ordinal, created: nil, state: .present))
        }
        try await repo.importSeed(seed)
        let first = try await repo.threadPage(id: parent)
        XCTAssertEqual(first.replies.count, 20)
        XCTAssertEqual(first.replies.first?.context, "A reply mentions the ferry episode.")
        XCTAssertEqual(first.replies[1].state, .unavailable)
        let cursor = try XCTUnwrap(first.next)
        let second = try await repo.threadPage(id: parent, after: cursor)
        XCTAssertEqual(second.replies.count, 20)
        let third = try await repo.threadPage(id: parent, after: XCTUnwrap(second.next))
        XCTAssertNil(third.next)
        let replies = first.replies + second.replies + third.replies
        XCTAssertEqual(replies.map(\.ordinal), Array(0...40))
        XCTAssertEqual(Set(replies.map(\.id)).count, 41)
        do {
            _ = try await repo.threadPage(id: seed.story, after: cursor)
            XCTFail("A continuation belongs to one parent")
        } catch is EpisodeRepository.ExpiredCursor {}
        seed.revision = "replacement"
        try await repo.importSeed(seed)
        do {
            _ = try await repo.threadPage(id: parent, after: cursor)
            XCTFail("A replacement invalidates the previous continuation")
        } catch is EpisodeRepository.ExpiredCursor {}
    }

    @MainActor
    func testThreadPageRejectsCommittedFeedWhilePublicationLags() async throws {
        let app = AppModel(services: episodeFixture("episodes"))
        await app.load()
        let repo = try XCTUnwrap(app.discussion)
        let root = DiscussionRepository.story
        let first = try await repo.threadPage(id: root, limit: 1)
        try await repo.store.db.write("MATCH (s:Player) SET s.feedRevision = 'committed'")
        XCTAssertEqual(first.revision, app.discussionVersion)
        do {
            _ = try await app.readThread(id: root, after: nil)
            XCTFail("The returned page must match the requested publication")
        } catch is EpisodeRepository.ExpiredCursor {}
        do {
            _ = try await app.readThread(id: root, after: XCTUnwrap(first.next))
            XCTFail("A feed change must also invalidate reply continuations")
        } catch is EpisodeRepository.ExpiredCursor {}
        try await repo.store.updatePublication()
        let current = try await app.readThread(id: root, after: nil)
        XCTAssertEqual(current.revision.feed, "committed")
    }

    @MainActor
    func testSourcesRejectUnpublishedRevisionAndMismatchedStarter() async throws {
        let app = AppModel(services: episodeFixture("episodes"))
        await app.load()
        let repo = try XCTUnwrap(app.discussion)
        let atlas = try XCTUnwrap(app.shows["atlas"])
        let collection = try await repo.mentionedEpisodes()
        let id = try XCTUnwrap(collection.items.first?.episode?.id)
        try await repo.store.db.write("MATCH (s:Player) SET s.feedRevision = 'committed'")
        let committed = try await repo.sources(show: atlas, episodeID: id)
        XCTAssertEqual(committed.revision.feed, "committed")
        XCTAssertEqual(committed.items.map(\.id), [2, 3])
        let showOnly = try await repo.sources(show: atlas)
        XCTAssertEqual(showOnly.revision, committed.revision)
        XCTAssertEqual(showOnly.items.map(\.id), [atlas.commentID])
        XCTAssertNil(showOnly.items.first?.certainty)
        XCTAssertEqual(app.discussionVersion, collection.revision)
        XCTAssertNotEqual(committed.revision, app.discussionVersion)
        do {
            _ = try await app.readSources(show: atlas, episodeID: id)
            XCTFail("A source must belong to the visible publication")
        } catch is EpisodeRepository.ExpiredCursor {}
        try await repo.store.updatePublication()
        let visible = try await app.readSources(show: atlas, episodeID: id)
        XCTAssertEqual(visible.revision, committed.revision)
        XCTAssertEqual(visible.items.map(\.id), [2, 3])
        try await repo.store.db.write("MATCH (s:Player) SET s.discussionStarter = 'mismatch'")
        do {
            _ = try await repo.sources(show: atlas, episodeID: id)
            XCTFail("Uncoupled evidence cannot supply an episode source")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadCorruptFile)
        }
    }

    @MainActor
    func testThreadReadDuringWithdrawalIsConsistentAndDiscardedBeforeDisplay() async throws {
        let app = AppModel(services: episodeFixture("episodes"))
        await app.load()
        let repo = try XCTUnwrap(app.discussion)
        let original = try XCTUnwrap(app.discussionVersion)
        let services = episodeFixture("withdrawal")
        let replacement = try await DiscussionRepository.Seed.bundled(services: services)
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        let started = AsyncStream.makeStream(of: Void.self)
        let committed = DispatchSemaphore(value: 0)
        let writer = Task {
            defer { committed.signal() }
            for await _ in started.stream {
                while try await !repo.importBatch(replacement, starter: starter, limit: 64) {}
                break
            }
        }
        defer { started.continuation.finish() }
        do {
            _ = try await app.readDiscussion { reader in
                let old = try await reader.store.db.read { tx in
                    // Pause Relate's reader queue after pinning the revision, then
                    // read the entire page while the new publication is already live.
                    let revision = try LibraryStore.Revision(in: tx)
                    started.continuation.yield()
                    XCTAssertEqual(committed.wait(timeout: .now() + 10), .success)
                    return try DiscussionRepository.threadPage(id: 2, after: nil, limit: 20, revision: revision, in: tx)
                }
                XCTAssertEqual(old.revision, original)
                XCTAssertEqual(old.thread?.post.state, .present)
                XCTAssertEqual(old.thread?.mentions.map(\.show), ["atlas"])
                XCTAssertEqual(old.thread?.associations.map(\.primary.id), [2, 2])
                XCTAssertEqual(old.replies.map(\.id), [3])
                XCTAssertEqual(old.replies.first?.author, 3)
                return old
            }
            XCTFail("A page from the old snapshot cannot reach the new thread")
        } catch is CancellationError {}
        try await writer.value
        let current = try await app.readThread(id: 2, after: nil)
        XCTAssertEqual(current.revision.discussion, replacement.revision)
        XCTAssertEqual(current.thread?.post.state, .deleted)
        XCTAssertEqual(current.thread?.mentions.count, 0)
        XCTAssertEqual(current.thread?.associations.count, 0)
        XCTAssertEqual(current.replies.map(\.id), [3])
        XCTAssertEqual(current.replies.first?.author, 2)
        let reply = try await app.readThread(id: 3, after: nil)
        XCTAssertEqual(reply.thread?.post.parent, 2)
        XCTAssertEqual(reply.thread?.associations.count, 0)
    }

    func testGeneratedCollectionBothDirectionsAndWithdrawalOnReopen() async throws {
        let url = try temporaryStore()
        let services = episodeFixture("episodes")
        let catalog = try await services.catalogData()
        let seed = try await DiscussionRepository.Seed.bundled(services: services)
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        let withdrawn = episodeFixture("withdrawal")
        let replacement = try await DiscussionRepository.Seed.bundled(services: withdrawn)
        let nextStarter = try await EpisodeRepository.Seed.bundled(services: withdrawn)
        let mixed: Episode
        do {
            let store = try await LibraryStore.open(at: url)
            let (shows, _) = try await store.load(catalog: catalog)
            let atlas = try XCTUnwrap(shows.first { $0.id == "atlas" })
            let port = try XCTUnwrap(shows.first { $0.id == "port" })
            let repo = DiscussionRepository(store: store)
            try await repo.importSeed(seed, starter: starter, batchSize: 1)
            let collection = try await repo.mentionedEpisodes()
            XCTAssertEqual(collection.revision.discussion, seed.revision)
            XCTAssertEqual(collection.revision.starter, starter?.revision)
            let items = collection.items
            XCTAssertEqual(items.map(\.title), ["Lights at the harbor", "First trip of the day",
                "A vanished film", "Lights at the harbor", "Night crossing"])
            XCTAssertEqual(Set(items.map(\.id)).count, 5)
            XCTAssertEqual(items.map(\.id.show), ["atlas", "atlas", "port", "port", "atlas"])
            XCTAssertEqual(items.map(\.certainty), [.confirmed, .confirmed, .confirmed, .confirmed, .possible])
            XCTAssertEqual(items.map { $0.sources.map(\.id) }, [[2, 3], [2], [4], [4], [3]])
            XCTAssertEqual(items[1].published, Date(timeIntervalSince1970: 1735822800))
            XCTAssertNil(items[2].episode)
            XCTAssertEqual(items[2].id.target, "https://example.org/port/lost")
            mixed = try XCTUnwrap(items.first?.episode)
            let sources = try await repo.sources(show: atlas, episodeID: mixed.id).items
            XCTAssertEqual(sources.map(\.id), [2, 3])
            XCTAssertEqual(sources.map(\.certainty), [.confirmed, .possible])
            XCTAssertEqual(sources.last?.explanation, "The guest appeared twice.")
            let different = try await repo.sources(show: port, episodeID: mixed.id).items
            XCTAssertEqual(different.map(\.id), [4])
            XCTAssertNil(different.first?.certainty)
            let nested = try await repo.thread(id: 3)
            XCTAssertEqual(nested?.post.parent, 2)
            XCTAssertEqual(nested?.associations.map(\.id), [items[0].id, items[4].id])
            XCTAssertEqual(nested?.associations.map(\.certainty), [.possible, .possible])
            XCTAssertEqual(nested?.associations.flatMap(\.sources).map(\.id), [3, 3])
            XCTAssertEqual(nested?.episodes, [])
            let parent = try await repo.thread(id: 2)
            XCTAssertEqual(parent?.associations.map(\.id), [items[0].id, items[1].id])
            let unavailable = try await repo.thread(id: items[2].primary.id)
            XCTAssertEqual(unavailable?.associations.map(\.id), [items[2].id, items[3].id])
            let sourceOnly = try await repo.sources(show: port, episodeID: items[2].id.target).items
            XCTAssertEqual(sourceOnly.map(\.id), [port.commentID])
            XCTAssertNil(sourceOnly.first?.certainty)
            let possible = try XCTUnwrap(items.last?.episode)
            let tentative = try await repo.sources(show: atlas, episodeID: possible.id).items
            XCTAssertEqual(tentative.map(\.certainty), [.possible])
            XCTAssertEqual(tentative.first?.explanation, "The guest appeared twice.")
            let answers = try await repo.answerSources(show: "atlas", post: 3, term: "guest")
            XCTAssertTrue(answers.isEmpty)
            try await repo.importSeed(replacement, starter: nextStarter, batchSize: 1)
        }
        let store = try await LibraryStore.open(at: url)
        let repo = DiscussionRepository(store: store)
        let remaining = try await repo.mentionedEpisodes()
        XCTAssertEqual(remaining.revision.discussion, replacement.revision)
        XCTAssertEqual(remaining.items.map(\.id.show), ["port", "port"])
        let nested = try await repo.thread(id: 3)
        XCTAssertEqual(nested?.associations.count, 0)
        let (shows, _) = try await store.load(catalog: catalog)
        let fallback = try await repo.sources(show: XCTUnwrap(shows.first { $0.id == "atlas" }), episodeID: mixed.id)
        XCTAssertEqual(fallback.revision, remaining.revision)
        XCTAssertNil(fallback.items.first?.certainty)
    }

    @MainActor
    func testAppModelDiscardsStaleReadsAndPublisherRefreshKeepsUncertainty() async throws {
        let services = episodeFixture("episodes")
        let app = AppModel(services: services)
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertFalse(app.discussionFailed)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        let show = try XCTUnwrap(app.shows["atlas"])
        app.setOffline(false)
        do {
            _ = try await app.readDiscussion { repo in
                let previous = try await repo.mentionedEpisodes()
                XCTAssertEqual(previous.revision, app.discussionVersion)
                _ = try await app.refresh(show, manual: true)
                XCTAssertNotEqual(previous.revision, app.discussionVersion)
                return previous
            }
            XCTFail("A delayed collection cannot survive a publisher refresh")
        } catch is CancellationError {}
        let updated = try await app.readDiscussion { try await $0.mentionedEpisodes() }
        XCTAssertEqual(updated.items.first?.title, "Same publisher title")
        XCTAssertEqual(updated.items.last?.title, "Evening ferry")
        XCTAssertEqual(updated.items.last?.certainty, .possible)
        let servicesAfter = episodeFixture("withdrawal")
        let seed = try await DiscussionRepository.Seed.bundled(services: servicesAfter)
        let starter = try await EpisodeRepository.Seed.bundled(services: servicesAfter)
        do {
            _ = try await app.readDiscussion { repo in
                let previous = try await repo.mentionedEpisodes()
                try await repo.importSeed(seed, starter: starter)
                return previous
            }
            XCTFail("A delayed collection cannot survive withdrawal")
        } catch is CancellationError {}
        XCTAssertEqual(app.discussionRevision, seed.revision)
    }

    func testFirstQualifyingSourceOrdersLargeReview() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let catalog = try catalog()
        let (shows, _) = try await store.load(catalog: catalog)
        let acquired = try XCTUnwrap(shows.first { $0.id == show })
        let repo = DiscussionRepository(store: store)
        let targets = (100...200).map { episode("episode-\($0)") }
        let mixed = targets[0]
        let first = episode("z")
        let starter = try seed(targets + [first], addedListings: targets.count + 1)
        // An earlier possible clue must not move the mixed target before z.
        var entries = targets.reversed().map { reviewed($0) }
        entries += [reviewed(mixed, post: 11, possible: true), reviewed(first, post: 11)]
        let review = try reviewSeed("large", catalog: catalog, starter: starter, entries: entries)
        try await repo.importSeed(review, starter: starter)
        let collection = try await repo.mentionedEpisodes()
        XCTAssertEqual(collection.items.map(\.id.target), [first.id] + targets.map(\.id))
        XCTAssertEqual(collection.items[1].primary.id, 12)
        let nested = try await repo.thread(id: 12)
        XCTAssertEqual(nested?.associations.map(\.id.target), targets.map(\.id))
        let sources = try await repo.sources(show: acquired, episodeID: mixed.id).items
        XCTAssertEqual(sources.map(\.id), [11, 12])
        XCTAssertEqual(sources.map(\.certainty), [.possible, .confirmed])
    }

    @MainActor
    func testDiscussionOnlyWithdrawalDiscardsDelayedGuestDirectory() async throws {
        let services = episodeFixture("episodes", feed: "guests")
        let app = AppModel(services: services)
        await app.load()
        let prior = try XCTUnwrap(app.listingVersion)
        let follows = app.library.following
        let before = try await app.guestDirectory(topicID: nil)
        XCTAssertEqual(before.total, 9)
        XCTAssertEqual(before.credited, 2)
        XCTAssertEqual(before.guests.first?.shows, ["atlas", "port"])
        let filtered = try await app.guestDirectory(topicID: "arts")
        XCTAssertTrue(filtered.guests.isEmpty)
        do {
            _ = try await app.readListings { reader in
                let delayed = try await reader.guestDirectory()
                let guest = try XCTUnwrap(delayed.guests.first)
                XCTAssertTrue(guest.appearances.contains { $0.episode.title == "Night crossing" })
                try await app.withdrawGuestFixture()
                return delayed
            }
            XCTFail("A delayed guest directory cannot survive a withdrawn listing")
        } catch is CancellationError {}
        let current = try XCTUnwrap(app.listingVersion)
        XCTAssertEqual(current.starter, prior.starter)
        XCTAssertEqual(current.feed, prior.feed)
        XCTAssertNotEqual(current.discussion, prior.discussion)
        XCTAssertEqual(app.library.following, follows)
        let after = try await app.guestDirectory(topicID: nil)
        XCTAssertEqual(after.total, 8)
        XCTAssertEqual(after.credited, 1)
        XCTAssertTrue(after.guests.isEmpty)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    @MainActor
    func testDiscussionOnlyWithdrawalInvalidatesLocalPagesAndPendingSelections() async throws {
        let services = episodeFixture("episodes")
        let app = AppModel(services: services)
        await app.load()
        let repo = try XCTUnwrap(app.discussion)
        let prior = try XCTUnwrap(app.listingVersion)
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        var replacement = try await DiscussionRepository.Seed.bundled(services: services)
        replacement.revision += "-deleted"
        let parent = try XCTUnwrap(replacement.posts.firstIndex { $0.id == 2 })
        replacement.posts[parent].state = .deleted

        let pages = try await app.readListings { reader in
            [try await reader.discover(limit: 1), try await reader.page(showID: "atlas", limit: 1),
             try await reader.playlistPage(matching: "Atlas", limit: 1)]
        }
        let cursors = try pages.map { try XCTUnwrap($0.next) }
        let initial = try await app.readListings { try await $0.playlistPage(matching: "Atlas") }
        let night = try XCTUnwrap(initial.episodes.first { $0.title == "Night crossing" })
        let trip = try XCTUnwrap(initial.episodes.first { $0.title == "First trip of the day" })
        let other = try XCTUnwrap(initial.episodes.first { $0.title == "Undated episode 2" })
        let selected = [other.id, night.id, trip.id]
        do {
            _ = try await app.readListings { reader in
                let delayed = try await reader.discover(after: cursors[0])
                XCTAssertTrue(delayed.episodes.contains(night))
                try await repo.importSeed(replacement, starter: starter)
                return delayed
            }
            XCTFail("An old continuation cannot append a withdrawn episode")
        } catch is CancellationError {}
        let current = try XCTUnwrap(app.listingVersion)
        XCTAssertEqual(current.starter, prior.starter)
        XCTAssertEqual(current.feed, prior.feed)
        XCTAssertNotEqual(current.discussion, prior.discussion)
        for cursor in cursors {
            do {
                _ = try await app.readListings { reader in
                    switch cursor.scope {
                    case .discover: try await reader.discover(after: cursor)
                    case .show(let id, let filter): try await reader.page(showID: id, filter: filter, after: cursor)
                    case .playlist(let query): try await reader.playlistPage(matching: query, after: cursor)
                    }
                }
                XCTFail("Withdrawn listing cursor was accepted")
            } catch is EpisodeRepository.ExpiredCursor {}
        }
        let updated = try await app.readListings { reader in
            [try await reader.discover(), try await reader.page(showID: "atlas"),
             try await reader.playlistPage(matching: "Atlas")]
        }
        for page in updated {
            XCTAssertFalse(page.episodes.contains(night))
            XCTAssertTrue(page.episodes.contains(trip))
        }
        let retained = try await app.readListings { try await $0.playlistSelection(ids: selected) }
        XCTAssertEqual(retained, [other, trip])
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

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
        // The post's earlier possible match stays ahead of its confirmed unavailable listing.
        let thread = try await discussion.thread(id: 11)
        XCTAssertEqual(thread?.associations.map(\.id.target), [target.id, unavailable.publisher])
        XCTAssertEqual(thread?.associations.map(\.certainty), [.possible, .confirmed])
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
            let first = try await repo.threadPage(id: 50876509, limit: 1)
            let current = first.thread
            XCTAssertEqual(current?.post.context, "A listener suggests a pair of shows.")
            XCTAssertEqual(current?.mentions.map(\.stance), ["positive", "neutral"])
            XCTAssertEqual(current?.mentions.first?.method, "title")
            XCTAssertEqual(current?.mentions.first?.end, 8)
            XCTAssertEqual(first.replies.map(\.id), [50877348])
            let next = try await repo.threadPage(id: 50876509, after: XCTUnwrap(first.next), limit: 1).replies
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
        let collection = try await repo.mentionedEpisodes()
        XCTAssertEqual(collection.items.first?.primary.created, 1797168160)
        XCTAssertEqual(collection.items.first?.primary.context, "A reply mentions the ferry episode.")
        try await repo.importSeed(seed)
        let edges = try await counts(store)
        XCTAssertEqual(edges["REFERS_TO"], 1)
    }

    func testAuditedReleaseSeedLinksOnlyConfirmedListedReferences() async throws {
        let services = AppServices(environment: [:])
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, _) = try await store.load(catalog: catalog("Catalog"))
        let repo = DiscussionRepository(store: store)
        let seed = try await DiscussionRepository.Seed.bundled(services: services)
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        try await repo.importSeed(seed, starter: starter)

        let edges = try await counts(store)
        XCTAssertEqual(edges, ["PART_OF": 518, "REPLY_TO": 517, "WROTE": 518, "MENTIONS": 551,
                               "PUBLISHED": 977, "EPISODE_MENTION": 101, "VERIFIED_FOR": 53, "REFERS_TO": 53])
        XCTAssertTrue(seed.posts.allSatisfy { $0.context == nil })
        XCTAssertTrue(seed.mentions.allSatisfy { $0.context == nil })
        let authors = try await store.db.read("MATCH (u:HNUser) RETURN count(u) AS total")
        XCTAssertEqual(try authors.first?.get("total", as: Int.self), 401)

        // Every verified edge must agree with the approved post, show and recording.
        let verified = try await store.db.read("""
            MATCH (n:Post)-[v:VERIFIED_FOR]->(p:Podcast)-[:PUBLISHED]->(e:Episode)<-[:REFERS_TO]-(n)
            WHERE v.episodeID = e.id
            RETURN n.id AS post, p.id AS show, e.id AS episode
            """)
        let expected = try XCTUnwrap(seed.episodeMentions).filter { $0.certainty == .confirmed && $0.listing == .listed }
        let actualLinks = try verified.map { row in
            try [String(row.get("post", as: Int.self)), row.get("show"), row.get("episode")]
        }
        let approvedLinks = try expected.map { [String($0.post), $0.show, try XCTUnwrap($0.episodeID)] }
        XCTAssertEqual(Set(actualLinks).count, 53)
        XCTAssertEqual(Set(actualLinks), Set(approvedLinks))

        let collection = try await repo.mentionedEpisodes()
        XCTAssertEqual(collection.revision.discussion, seed.revision)
        XCTAssertEqual(collection.revision.starter, starter?.revision)
        XCTAssertEqual(Set(collection.items.map(\.id)).count, 98)
        let confirmed = collection.items.filter { $0.certainty == .confirmed }
        let possible = collection.items.filter { $0.certainty == .possible }
        XCTAssertEqual(confirmed.count, 53)
        XCTAssertEqual(possible.count, 45)
        XCTAssertEqual(confirmed.compactMap(\.episode).count, 50)
        XCTAssertEqual(possible.compactMap(\.episode).count, 42)
        XCTAssertEqual(confirmed.flatMap(\.sources).count, 56)
        XCTAssertEqual(possible.flatMap(\.sources).count, 45)
        XCTAssertEqual(Set(collection.items.flatMap(\.sources).map(\.id)).count, 59)
        XCTAssertTrue(possible.allSatisfy { $0.primary.explanation?.isEmpty == false })

        let acquired = try XCTUnwrap(shows.first { $0.id == show })
        let visa = "38dfc25e9a08dccf6566c807276580c9519a7a11d9422b5855cb189ce27ff3f3"
        let listing = try XCTUnwrap(confirmed.first { $0.episode?.id == visa })
        XCTAssertEqual(listing.id.show, show)
        XCTAssertEqual(listing.title, "How Visa built its payment network")
        XCTAssertEqual(listing.primary.id, 50877348)
        let sources = try await repo.sources(show: acquired, episodeID: visa).items
        XCTAssertEqual(sources.map(\.id), [50877348])
        XCTAssertEqual(sources.map(\.certainty), [.confirmed])
        let reply = try await repo.thread(id: 50877348)
        XCTAssertEqual(reply?.post.parent, 50876509)
        XCTAssertEqual(reply?.associations.map(\.id), [listing.id])
        XCTAssertEqual(reply?.episodes.map(\.id), [visa])
    }

    func testDecember14SeedHasPositionsWithoutUnapprovedTextOrLinks() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, _) = try await store.load(catalog: catalog("Catalog"))
        let repo = DiscussionRepository(store: store)
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "December14", withExtension: "json"))
        let seed = try JSONDecoder().decode(DiscussionRepository.Seed.self, from: Data(contentsOf: file))
        try await repo.importSeed(seed)
        let edges = try await counts(store)
        XCTAssertEqual(edges, ["PART_OF": 455, "REPLY_TO": 454, "WROTE": 455, "MENTIONS": 518])
        XCTAssertTrue(seed.mentions.allSatisfy { $0.context == nil })
        let empty = try await repo.mentionedEpisodes()
        XCTAssertTrue(empty.items.isEmpty)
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
        XCTAssertTrue(source.positionsOnly)
        let page = try await repo.threadPage(id: source.id)
        let current = page.thread
        XCTAssertEqual(current?.post.parent, seed.story)
        XCTAssertNil(current?.post.context)
        XCTAssertTrue(page.replies.contains { $0.id == 50877348 })
        let root = try await repo.threadPage(id: seed.story, limit: 1000).replies
        XCTAssertEqual(root.count, 100)
    }
}
