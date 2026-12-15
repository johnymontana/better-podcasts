import CryptoKit
import Relate
import XCTest
@testable import BetterPodcasts

extension XCTestCase {
    func temporaryStore() throws -> URL {
        let folder = URL.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appending(component: "test.rl")
    }
}

final class LibraryStoreTests: XCTestCase {
    @MainActor
    func testStartupFailureRedactionAndRetryPreserveLibrary() async throws {
        let services = AppServices(environment: [
            "BP_TEST_LIBRARY": UUID().uuidString,
            "BP_TEST_OPEN": "mismatch,mismatch,unknown,full,newer"
        ])
        let fixtures = try XCTUnwrap(services.fixtures)
        let url = try XCTUnwrap(services.databaseURL)
        let root = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let trip = Playlist(id: "trip", name: "SecretTrip", episodeIDs: [])
        do {
            let store = try await LibraryStore.open(at: url)
            var library = Library()
            library.playlists = [trip]
            try await store.save(library, replacing: Library())
            try await store.checkpoint()
        }

        let app = AppModel(services: services)
        await app.load()
        XCTAssertEqual(app.startupError?.category.rawValue, "STORE")
        XCTAssertEqual(app.startupError?.repeated, false)
        XCTAssertTrue(app.catalog.isEmpty)

        async let retry: Void = app.load()
        async let overlappingLoad: Void = app.load()
        _ = await (retry, overlappingLoad)
        XCTAssertEqual(fixtures.openAttempts, 2)
        XCTAssertEqual(app.startupError?.category.rawValue, "STORE")
        XCTAssertEqual(app.startupError?.repeated, true)

        for code in ["OPEN", "SPACE", "UPDATE"] {
            await app.load()
            XCTAssertEqual(app.startupError?.category.rawValue, code)
            XCTAssertEqual(app.startupError?.repeated, true)
            XCTAssertNil(app.error)
        }
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertEqual(app.library.playlists, [trip])
        XCTAssertFalse(app.catalog.isEmpty)
        await app.load()
        XCTAssertEqual(fixtures.openAttempts, 6)
    }

    func testStartupSpaceAdviceNeedsConfirmedExhaustion() {
        XCTAssertEqual(LibraryStore.OpenFailure(POSIXError(.ENOSPC)), .lowSpace)
        XCTAssertEqual(LibraryStore.OpenFailure(URLError(.cannotWriteToFile)), .unavailable)
        XCTAssertEqual(LibraryStore.OpenFailure(RelateError.decoding("No space at /private/SecretTrip.rl")), .unavailable)
    }

