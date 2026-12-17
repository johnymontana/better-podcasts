import Relate
import XCTest
@testable import RelatedPodcasts

class EpisodeFixtureTests: EpisodeSeedFixtures {
    let show = "1050462261"

    func catalog(_ name: String = "FixtureCatalog") throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "json")))
    }

    func episode(_ id: String, title: String? = nil, time: Double? = 100, showID: String? = nil) -> Episode {
        Episode(id: id, showID: showID ?? show, title: title ?? id, summary: "", audioURL: URL(string: "https://example.org/\(id)")!,
                published: time.map(Date.init(timeIntervalSince1970:)), duration: 75)
    }
}

class EpisodeSeedFixtures: XCTestCase {
    func seed(_ episodes: [Episode], day: String = "2026-12-10",
              addedListings: Int? = nil) throws -> EpisodeRepository.Seed {
        struct Document: Encodable {
            let format = 1
            let captured: String
            let episodes: [Episode]
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(Document(captured: day, episodes: episodes))
        let hash = data.sha256Hex
        return try EpisodeRepository.Seed(data: data, expectedHash: hash, addedListings: addedListings)
    }

    func reviewed(_ item: Episode, post: Int = 12, possible: Bool = false) -> DiscussionRepository.EpisodeMention {
        .init(post: post, start: 2, end: 6, show: item.showID,
              publisher: "https://example.org/episodes/\(item.id)", label: item.title,
              certainty: possible ? .possible : .confirmed, listing: .listed,
              parent: post == 12 ? 11 : nil, explanation: possible ? "There are two interviews." : nil,
              episodeID: item.id)
    }

    func reviewSeed(_ revision: String, catalog: Data, starter: EpisodeRepository.Seed,
                    entries: [DiscussionRepository.EpisodeMention]) throws -> DiscussionRepository.Seed {
        let rows = try JSONEncoder().encode(entries)
        let data = Data("""
            {"format":2,"story":50876124,"authorCount":3,"revision":"\(revision)",
             "catalogSHA256":"\(catalog.sha256Hex)","starterSHA256":"\(starter.revision)",
             "posts":[{"id":50876124,"state":"present","ordinal":0,"author":1},
                      {"id":11,"parent":50876124,"state":"present","ordinal":0,"author":2},
                      {"id":12,"parent":11,"state":"present","ordinal":0,"author":3}],
             "mentions":[{"post":11,"show":"1050462261","method":"title","start":1,"end":5,"stance":"neutral"}],
             "episodeMentions":\(String(decoding: rows, as: UTF8.self))}
            """.utf8)
        return try JSONDecoder().decode(DiscussionRepository.Seed.self, from: data)
    }
}

final class EpisodeRepositoryTests: EpisodeFixtureTests {
    func testJointUpgradeResumesAfterStarterAndReusesPublishedListings() async throws {
        let url = try temporaryStore()
        let catalog = try catalog()
        let old = try seed([episode("recent", time: 200), episode("older")])
        let target = episode("mentioned", time: 2)
        let starter = try seed([episode("recent", title: "Updated"), target], day: "2026-12-11", addedListings: 1)
        let review = try reviewSeed("new", catalog: catalog, starter: starter, entries: [reviewed(target)])
        let cursor: EpisodeRepository.Cursor
        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog)
            let episodes = EpisodeRepository(store: store)
            let discussion = DiscussionRepository(store: store)
            try await episodes.importSeed(old)
            try await discussion.importSeed(DiscussionRepository.Seed.bundled())
            let first = try await episodes.page(showID: show, limit: 1)
            cursor = try XCTUnwrap(first.next)
            let abandoned = try seed([episode("abandoned")], day: "2026-12-11", addedListings: 1)
            let other = try reviewSeed("abandoned", catalog: catalog, starter: abandoned,
                                       entries: [reviewed(abandoned.episodes[0])])
            let started = try await discussion.importBatch(other, starter: abandoned, limit: 1)
            XCTAssertFalse(started)
            for _ in starter.episodes {
                let done = try await discussion.importBatch(review, starter: starter, limit: 1)
                XCTAssertFalse(done)
            }
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await discussion.importSeed(review, starter: starter, batchSize: 1)
            }
            do {
                try await cancelled.value
                XCTFail("Cancellation must leave the old snapshot active")
            } catch is CancellationError {}
            let offsets = try await store.db.read("MATCH (s:Player) RETURN s.nextOffset AS cursor")
            XCTAssertEqual(try offsets.first?.get("cursor", as: Int.self), starter.episodes.count)
            let page = try await episodes.page(showID: show)
            XCTAssertEqual(page.episodes, old.episodes)
            let prior = try await discussion.thread(id: 50876509)
            XCTAssertNotNil(prior)
            let hidden = try await episodes.episode(id: target.id)
            XCTAssertNil(hidden)
            try await store.checkpoint()
        }
        for pass in 0..<2 {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog)
            let episodes = EpisodeRepository(store: store)
            let discussion = DiscussionRepository(store: store)
            if pass == 0 {
                let remaining = try await episodes.page(showID: show, after: cursor)
                XCTAssertEqual(remaining.episodes.map(\.id), ["older"])
                let done = try await discussion.importBatch(review, starter: starter, limit: 1)
                XCTAssertFalse(done)
                let offsets = try await store.db.read("MATCH (d:Discussion {revision: 'new'}) RETURN d.cursor AS cursor")
                XCTAssertEqual(try offsets.first?.get("cursor", as: Int.self), 1)
            }
            try await discussion.importSeed(review, starter: starter, batchSize: 1)
            let page = try await episodes.page(showID: show)
            XCTAssertEqual(page.episodes, starter.episodes)
            XCTAssertEqual(page.revision?.id, starter.revision)
            let active = try await discussion.thread(id: 12)
            XCTAssertEqual(active?.episodes, [target])
            let links = try await store.db.read("MATCH (:Post)-[:REFERS_TO]->(e:Episode) RETURN e.id")
            XCTAssertEqual(links.count, 1)
            let discarded = try await store.db.read("MATCH (e:Episode {id:'abandoned'}) RETURN e")
            XCTAssertTrue(discarded.isEmpty)
            do {
                _ = try await episodes.page(showID: show, after: cursor)
                XCTFail("The old page must expire with publication")
            } catch is EpisodeRepository.ExpiredCursor {}
            let previous = try reviewSeed("downgrade", catalog: catalog, starter: old, entries: [])
            do {
                try await discussion.importSeed(previous, starter: old)
                XCTFail("An older capture cannot replace a complete pair")
            } catch is CocoaError {}
        }
    }

    func testWithdrawalKeepsColdPlaylistQueueAndPlayerDetailsOnlyForOwners() async throws {
        let url = try temporaryStore()
        let catalog = try catalog()
        let ordinary = episode("ordinary")
        let queued = episode("queued", title: "Morning ferry")
        let listed = episode("playlist", title: "Evening ferry")
        let current = episode("current", title: "Night crossing")
        let control = episode("control", title: queued.title)
        let targets = [queued, listed, current, control]
        let starter = try seed([ordinary] + targets, addedListings: targets.count)
        let review = try reviewSeed("initial", catalog: catalog, starter: starter, entries: targets.map { reviewed($0) })
        let replacement = try seed([ordinary], day: "2026-12-11", addedListings: 0)

        var expected = Library()
        expected.queue.episodeIDs = [queued.id, ordinary.id]
        expected.playlists = [Playlist(id: "trip", name: "Trip", episodeIDs: [ordinary.id, listed.id])]
        expected.currentID = current.id
        for pass in 0...2 {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog)
            let episodes = EpisodeRepository(store: store)
            let discussion = DiscussionRepository(store: store)
            if pass == 0 {
                try await discussion.importSeed(review, starter: starter)
                let before = try await episodes.discover()
                XCTAssertEqual(Set(before.episodes), Set(starter.episodes))
                // Save membership alone. No ListeningRecord edit promotes these cold rows.
                try await store.save(expected, replacing: Library())
                try await store.db.write("MATCH (e:Episode {id: \(current.id)}) SET e.interacted = false")
                for item in [ordinary, queued, listed, current] { expected.remember(item) }
                let (_, pinned) = try await store.load(catalog: catalog)
                XCTAssertEqual(pinned, expected)
                let withdrawn = try reviewSeed("withdrawn", catalog: catalog, starter: starter, entries: [])
                try await discussion.importSeed(withdrawn, starter: starter)
            } else if pass == 1 {
                // Retire the starter too, so purgeRetired must respect the same protections.
                let next = try reviewSeed("replacement", catalog: catalog, starter: replacement, entries: [])
                try await discussion.importSeed(next, starter: replacement)
            }

            let (_, library) = try await store.load(catalog: catalog)
            XCTAssertEqual(library, expected)
            for target in targets {
                let detail = try await episodes.episode(id: target.id)
                XCTAssertEqual(detail, expected.records[target.id]?.episode, target.id)
            }
            let page = try await episodes.discover()
            XCTAssertEqual(page.episodes, [ordinary])
            let edges = try await counts(store)
            XCTAssertNil(edges["EPISODE_MENTION"])
            XCTAssertNil(edges["REFERS_TO"])
            XCTAssertNil(edges["VERIFIED_FOR"])
            let promoted = try await store.db.read("""
                MATCH (e:Episode) WHERE e.interacted = true OR e.inFeed = true RETURN e.id
                """)
            XCTAssertTrue(promoted.isEmpty)
            try await store.checkpoint()
        }
    }

    func testFinishedIndexTracksFieldWritesReplacementRemovalAndRollback() {
        let first = episode("first")
        let other = episode("other", showID: "another-show")
        var library = Library()
        library.remember(first)
        let original = library
        library.records[first.id]?.finished = true
        library.records[other.id] = ListeningRecord(episode: other, finished: true)
        let completed = library
        XCTAssertEqual(library.records.finished(in: show), [first.id])
        XCTAssertEqual(library.records.finished(in: other.showID), [other.id])
        library.records[first.id] = ListeningRecord(episode: first)
        library.records[other.id] = nil
        XCTAssertEqual(library, original)
        library = completed
        XCTAssertEqual(library.records.finished(in: show), [first.id])
        XCTAssertEqual(library.records.finished(in: other.showID), [other.id])
    }

    @MainActor
    func testLibraryEditsKeepLoadedShowPagesAndCursor() async throws {
        let app = AppModel(services: offlineServices())
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, library) = try await store.load(catalog: catalog())
        app.install(library, catalog: shows, store: store)
        let repository = try XCTUnwrap(app.episodes)
        let items = (1...65).map { episode("day-\($0)", time: Double($0)) }
        try await repository.importSeed(seed(items))
        let listing = ShowListing()
        func lookup() -> ShowListing.Lookup {
            app.showLookup(show, title: "day", oldestFirst: true, unplayed: true, localOnly: false)
        }
        let initial = lookup()
        await listing.load(initial, in: app)
        let first = try XCTUnwrap(listing.result(for: initial))
        XCTAssertEqual(first.episodes.count, 30)
        await listing.append(first, in: app)
        let second = try XCTUnwrap(listing.result(for: initial))
        XCTAssertEqual(second.episodes.count, 60)
        app.bookmark(items[40])
        XCTAssertEqual(lookup(), initial)
        app.enqueue(items[47], next: false)
        await app.checkpoint()
        let afterEdits = try XCTUnwrap(listing.result(for: lookup()))
        XCTAssertEqual(afterEdits.next, second.next)
        await listing.append(afterEdits, in: app)
        let final = try XCTUnwrap(listing.result(for: lookup()))
        XCTAssertEqual(final.episodes.map(\.id), items.map(\.id))
        XCTAssertNil(final.next)
        let changed = app.showLookup(show, title: "day", oldestFirst: false, unplayed: true, localOnly: false)
        XCTAssertNil(listing.result(for: changed))
        app.markPlayed(items[40])
        XCTAssertEqual(lookup().finished, [items[40].id])
        XCTAssertNil(listing.result(for: lookup()))
        app.markPlayed(items[40])
        XCTAssertEqual(lookup(), initial)
        await app.checkpoint()
    }

    @MainActor
    func testDownloadedShowRevalidatesLoadedPagesAndRestartsAfterFileLoss() async throws {
        let app = AppModel(services: offlineServices(download: "pages"))
        app.setOffline(true)
        await app.load()
        let listing = ShowListing()
        func lookup() -> ShowListing.Lookup {
            app.showLookup(show, title: "ferry", oldestFirst: true, unplayed: true, localOnly: true)
        }
        let input = lookup()
        let ids = (1...65).map { "ferry-\($0)" }
        XCTAssertEqual(input.audio?.count, ids.count)
        await listing.load(input, in: app)
        let first = try XCTUnwrap(listing.result(for: input))
        XCTAssertEqual(first.episodes.count, 30)
        await listing.append(first, in: app)
        let second = try XCTUnwrap(listing.result(for: input))
        XCTAssertEqual(second.episodes.map(\.id), Array(ids.prefix(60)))
        let cursor = try XCTUnwrap(second.next)

        listing.cancel()
        await listing.load(lookup(), in: app)
        let restored = try XCTUnwrap(listing.result(for: input))
        XCTAssertEqual(restored.episodes.map(\.id), second.episodes.map(\.id))
        XCTAssertEqual(restored.next, cursor)
        await listing.append(restored, in: app)
        let last = try XCTUnwrap(listing.result(for: input))
        XCTAssertEqual(last.episodes.map(\.id), ids)
        XCTAssertNil(last.next)

        // No manifest update until the next file check.
        let file = try XCTUnwrap(app.downloads.localURL(for: first.episodes[0]))
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(lookup(), input)
        await listing.load(input, in: app)
        let changed = try XCTUnwrap(listing.result(for: input))
        XCTAssertEqual(changed.episodes.map(\.id), Array(ids.dropFirst().prefix(30)))
        XCTAssertNotEqual(changed.next, first.next)
        await app.downloads.waitForIdle()
        XCTAssertEqual(lookup().audio?.count, 64)
    }

    func testShowFiltersAndBothDirectionsCoverThreeStablePages() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let repo = EpisodeRepository(store: store)
        let publisher = try JSONDecoder().decode([Podcast].self, from: catalog())[0]
        let items = [
            episode("h", title: "Day H", time: nil), episode("g", title: "Day G", time: nil),
            episode("a", title: "Day A · Reykjavík", time: 1), episode("b", title: "Day B", time: 2),
            episode("d", title: "Day D", time: 3), episode("c", title: "Day C", time: 3),
            episode("e", title: "Day E", time: 4), episode("f", title: "Day F", time: 5),
            episode("other", title: "Night", time: 10)
        ]
        let initial = try await repo.publish(items, for: publisher, status: FeedStatus(checked: .now))
        for oldest in [false, true] {
            let expected = oldest ? ["a", "b", "c", "d", "e", "f", "g", "h"]
                                  : ["f", "e", "c", "d", "b", "a", "g", "h"]
            let filter = EpisodeRepository.ShowFilter(title: "day", oldestFirst: oldest)
            var ids = [String]()
            var cursor: EpisodeRepository.Cursor?
            for count in [3, 6, 8] {
                let page = try await repo.page(showID: show, filter: filter, after: cursor, limit: 3)
                XCTAssertEqual(page.revision?.id, initial.revision)
                ids += page.episodes.map(\.id)
                XCTAssertEqual(ids, Array(expected.prefix(count)))
                cursor = page.next
                XCTAssertEqual(cursor == nil, count == 8)
            }
            XCTAssertEqual(Set(ids), Set(items.dropLast().map(\.id)))
        }
        let title = EpisodeRepository.ShowFilter(title: "reykjavik")
        let match = try await repo.page(showID: show, filter: title, limit: 3)
        XCTAssertEqual(match.episodes.map(\.id), ["a"])
        XCTAssertNil(match.next)
        var local = EpisodeRepository.ShowFilter(title: "day", finished: ["f", "e"], verified: ["f", "a", "other"])
        let unplayed = try await repo.page(showID: show, filter: local, limit: 1)
        XCTAssertEqual(unplayed.episodes.map(\.id), ["a"])
        XCTAssertNil(unplayed.next)
        local.verified = []
        let miss = try await repo.page(showID: show, filter: local)
        XCTAssertTrue(miss.episodes.isEmpty)
        XCTAssertNil(miss.next)

        let first = try await repo.page(showID: show, limit: 3)
        let cursor = try XCTUnwrap(first.next)
        for changed in [title, .init(oldestFirst: true), .init(finished: []), .init(verified: ["a"])] {
            do {
                _ = try await repo.page(showID: show, filter: changed, after: cursor)
                XCTFail("Changed filters reused a previous page")
            } catch is EpisodeRepository.ExpiredCursor {}
        }
        do {
            _ = try await repo.page(showID: "394775318", after: cursor)
            XCTFail("Another show reused a previous page")
        } catch is EpisodeRepository.ExpiredCursor {}
        let corrected = try await repo.publish([episode("a", title: "Day A revised", time: 20)],
                                               for: publisher, status: initial.status)
        do {
            _ = try await repo.page(showID: show, after: cursor)
            XCTFail("A changed feed must restart the page")
        } catch is EpisodeRepository.ExpiredCursor {}
        let updated = try await repo.page(showID: show, limit: 1)
        XCTAssertEqual(updated.revision?.id, corrected.revision)
        XCTAssertNotEqual(updated.revision?.id, initial.revision)
        XCTAssertEqual(updated.episodes.first?.title, "Day A revised")
    }

    func testShowOnlyFallsBackToRetainedLibraryWhenNoListingExists() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (_, empty) = try await store.load(catalog: catalog())
        var library = empty
        library.remember(episode("saved", title: "Retained title"))
        try await store.save(library, replacing: empty)
        let repo = EpisodeRepository(store: store)
        let filter = EpisodeRepository.ShowFilter(title: "retained", includeLibraryFallback: true)
        let fallback = try await repo.page(showID: show, filter: filter)
        XCTAssertEqual(fallback.source, .library)
        XCTAssertEqual(fallback.episodes.map(\.id), ["saved"])
        try await repo.importSeed(seed([episode("listed")]))
        let miss = try await repo.page(showID: show, filter: filter)
        XCTAssertEqual(miss.source, .listings)
        XCTAssertTrue(miss.episodes.isEmpty)
        var local = filter
        local.verified = ["saved"]
        let downloaded = try await repo.page(showID: show, filter: local)
        XCTAssertEqual(downloaded.episodes.map(\.id), ["saved"])
        XCTAssertEqual(downloaded.source, .downloads)
    }

    func testLocalizedMatchesAcrossWindowsSurviveSavingAnEpisode() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (_, empty) = try await store.load(catalog: catalog())
        let repo = EpisodeRepository(store: store)
        let entries = (0..<233).map { i in
            episode(String(i), title: i % 113 == 0 ? "Café" : "Other", time: Double(i))
        }
        try await repo.importSeed(seed(entries))
        for oldest in [true, false] {
            let filter = EpisodeRepository.ShowFilter(title: "cafe", oldestFirst: oldest, includeLibraryFallback: true)
            let first = try await repo.page(showID: show, filter: filter, limit: 2)
            XCTAssertEqual(first.episodes.map(\.id), oldest ? ["0", "113"] : ["226", "113"])
            if oldest {
                var edited = empty
                edited.remember(entries[113])
                edited.records["113"]?.saved = true
                try await store.save(edited, replacing: empty)
            }
            let cursor = try XCTUnwrap(first.next)
            let last = try await repo.page(showID: show, filter: filter, after: cursor, limit: 2)
            XCTAssertEqual(last.episodes.map(\.id), oldest ? ["226"] : ["0"])
            XCTAssertNil(last.next)
        }
    }

    func testInitialImportAndEqualDatesUseOneStableCursor() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let repo = EpisodeRepository(store: store)
        let items = [episode("b"), episode("a"), episode("d", time: nil), episode("c", time: nil)]
        let first = try seed(items)
        let finished = try await repo.importBatch(first, limit: 1)
        XCTAssertFalse(finished)
        let loading = try await repo.page(showID: show)
        XCTAssertNil(loading.revision)
        XCTAssertEqual(loading.episodes, [])
        let staged = try await repo.episode(id: "b")
        XCTAssertNil(staged)
        try await repo.importSeed(first, batchSize: 1)
        var cursor: EpisodeRepository.Cursor?
        var ids = [String]()
        repeat {
            let page = try await repo.page(showID: show, after: cursor, limit: 1)
            XCTAssertEqual(page.revision?.id, first.revision)
            ids += page.episodes.map(\.id)
            cursor = page.next
        } while cursor != nil && ids.count <= items.count
        XCTAssertEqual(ids, ["a", "b", "c", "d"])
        let latest = try await repo.latest(showID: show)
        XCTAssertEqual(latest, items[1])
        let empty = try await repo.page(showID: "394775318")
        XCTAssertTrue(empty.episodes.isEmpty)
        let (_, library) = try await store.load(catalog: catalog())
        XCTAssertEqual(library, Library())
    }

    func testRestagingBeforeCleanupPreservesPublishedPage() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let repo = EpisodeRepository(store: store)
        let original = try seed([episode("a"), episode("b")])
        let replacement = try seed([episode("a", title: "Correction"), episode("c")], day: "2026-12-11")
        let published = try await repo.importBatch(original, limit: 2)
        XCTAssertTrue(published)
        let staged = try await repo.importBatch(replacement, limit: 1)
        XCTAssertFalse(staged)
        let page = try await repo.page(showID: show)
        XCTAssertEqual(page.revision?.id, original.revision)
        XCTAssertEqual(page.episodes, original.episodes)
        let visible = try await repo.episode(id: "a")
        XCTAssertEqual(visible, original.episodes[0])

        let finished = try await repo.importBatch(replacement, limit: 1)
        XCTAssertTrue(finished)
        let updated = try await repo.page(showID: show)
        XCTAssertEqual(updated.revision?.id, replacement.revision)
        XCTAssertEqual(updated.episodes, replacement.episodes)
    }

    func testInterruptedReplacementPreservesEditsAndNeverMixesRevisions() async throws {
        let url = try temporaryStore()
        let original = try seed([episode("a"), episode("b"), episode("old")])
        let replacement = try seed([episode("a", title: "Correction", time: nil), episode("new", time: 200),
                                    episode("b")], day: "2026-12-11")
        let cursor: EpisodeRepository.Cursor
        do {
            let store = try await LibraryStore.open(at: url)
            let (_, empty) = try await store.load(catalog: catalog())
            let repo = EpisodeRepository(store: store)
            try await repo.importSeed(original, batchSize: 1)
            let first = try await repo.page(showID: show, limit: 1)
            cursor = try XCTUnwrap(first.next)
            let finished = try await repo.importBatch(replacement, limit: 1)
            XCTAssertFalse(finished)
            let prior = try await repo.page(showID: show)
            XCTAssertEqual(prior.episodes, original.episodes)
            XCTAssertEqual(prior.revision?.id, original.revision)

            var edits = empty
            edits.remember(episode("a"))
            edits.remember(episode("b"))
            edits.records["a"]?.position = 23.125
            edits.records["a"]?.downloaded = true
            edits.queue.episodeIDs = ["a", "b"]
            edits.playlists = [Playlist(id: "road", name: "Road", episodeIDs: ["b", "a"])]
            try await store.save(edits, replacing: empty)
            // A publisher correction wins even if the pending seed also covers this ID.
            try await store.db.write("""
                MATCH (e:Episode {id: 'b'}) SET e.title = 'From publisher', e.seedOwned = false
                """)
            try await store.checkpoint()
        }
        do {
            let store = try await LibraryStore.open(at: url)
            let repo = EpisodeRepository(store: store)
            let before = try await repo.page(showID: show, after: cursor)
            XCTAssertEqual(before.revision?.id, original.revision)
            XCTAssertEqual(before.episodes.map(\.id), ["b", "old"])
            let pending = try await repo.episode(id: "a")
            XCTAssertEqual(pending, original.episodes[0])
            let finished = try await repo.importBatch(replacement, limit: 1)
            XCTAssertFalse(finished)
            let offsets = try await store.db.read("MATCH (s:Player) RETURN s.nextOffset AS cursor")
            XCTAssertEqual(try offsets.first?.get("cursor", as: Int.self), 2)
            let hidden = try await repo.episode(id: "new")
            XCTAssertNil(hidden)
            let visible = try await repo.page(showID: show)
            XCTAssertEqual(visible.episodes.map(\.id), ["a", "b", "old"])
            let published = try await repo.importBatch(replacement, limit: 1)
            XCTAssertTrue(published)
            let newPage = try await repo.page(showID: show)
            XCTAssertEqual(newPage.episodes.map(\.title), ["new", "From publisher", "Correction"])
            XCTAssertEqual(newPage.revision?.id, replacement.revision)
            do {
                _ = try await repo.page(showID: show, after: cursor)
                XCTFail("Expired cursor appended a different revision")
            } catch is EpisodeRepository.ExpiredCursor {}
        }
        for _ in 0..<2 {
            let store = try await LibraryStore.open(at: url)
            let repo = EpisodeRepository(store: store)
            try await repo.importSeed(replacement, batchSize: 1)
            try await repo.importSeed(original, batchSize: 1)
            let page = try await repo.page(showID: show)
            XCTAssertEqual(page.revision?.id, replacement.revision)
            XCTAssertEqual(page.episodes.map(\.id), ["new", "b", "a"])
            let (_, restored) = try await store.load(catalog: catalog())
            XCTAssertEqual(restored.records["a"]?.episode, replacement.episodes[0])
            XCTAssertEqual(restored.records["a"]?.position, 23.125)
            XCTAssertEqual(restored.records["a"]?.downloaded, true)
            XCTAssertEqual(restored.records["b"]?.episode.title, "From publisher")
            XCTAssertEqual(restored.queue.episodeIDs, ["a", "b"])
            XCTAssertEqual(restored.playlists.first?.episodeIDs, ["b", "a"])
            let nodes = try await store.db.read("MATCH (e:Episode) RETURN e.id")
            let links = try await store.db.read("MATCH (:Podcast)-[:PUBLISHED]->(e:Episode) RETURN e.id")
            XCTAssertEqual(nodes.count, 4)
            XCTAssertEqual(links.count, 4)
            try await store.checkpoint()
        }
    }

    func testStarterManifestAcceptsOnlyLegacyOrCompleteVersionTwo() async throws {
        let data = try catalog("FixtureStarterCatalog")
        func decode(_ fields: String) throws -> EpisodeRepository.Seed {
            let manifest = Data("""
                {"outputSHA256":"\(data.sha256Hex)"\(fields.isEmpty ? "" : "," + fields)}
                """.utf8)
            return try EpisodeRepository.Seed(data: data, manifest: manifest)
        }
        let legacy = try decode("")
        XCTAssertFalse(legacy.requiresReview)
        XCTAssertEqual(legacy.episodes.count, 1)
        for count in 0...legacy.episodes.count {
            let paired = try decode(#""generatorVersion":2,"addedListings":\#(count)"#)
            XCTAssertTrue(paired.requiresReview)
            XCTAssertEqual(paired.addedListings, count)
        }
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let repo = EpisodeRepository(store: store)
        let prior = try seed([episode("prior")])
        try await repo.importSeed(prior)
        for invalid in [
            #""generatorVersion":1"#, #""generatorVersion":3,"addedListings":0"#,
            #""generatorVersion":2"#, #""addedListings":0"#,
            #""generatorVersion":null"#, #""addedListings":null"#,
            #""generatorVersion":null,"addedListings":0"#, #""generatorVersion":2,"addedListings":null"#,
            #""generatorVersion":"2","addedListings":0"#, #""generatorVersion":2,"addedListings":"0""#,
            #""generatorVersion":true,"addedListings":0"#, #""generatorVersion":2,"addedListings":false"#,
            #""generatorVersion":2,"addedListings":0.5"#, #""generatorVersion":2,"addedListings":-1"#,
            #""generatorVersion":2,"addedListings":2"#
        ] {
            XCTAssertThrowsError(try decode(invalid), invalid)
        }
        let badHash = Data(#"{"outputSHA256":"bad","generatorVersion":2,"addedListings":0}"#.utf8)
        XCTAssertThrowsError(try EpisodeRepository.Seed(data: data, manifest: badHash))
        let paired = try decode(#""generatorVersion":2,"addedListings":0"#)
        do {
            try await repo.importSeed(paired)
            XCTFail("Even a zero-addition starter needs the paired discussion")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadCorruptFile)
        }
        let page = try await repo.page(showID: show)
        XCTAssertEqual(page.revision?.id, prior.revision)
        XCTAssertEqual(page.episodes, prior.episodes)

        let empty = try reviewSeed("empty", catalog: catalog(), starter: paired, entries: [])
        let discussion = DiscussionRepository(store: store)
        try await discussion.importSeed(empty, starter: paired, batchSize: 2)
        let result = try await discussion.mentionedEpisodes()
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertTrue(result.revision.coupled)
        XCTAssertEqual(result.revision.starter, paired.revision)
        XCTAssertEqual(result.revision.discussion, empty.revision)
    }

    func testBadInputLeavesThePublishedSeedUsable() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog())
        let repo = EpisodeRepository(store: store)
        let first = try seed([episode("a")])
        try await repo.importSeed(first)
        XCTAssertThrowsError(try EpisodeRepository.Seed(data: catalog("FixtureStarterCatalog"), expectedHash: "bad"))
        XCTAssertThrowsError(try seed([episode("a"), episode("a")]))
        let unknown = Episode(id: "unknown", showID: "absent", title: "Missing", summary: "",
                              audioURL: episode("a").audioURL, published: nil, duration: 0)
        let replacement = try seed([episode("b"), unknown], day: "2026-12-11")
        do {
            try await repo.importSeed(replacement, batchSize: 1)
            XCTFail("An unknown show must prevent publication")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadCorruptFile)
        }
        let page = try await repo.page(showID: show)
        XCTAssertEqual(page.episodes, first.episodes)
        XCTAssertEqual(page.revision?.id, first.revision)
    }

    func testCandidateImportsOfflineAndFixtureMatchesParser() async throws {
        let production = AppServices(environment: ["BP_TEST_MODE": "live"])
        let bundled = try await EpisodeRepository.Seed.bundled(services: production)
        let snapshot = try XCTUnwrap(bundled)
        let store = try await LibraryStore.open(at: temporaryStore())
        _ = try await store.load(catalog: catalog("Catalog"))
        let repo = EpisodeRepository(store: store)
        let review = try await DiscussionRepository.Seed.bundled(services: production)
        try await DiscussionRepository(store: store).importSeed(review, starter: snapshot)
        let page = try await repo.page(showID: show)
        XCTAssertEqual(page.revision?.captured, "2026-12-15")
        XCTAssertFalse(page.episodes.isEmpty)
        let links = try await store.db.read("MATCH (:Podcast)-[:PUBLISHED]->(e:Episode) RETURN e.id")
        XCTAssertEqual(links.count, snapshot.episodes.count)
        // ADR-0005 and scripts/starter-catalog omit publisher text. Refresh
        // supplies the fixture note used by offline search without changing IDs.
        XCTAssertTrue(snapshot.episodes.allSatisfy { $0.summary.isEmpty && $0.publisherFiles == nil })
        let fixture = try await EpisodeRepository.Seed.bundled()
        let seed = try XCTUnwrap(fixture?.episodes.first)
        XCTAssertEqual(fixture?.episodes.count, 1)
        XCTAssertEqual(seed.summary, "")
        XCTAssertNil(seed.publisherFiles)
        XCTAssertNil(seed.publisherTags)
        let shows = try JSONDecoder().decode([Podcast].self, from: catalog())
        let parsed = try await FeedClient().episodes(for: shows[0])
        let refreshed = Episode(id: seed.id, showID: seed.showID, title: seed.title,
                                summary: "At the lighthouse before sunrise.", audioURL: seed.audioURL,
                                published: seed.published, duration: seed.duration)
        XCTAssertEqual(parsed, [refreshed])
    }
}

