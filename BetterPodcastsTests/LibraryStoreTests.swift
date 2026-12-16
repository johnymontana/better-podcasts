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
    func testInterruptedSchemaPublicationPreservesOfflineListenerOnRetry() async throws {
        for version in 0...1 {
            let fixture = try await ReopenFixture(offlineServices())
            if version == 1 {
                // The previous release could checkpoint before creating its search indexes.
                let db = try Database(url: fixture.url)
                try await db.write([
                    "MATCH (e:Episode) SET e.interacted = true",
                    "CREATE (:RelateMigration {key:'schema_version', version:1})"
                ])
                try await db.checkpointInBackground()
            }
            let original = try Data(contentsOf: fixture.url)
            do {
                _ = try await LibrarySchema.shared.open(at: fixture.url, embeddings: false) {
                    if version == 0 { throw CancellationError() }
                    throw CocoaError(.fileWriteOutOfSpace)
                }
                XCTFail("Published an interrupted upgrade")
            } catch is CancellationError where version == 0 {
            } catch CocoaError.fileWriteOutOfSpace where version == 1 {}
            XCTAssertTrue(try Data(contentsOf: fixture.url) == original)

            do {
                let app = try await fixture.open()
                await app.prepareSnapshot()
                try await fixture.checkPreparedSnapshot(app)
                await fixture.checkSearch(app)
            }
            try await fixture.verifyReopens()
        }
    }

    func testVectorOptInStagesOnlyOnceAndKeepsListenerEdits() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        do {
            let store = try await LibraryStore.open(at: url)
            let (_, original) = try await store.load(catalog: fixture.catalog)
            var edited = original
            edited.rate = 1.75
            try await store.save(edited, replacing: original)
            try await store.checkpoint()
        }
        let before = try Data(contentsOf: url)
        do {
            _ = try await LibrarySchema.shared.open(at: url, embeddings: true) { throw CancellationError() }
            XCTFail("Published an interrupted opt-in")
        } catch is CancellationError {}
        XCTAssertTrue(try Data(contentsOf: url) == before)
        do {
            let store = try await LibraryStore.open(at: url, embeddings: true)
            var expected = fixture.library
            expected.rate = 1.75
            let (_, actual) = try await store.load(catalog: fixture.catalog)
            XCTAssertEqual(actual, expected)
        }
        let db = try await LibrarySchema.shared.open(at: url, embeddings: true) {
            XCTFail("Restaged a complete schema")
        }
        let indexes = try await db.read("SHOW INDEXES")
        XCTAssertTrue(indexes.contains { $0["name"] == "english_v1" })
    }

    func testUnreadablePrimaryIsNeverReplacedByAnEmptyLibrary() async throws {
        let url = try temporaryStore()
        let original = Data("unreadable fixture".utf8)
        try original.write(to: url)
        for _ in 0..<2 {
            do {
                _ = try await LibraryStore.open(at: url)
                XCTFail("Opened an invalid library")
            } catch {
                XCTAssertEqual(LibraryStore.OpenFailure(error), .storage)
            }
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testAbandonedStageIsNeverUsedForAHealthyCurrentLibrary() async throws {
        let url = try temporaryStore()
        let abandoned = url.deletingLastPathComponent().appending(component: ".test.rl.schema-stage.rl")
        let fixture = try await LegacyLibraryFixture.write(to: url)
        do {
            let store = try await LibraryStore.open(at: url)
            try await store.checkpoint()
        }
        // A different but valid store must never win over the active one.
        do {
            let empty = try await LibraryStore.open(at: abandoned)
            try await empty.checkpoint()
        }
        let store = try await LibraryStore.open(at: url)
        let (_, state) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(state, fixture.library)
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
    }

    func testFirstCheckpointAlreadyHasTheFinalSearchSchema() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        do {
            let store = try await LibraryStore.open(at: url)
            try await store.checkpoint()
            let before = try await store.db.read("SHOW INDEXES").map { try $0.get("name", as: String.self) }
            let required = Set(["shows_v1", "episodes_v1", "notes_v1", "mentions_v1"])
            XCTAssertTrue(required.isSubset(of: before))
            XCTAssertFalse(before.contains("english_v1"))
            try await SearchRepository(store: store).prepare()
            let after = try await store.db.read("SHOW INDEXES").map { try $0.get("name", as: String.self) }
            XCTAssertEqual(Set(before), Set(after))
            try await store.checkpoint()
        }
        let reopened = try await LibraryStore.open(at: url)
        let (_, state) = try await reopened.load(catalog: fixture.catalog)
        XCTAssertEqual(state, fixture.library)
    }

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

    @MainActor
    func testUninterruptedOfflineUpgrade() async throws {
        let fixture = try await ReopenFixture(offlineServices())
        do {
            let app = try await fixture.open()
            await app.prepareSnapshot()
            XCTAssertEqual(fixture.steps, [.checkpoint, .checkpointed])
            try await fixture.checkPreparedSnapshot(app)
            await fixture.checkSearch(app)
        }
        try await fixture.verifyReopens()
    }

    @MainActor
    func testDiscoverRetriesFailedCheckpointWithoutRepublishing() async throws {
        let fixture = try await ReopenFixture(offlineServices())
        do {
            let app = try await fixture.open { _, step in
                if step == .checkpoint, fixture.steps.count <= 2 { throw CocoaError(.fileWriteOutOfSpace) }
            }
            for attempt in 1...2 {
                await app.prepareSnapshot()
                XCTAssertEqual(fixture.steps, Array(repeating: .checkpoint, count: attempt))
                XCTAssertNotNil(app.snapshotError)
                XCTAssertEqual(app.snapshot?.id, fixture.seed.revision)
                try await fixture.checkPublication(app)
            }
            await app.prepareSnapshot()
            XCTAssertEqual(fixture.steps, [.checkpoint, .checkpoint, .checkpoint, .checkpointed])
            try await fixture.checkPreparedSnapshot(app)
            await fixture.checkSearch(app)
        }
        try await fixture.verifyReopens()
    }

    @MainActor
    func testBackgroundCheckpointDuringInterruptedSearchBackfill() async throws {
        let fixture = try await ReopenFixture(offlineServices())
        do {
            let app = try await fixture.open()
            let repository = try XCTUnwrap(app.episodes)
            let published = try await repository.importBatch(fixture.seed, limit: 64)
            XCTAssertFalse(published)
            let page = try await repository.discover()
            XCTAssertNil(page.revision)
            XCTAssertTrue(page.episodes.isEmpty)
        }
        do {
            let app = try await fixture.open { app, step in
                if step == .searchBackfill, !fixture.steps.dropLast().contains(.searchBackfill) {
                    await app.checkpoint()
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            await app.prepareSnapshot()
            XCTAssertEqual(fixture.steps, [.checkpoint, .checkpointed])
            try await fixture.checkPreparedSnapshot(app)
            await Task { await app.prepareSearch() }.value
            XCTAssertTrue(app.searchFailed)
            XCTAssertNil(app.search)
            XCTAssertEqual(fixture.steps, [.checkpoint, .checkpointed, .searchBackfill, .checkpoint, .checkpointed])
            await fixture.checkSearch(app)
        }
        try await fixture.verifyReopens()
    }

    @MainActor
    func testOpenAfterPublicationWithoutSuccessfulCheckpoint() async throws {
        let fixture = try await ReopenFixture(offlineServices())
        do {
            let app = try await fixture.open { _, step in
                if step == .checkpoint { throw CancellationError() }
            }
            await app.prepareSnapshot()
            XCTAssertEqual(fixture.steps, [.checkpoint])
            XCTAssertNotNil(app.snapshotError)
            try await fixture.checkPublication(app)
        }
        try await fixture.verifyReopens()
    }

    @MainActor
    private final class ReopenFixture {
        let services: AppServices
        let expected: Library
        let id: String
        let episode: Episode
        let catalog: Data
        let seed: EpisodeRepository.Seed
        let url: URL
        private(set) var steps: [LibraryStore.LaunchStep] = []

        init(_ isolated: AppServices) async throws {
            var services = isolated
            services.fixtures = FixtureServices(isBaseline: true, forbidRequests: true)
            services.policy.setOffline(true)
            await services.policy.confirmOffline()
            self.services = services
            let fixture = try await LegacyLibraryFixture.returningListener(in: services, legacy: true)
            var expected = fixture.library
            expected.retainedShows = [fixture.show]
            self.expected = expected
            id = try XCTUnwrap(expected.currentID)
            episode = try XCTUnwrap(expected.records[id]?.episode)
            catalog = try BaselineFixture.catalog()
            seed = try BaselineFixture.seed()
            url = try XCTUnwrap(services.databaseURL)
        }

        func open(onStep: @escaping @MainActor @Sendable (AppModel, LibraryStore.LaunchStep) async throws -> Void
                  = { _, _ in }) async throws -> AppModel {
            let app = AppModel(services: services)
            var store = try await LibraryStore.open(at: url)
            let (shows, loaded) = try await store.load(catalog: catalog)
            XCTAssertEqual(try Migrator().currentVersion(store.db.connect()), 2)
            XCTAssertTrue(loaded == expected)
            var state = loaded
            state.records = try await app.downloads.restore(store: store, library: loaded)
            XCTAssertTrue(state == expected)
            XCTAssertEqual(app.downloads.manifest[id]?.pins, [.manual])
            XCTAssertNotNil(app.downloads.verifiedMedia(for: episode))
            store.onLaunchStep = { [weak self, weak app] step in
                guard let self, let app else { return }
                self.steps.append(step)
                try await onStep(app, step)
            }
            app.install(state, catalog: shows, store: store)
            return app
        }

        func checkPublication(_ app: AppModel) async throws {
            let repository = try XCTUnwrap(app.episodes)
            let revision = try await repository.publishedRevision()
            XCTAssertEqual(revision?.id, seed.revision)
            var cursor: EpisodeRepository.Cursor?
            var ids: [String] = []
            repeat {
                let page = try await repository.discover(after: cursor, limit: 100)
                XCTAssertEqual(page.revision, revision)
                ids += page.episodes.map(\.id)
                cursor = page.next
            } while cursor != nil && ids.count < seed.episodes.count
            XCTAssertNil(cursor)
            XCTAssertEqual(ids.count, 972)
            XCTAssertTrue(Set(ids) == Set(seed.episodes.map(\.id)))
            XCTAssertTrue(app.library == expected)
            XCTAssertEqual(app.downloads.manifest[id]?.pins, [.manual])
            XCTAssertNotNil(app.downloads.verifiedMedia(for: episode))
        }

        func checkPreparedSnapshot(_ app: AppModel) async throws {
            XCTAssertNil(app.snapshotError)
            XCTAssertEqual(app.snapshot?.id, seed.revision)
            try await checkPublication(app)
        }

        func checkSearch(_ app: AppModel) async {
            await app.prepareSearch()
            XCTAssertNotNil(app.search)
            XCTAssertFalse(app.searchFailed)
            XCTAssertNil(app.error)
        }

        func verifyReopens() async throws {
            for _ in 0..<2 {
                steps.removeAll()
                let app = try await open()
                try await checkPublication(app)
                await app.prepareSnapshot()
                XCTAssertTrue(steps.isEmpty)
                XCTAssertEqual(app.snapshot?.id, seed.revision)
                await app.prepareSearch()
                let results = try await app.search?.search("Local episode")
                XCTAssertFalse(try XCTUnwrap(results).episodes.isEmpty)
                XCTAssertNil(app.snapshotError)
                XCTAssertNil(app.error)
            }
            XCTAssertEqual(services.fixtures?.dispatched, [:])
        }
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
        XCTAssertEqual(try Migrator().currentVersion(db.connect()), 2)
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
            XCTAssertEqual(try Migrator().currentVersion(store.db.connect()), 2)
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

    @MainActor
    func testBrokenVersionIsNotTreatedAsAnEmptyStore() async throws {
        let services = offlineServices()
        let url = try XCTUnwrap(services.databaseURL)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fixture = try await LegacyLibraryFixture.write(to: url)
        do {
            let db = try Database(url: url)
            try await db.write("CREATE (:RelateMigration {key: 'schema_version'})")
        }
        do {
            _ = try await LibraryStore.open(at: url)
            XCTFail("Opened a library with a malformed marker")
        } catch RelateError.unexpectedResult {}
        let app = AppModel(services: services)
        for repeated in [false, true] {
            await app.load()
            XCTAssertEqual(app.startupError?.category, .storage)
            XCTAssertEqual(app.startupError?.repeated, repeated)
            XCTAssertTrue(app.catalog.isEmpty)
            XCTAssertNil(app.episodes)
        }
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