    func testLegacyLibrarySurvivesRepeatedUpgrade() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        for _ in 0..<2 {
            let store = try await LibraryStore.open(at: url)
            let (shows, state) = try await store.load(catalog: fixture.catalog)
            XCTAssertEqual(shows, [fixture.show])
            XCTAssertEqual(state, fixture.library)
            XCTAssertEqual(state.history, fixture.library.history)
            try await store.checkpoint()
        }
        let db = try Database(url: url, readOnly: true)
        XCTAssertEqual(try Migrator().currentVersion(db.connect()), 1)
        let migrated = try await db.read("MATCH (:Podcast)-[:PUBLISHED]->(e:Episode {interacted: true}) RETURN e.id")
        XCTAssertEqual(migrated.count, fixture.library.records.count)
    }

    func testUpgradeAlsoMarksUnpinnedRecordsBeyondOneBatch() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        do {
            let db = try Database(url: url)
            try await db.write("""
                MATCH (p:Podcast) UNWIND range(1, 257) AS i
                CREATE (p)-[:PUBLISHED]->(:Episode {id: toString(i), showID: p.id, title: 'Archive',
                    summary: '', audioURL: 'https://example.org/' + toString(i) + '.mp3', duration: 20.0,
                    saved: true, elapsed: 0.0, length: 0.0, playedAt: 0.0, finished: false, downloaded: false})
                """)
        }
        let store = try await LibraryStore.open(at: url)
        let (_, restored) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(restored.records.count, fixture.library.records.count + 257)
        XCTAssertEqual(restored.history, fixture.library.history)
        XCTAssertEqual(restored.records["257"]?.saved, true)
    }

    func testRetiredShowStaysOutOfBrowse() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        let store = try await LibraryStore.open(at: url)
        let (_, original) = try await store.load(catalog: fixture.catalog)
        var unfollowed = original
        unfollowed.following.removeAll()
        try await store.save(unfollowed, replacing: original)
        let (shows, state) = try await store.load(catalog: Data("[]".utf8))
        XCTAssertTrue(shows.isEmpty)
        XCTAssertEqual(state.retainedShows, [fixture.show])
        XCTAssertEqual(state.episodes(in: state.playlists[0]), fixture.library.episodes(in: fixture.library.playlists[0]))
    }

    func testLateCallbackCannotUndoPublisherEdit() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        let id = try XCTUnwrap(fixture.library.currentID)
        let stale = try XCTUnwrap(fixture.library.records[id]?.episode)
        do {
            let db = try Database(url: url)
            try await db.write("MATCH (e:Episode {id: \(id)}) SET e.title = 'Correction', e.duration = 90.5")
        }
        let store = try await LibraryStore.open(at: url)
        let (_, current) = try await store.load(catalog: fixture.catalog)
        var late = current
        late.remember(stale)
        XCTAssertEqual(late.records[id]?.episode.title, "Correction")
        late.records[id]?.position = 37.5
        late.records[id]?.downloaded = false
        late.queue.episodeIDs.reverse()
        try await store.save(late, replacing: current)
        let (_, restored) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(restored, late)
        XCTAssertEqual(restored.records[id]?.episode.duration, 90.5)
    }

    func testInterruptedPublicationRollsBackAndRetryResumesOnce() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        // Force the real marker write to fail after the episode batches commit.
        do {
            let db = try Database(url: url)
            try await db.write("CREATE CONSTRAINT fail_version FOR (m:RelateMigration) REQUIRE m.version IS UNIQUE")
            try await db.write("CREATE (:RelateMigration {key: 'conflict', version: 1})")
        }
        do {
            _ = try await LibraryStore.open(at: url)
            XCTFail("Expected the final transaction to fail")
        } catch RelateError.engine(let error) where error.isConstraintViolation {
            let db = try Database(url: url)
            XCTAssertEqual(try Migrator().currentVersion(db.connect()), 0)
            let batch = try await db.read("MATCH (e:Episode {interacted: true}) RETURN e.id")
            XCTAssertEqual(batch.count, fixture.library.records.count)
            try await db.write("MATCH (m:RelateMigration {key: 'conflict'}) DELETE m")
        }

        for _ in 0..<2 {
            let store = try await LibraryStore.open(at: url)
            let (_, state) = try await store.load(catalog: fixture.catalog)
            XCTAssertEqual(state, fixture.library)
            XCTAssertEqual(try Migrator().currentVersion(store.db.connect()), 1)
            let episodes = try await store.db.read("MATCH (e:Episode) RETURN e.id")
            let links = try await store.db.read("MATCH (:Podcast)-[:PUBLISHED]->(e:Episode) RETURN e.id")
            let members = try await store.db.read("MATCH (:Playlist)-[r:CONTAINS]->(:Episode) RETURN r.ordinal")
            XCTAssertEqual(episodes.count, 3)
            XCTAssertEqual(links.count, 3)
            XCTAssertEqual(members.count, 5)
            try await store.checkpoint()
        }
    }

    func testFutureStoreIsRefusedWithoutChangingSchemaRecordsOrFiles() async throws {
        let url = try temporaryStore()
        let folder = url.deletingLastPathComponent()
        func files() throws -> [String: Data] {
            let paths = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            var snapshot: [String: Data] = [:]
            for path in paths {
                let file = folder.appendingPathComponent(path)
                if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                    snapshot[path] = try Data(contentsOf: file)
                }
            }
            return snapshot
        }
        do {
            let db = try Database(url: url)
            try await db.write("CREATE CONSTRAINT future_id FOR (e:Episode) REQUIRE e.guid IS UNIQUE")
            try await db.write("""
                CREATE (:RelateMigration {key: 'schema_version', version: 99}),
                       (:Episode {guid: 'future', title: 'Future episode', elapsed: 23.125})
                """)
            try await db.checkpointInBackground()
        }
        try Data("audio".utf8).write(to: folder.appendingPathComponent("future.mp3"))
        let snapshot = try files()
        do {
            _ = try await LibraryStore.open(at: url)
            XCTFail("Opened a newer library")
        } catch is LibraryStore.NewerLibrary {}
        XCTAssertEqual(try files(), snapshot)
        let db = try Database(url: url, readOnly: true)
        XCTAssertEqual(try Migrator().currentVersion(db.connect()), 99)
        let constraints = try await db.read("SHOW CONSTRAINTS")
        XCTAssertEqual(try constraints.map { try $0.get("name", as: String.self) }, ["future_id"])
        let indexes = try await db.read("SHOW INDEXES")
        XCTAssertFalse(indexes.contains { $0["name"] == "interacted" })
        let records = try await db.read("""
            MATCH (e:Episode) RETURN e.guid, e.title, e.elapsed, e.interacted
            """)
        XCTAssertEqual(records.rows, [["future", "Future episode", 23.125, .null]])
    }

    func testBrokenVersionIsNotTreatedAsAnEmptyStore() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        do {
            let db = try Database(url: url)
            try await db.write("CREATE (:RelateMigration {key: 'schema_version'})")
        }
        do {
            _ = try await LibraryStore.open(at: url)
            XCTFail("Opened a library with a malformed marker")
        } catch RelateError.unexpectedResult {}
        let db = try Database(url: url, readOnly: true)
        let untouched = try await db.read("MATCH (e:Episode) WHERE e.interacted IS NULL RETURN e.id")
        XCTAssertEqual(untouched.count, fixture.library.records.count)
    }

    func testColdListingsStayOutOfLibraryUntilPinnedOrPromoted() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        let listing = Episode(id: "cold", showID: fixture.show.id, title: "Correction", summary: "",
                              audioURL: URL(string: "https://example.org/new.mp3")!, published: nil, duration: 42)
        do {
            let store = try await LibraryStore.open(at: url)
            try await store.db.write("""
                MATCH (p:Podcast) CREATE (p)-[:PUBLISHED]->(e:Episode)
                SET e += \(try CypherValue(encoding: listing))
                """)
            try await store.checkpoint()
        }
        let store = try await LibraryStore.open(at: url)
        let (_, initial) = try await store.load(catalog: fixture.catalog)
        XCTAssertNil(initial.records[listing.id])
        XCTAssertEqual(initial.history, fixture.library.history)

        try await store.db.write("""
            MATCH (q:Playlist {id: 'queue'}), (e:Episode {id: \(listing.id)})
            CREATE (q)-[:CONTAINS {ordinal: 2}]->(e)
            """)
        let (_, pinned) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(pinned.records[listing.id], ListeningRecord(episode: listing))
        XCTAssertEqual(pinned.queue.episodeIDs, initial.queue.episodeIDs + [listing.id])
        XCTAssertEqual(pinned.history, initial.history)

        // A download started from an older page before the cold listing was pinned.
        let stale = Episode(id: listing.id, showID: listing.showID, title: "Old", summary: "",
                            audioURL: URL(string: "https://example.org/old.mp3")!, published: nil, duration: 9)
        var edited = initial
        edited.remember(stale)
        edited.records[listing.id]?.downloaded = true
        edited.queue.episodeIDs.reverse()
        try await store.save(edited, replacing: initial)
        let (_, restored) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(restored.records[listing.id], ListeningRecord(episode: listing, downloaded: true))
        XCTAssertEqual(restored.queue, edited.queue)
        XCTAssertEqual(restored.history, initial.history)
        let links = try await store.db.read("MATCH (:Podcast)-[:PUBLISHED]->(e:Episode {id: \(listing.id)}) RETURN e")
        XCTAssertEqual(links.count, 1)
    }

    func testLibraryRoundTrip() async throws {
        let url = try temporaryStore()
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

/// Writes the revision-zero graph directly so later store changes cannot upgrade the fixture.
struct LegacyLibraryFixture {
    let catalog: Data
    let show: Podcast
    let library: Library

    static func write(to url: URL) async throws -> Self {
        let show = Podcast(id: "legacy", title: "Legacy", author: "Fixture",
                           artwork: URL(string: "https://example.org/art.jpg")!,
                           feed: URL(string: "https://example.org/feed.xml")!, category: "Science",
                           commentID: 50876124)
        let catalog = try JSONEncoder().encode([show])
        let revision = Data(SHA256.hash(data: catalog)).base64EncodedString()
        let xml = """
            <rss><channel>
              <item><title>First</title><guid>1</guid><enclosure url="https://example.org/a.mp3"/></item>
              <item><title>Second</title><enclosure url="https://example.org/b.mp3"/></item>
              <item><title>Third</title><guid>3</guid><enclosure url="https://example.org/c.mp3"/></item>
            </channel></rss>
            """
        let episodes = try FeedClient.parse(XMLParser(data: Data(xml.utf8)), for: show)
        let first = try XCTUnwrap(episodes.first)
        let second = try XCTUnwrap(episodes.dropFirst().first)
        let third = try XCTUnwrap(episodes.dropFirst(2).first)
        var state = Library()
        state.following = [show.id]
        state.records[first.id] = ListeningRecord(episode: first, position: 23.125, duration: 42.5,
                                                 lastPlayed: 200, downloaded: true)
        state.records[second.id] = ListeningRecord(episode: second, lastPlayed: 100, finished: true, saved: true)
        state.records[third.id] = ListeningRecord(episode: third)
        state.currentID = first.id
        state.rate = 1.25
        state.queue.episodeIDs = [third.id, second.id]
        state.playlists = [Playlist(id: "list", name: "Road", episodeIDs: [second.id, first.id, third.id])]

        let db = try Database(url: url)
        var migrator = Migrator()
        migrator.schema = [
            "CREATE CONSTRAINT show_id IF NOT EXISTS FOR (p:Podcast) REQUIRE p.id IS UNIQUE",
            "CREATE CONSTRAINT episode_id IF NOT EXISTS FOR (e:Episode) REQUIRE e.id IS UNIQUE",
            "CREATE CONSTRAINT playlist_id IF NOT EXISTS FOR (l:Playlist) REQUIRE l.id IS UNIQUE"
        ]
        try await migrator.migrate(db)
        try await db.write { [state] tx in
            try tx.run("""
                CREATE (p:Podcast) SET p += \(try CypherValue(encoding: show)), p.followed = true, p.catalog = \(revision)
                CREATE (:Player {currentID: \(first.id), speed: \(state.rate), catalog: \(revision)})
                """)
            for record in state.records.values {
                try tx.run("""
                    MATCH (p:Podcast) CREATE (p)-[:PUBLISHED]->(e:Episode)
                    SET e += \(try CypherValue(encoding: record.episode)), e.elapsed = \(record.position),
                        e.length = \(record.duration), e.playedAt = \(record.lastPlayed),
                        e.finished = \(record.finished), e.saved = \(record.saved), e.downloaded = \(record.downloaded)
                    """)
            }
            for list in state.playlists + [state.queue] {
                try tx.run("CREATE (:Playlist {id: \(list.id), name: \(list.name), created: 10.0})")
                for (ordinal, id) in list.episodeIDs.enumerated() {
                    try tx.run("""
                        MATCH (l:Playlist {id: \(list.id)}), (e:Episode {id: \(id)})
                        CREATE (l)-[:CONTAINS {ordinal: \(ordinal)}]->(e)
                        """)
                }
            }
        }
        try await db.checkpointInBackground()
        return Self(catalog: catalog, show: show, library: state)
    }
}