final class DiscoverPagingTests: EpisodeFixtureTests {
    func testCrossShowPagesWithTiesUndatedAndRetiredShows() async throws {
        let url = try temporaryStore()
        let other = "394775318"
        let shows = try JSONDecoder().decode([Podcast].self, from: catalog())
        let items = [episode("d", time: nil, showID: other), episode("c", time: nil),
                     episode("b", showID: other), episode("a"), episode("new", time: 150)]
        let cursor: EpisodeRepository.Cursor
        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog())
            let repository = EpisodeRepository(store: store)
            try await repository.importSeed(seed(items))
            let first = try await repository.discover(limit: 2)
            XCTAssertEqual(first.episodes.map(\.id), ["new", "a"])
            cursor = try XCTUnwrap(first.next)
            try await store.checkpoint()
        }
        let store = try await LibraryStore.open(at: url)
        let repository = EpisodeRepository(store: store)
        let second = try await repository.discover(after: cursor, limit: 2)
        XCTAssertEqual(second.episodes.map(\.id), ["b", "c"])
        let third = try await repository.discover(after: XCTUnwrap(second.next), limit: 2)
        XCTAssertEqual(third.episodes.map(\.id), ["d"])
        XCTAssertNil(third.next)
        let arts = try await repository.discover(topicID: "arts", limit: 2)
        XCTAssertEqual(arts.episodes.map(\.id), ["b", "d"])
        XCTAssertNil(arts.next)
        do {
            _ = try await repository.discover(topicID: "arts", after: cursor)
            XCTFail("A topic change must restart the listing")
        } catch is EpisodeRepository.ExpiredCursor {}

        let active = try JSONEncoder().encode(shows.filter { $0.id != other })
        _ = try await store.load(catalog: active)
        let reduced = try await repository.discover()
        XCTAssertEqual(reduced.episodes.map(\.id), ["new", "a", "c"])
        let retired = try await repository.discover(topicID: "arts")
        XCTAssertTrue(retired.episodes.isEmpty)
        do {
            _ = try await repository.discover(after: cursor)
            XCTFail("A changed catalog must restart the listing")
        } catch is EpisodeRepository.ExpiredCursor {}
    }

    func testCorrectedFeedAndReplacementReopenAtPageOne() async throws {
        let url = try temporaryStore()
        let cursor: EpisodeRepository.Cursor
        do {
            let store = try await LibraryStore.open(at: url)
            _ = try await store.load(catalog: catalog())
            let repository = EpisodeRepository(store: store)
            try await repository.importSeed(seed([episode("a"), episode("b")]))
            let page = try await repository.discover(limit: 1)
            cursor = try XCTUnwrap(page.next)
            // Simulate a publisher correction before replacing the dated listings.
            try await store.db.write("""
                MATCH (e:Episode {id: 'b'}) SET e.title = 'Correction', e.seedOwned = false,
                    e.published = \(Date(timeIntervalSince1970: 200))
                """)
            try await repository.importSeed(seed([episode("b"), episode("new")], day: "2026-12-11"))
            try await store.checkpoint()
        }
        let store = try await LibraryStore.open(at: url)
        let repository = EpisodeRepository(store: store)
        do {
            _ = try await repository.discover(after: cursor)
            XCTFail("A changed snapshot must restart the listing")
        } catch is EpisodeRepository.ExpiredCursor {}
        let page = try await repository.discover()
        XCTAssertEqual(page.episodes.map(\.title), ["Correction", "new"])
        let corrected = try await repository.episode(id: "b")
        XCTAssertEqual(page.episodes.first, corrected)
    }
}
