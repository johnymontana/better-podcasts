import Relate
import XCTest
@testable import RelatedPodcasts

final class LibrarySchemaTests: XCTestCase {
    func testConflictingCatalogDefinitionsLeaveOriginalUntouched() async throws {
        let conflicts: [Statement] = [
            "CREATE INDEX episodes_v1 FOR (e:Episode) ON (e.title)",
            "CREATE CONSTRAINT episode_id FOR (e:Episode) REQUIRE e.other IS UNIQUE",
            "CREATE FULLTEXT INDEX mentions_v1 FOR (n:Post) ON EACH [n.context]",
            """
            CREATE VECTOR INDEX english_v1 FOR (v:EnglishVector) ON (v.value)
            WITH [v.space, v.revision] OPTIONS {indexConfig: {
                `vector.dimensions`: 256, `vector.similarity_function`: 'cosine',
                `vector.quantization.type`: 'NONE'}}
            """
        ]
        for conflict in conflicts {
            let url = try temporaryStore()
            do {
                let db = try Database(url: url)
                try await db.write(conflict)
                try await db.write("""
                    CREATE (:RelateMigration {key:'schema_version', version:1}),
                           (:Episode {id:'saved', saved:true, elapsed:23.125})
                    """)
                try await db.checkpointInBackground()
            }
            let original = try Data(contentsOf: url)
            do {
                _ = try await LibraryStore.open(at: url, embeddings: true)
                XCTFail("Accepted conflicting schema: \(conflict)")
            } catch {
                XCTAssertEqual(LibraryStore.OpenFailure(error), .storage)
            }
            XCTAssertTrue(try Data(contentsOf: url) == original)
            let db = try Database(url: url, readOnly: true)
            XCTAssertEqual(try Migrator().currentVersion(db.connect()), 1)
        }
    }

    func testUnusableStageOnlyBlocksAnUpgrade() async throws {
        let url = try temporaryStore()
        let fixture = try await LegacyLibraryFixture.write(to: url)
        do {
            let store = try await LibraryStore.open(at: url)
            try await store.checkpoint()
        }
        let stage = url.deletingLastPathComponent().appending(component: ".test.rl.schema-stage.rl")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        let sentinel = stage.appending(component: "unrelated")
        try Data([42]).write(to: sentinel)
        do {
            let store = try await LibraryStore.open(at: url)
            let (_, actual) = try await store.load(catalog: fixture.catalog)
            XCTAssertEqual(actual, fixture.library)
        }
        let original = try Data(contentsOf: url)
        do {
            _ = try await LibraryStore.open(at: url, embeddings: true)
            XCTFail("Reused an occupied staging path")
        } catch CocoaError.fileReadCorruptFile {}
        XCTAssertTrue(try Data(contentsOf: url) == original)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([42]))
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
        struct InterruptedOptIn: Error {}
        do {
            _ = try await LibrarySchema.shared.open(at: url, embeddings: true) { throw InterruptedOptIn() }
            XCTFail("Published an interrupted opt-in")
        } catch is InterruptedOptIn {}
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
}
