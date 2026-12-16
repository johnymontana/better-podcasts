import Foundation
import Relate

// Relate 1.6.0 publishes the manifest before its schema mirror. A checkpoint
// that changes the catalog can strand the bundle between those writes. Only
// a disposable sibling may cross that boundary (ADR-0037).
actor LibrarySchema {
    static let shared = LibrarySchema()
    struct NewerLibrary: Error {}

    private static let migrator: Migrator = {
        var migrations = Migrator()
        migrations.register(version: 1, [])
        migrations.register(version: 2, [])
        return migrations
    }()

    private static func checkedVersion(of db: Database) throws -> Int {
        let version = try migrator.currentVersion(db.connect())
        guard version >= 0 else { throw CocoaError(.fileReadCorruptFile) }
        guard version <= migrator.latestVersion else { throw NewerLibrary() }
        return version
    }

    private init() {}

    private static let base: [Statement] = [
        "CREATE CONSTRAINT show_id IF NOT EXISTS FOR (p:Podcast) REQUIRE p.id IS UNIQUE",
        "CREATE CONSTRAINT person_id IF NOT EXISTS FOR (n:Person) REQUIRE n.id IS UNIQUE",
        "CREATE CONSTRAINT topic_id IF NOT EXISTS FOR (t:Topic) REQUIRE t.id IS UNIQUE",
        "CREATE CONSTRAINT episode_id IF NOT EXISTS FOR (e:Episode) REQUIRE e.id IS UNIQUE",
        "CREATE CONSTRAINT playlist_id IF NOT EXISTS FOR (l:Playlist) REQUIRE l.id IS UNIQUE",
        "CREATE INDEX interacted IF NOT EXISTS FOR (e:Episode) ON (e.interacted)",
        "CREATE FULLTEXT INDEX shows_v1 IF NOT EXISTS FOR (p:Podcast) ON EACH [p.title, p.author]",
        "CREATE FULLTEXT INDEX episodes_v1 IF NOT EXISTS FOR (e:Episode) ON EACH [e.searchTitleV1, e.searchNotesV1]",
        "CREATE FULLTEXT INDEX notes_v1 IF NOT EXISTS FOR (d:Passage) ON EACH [d.text]",
        "CREATE FULLTEXT INDEX mentions_v1 IF NOT EXISTS FOR ()-[m:MENTIONS]-() ON EACH [m.context]"
    ]

    private static let vectors: [Statement] = [
        "CREATE CONSTRAINT english_id IF NOT EXISTS FOR (v:EnglishVector) REQUIRE v.id IS UNIQUE",
        """
        CREATE VECTOR INDEX english_v1 IF NOT EXISTS FOR (v:EnglishVector) ON (v.value)
        WITH [v.space, v.revision] OPTIONS {indexConfig: {
            `vector.dimensions`: 512, `vector.similarity_function`: 'cosine',
            `vector.quantization.type`: 'NONE'}}
        """
    ]

    // Derive the required catalog once per configuration from the same DDL
    // we install. Relate renders canonical definitions including entity,
    // properties, index type and vector settings. IF NOT EXISTS checks only names.
    private struct Plan {
        let statements: [Statement]
        let required: Set<String>

        init(_ statements: [Statement]) throws {
            let reference = try Database.inMemory()
            try Self.install(statements, in: reference)
            self.statements = statements
            required = try Self.catalog(reference)
        }

        private static func catalog(_ db: Database) throws -> Set<String> {
            let connection = try db.connect()
            let indexes = try connection.run("""
                SHOW INDEXES YIELD type, state, createStatement
                WHERE type <> 'LOOKUP' AND state = 'ONLINE' RETURN createStatement
                """)
            let constraints = try connection.run("SHOW CONSTRAINTS YIELD createStatement")
            return try Set((Array(indexes) + Array(constraints)).map { try $0.get("createStatement", as: String.self) })
        }

        func complete(_ db: Database) throws -> Bool {
            try required.isSubset(of: Self.catalog(db))
        }

        private static func install(_ statements: [Statement], in db: Database) throws {
            let connection = try db.connect()
            for statement in statements {
                try Task.checkCancellation()
                try connection.run(statement)
            }
        }

        func build(at url: URL) throws {
            let db = try Database(url: url)
            try Self.install(statements, in: db)
            try db.checkpoint()
        }
    }

    private var plans: [Bool: Plan] = [:]

    private func plan(embeddings: Bool) throws -> Plan {
        if let cached = plans[embeddings] { return cached }
        let plan = try Plan(embeddings ? Self.base + Self.vectors : Self.base)
        plans[embeddings] = plan
        return plan
    }

    // No suspension between inspecting the source, publishing the candidate
    // and taking the writer lease. Never open an unverified source writable:
    // even releasing a writable handle can trigger an automatic checkpoint.
    func open(at url: URL, embeddings: Bool,
              beforePublication: @Sendable () throws -> Void = {}) async throws -> Database {
        try prepare(at: url, embeddings: embeddings, beforePublication: beforePublication)
        let db = try Database(url: url)
        if try Self.checkedVersion(of: db) == 0 {
            // Committed batches are skipped if launch stops before version publication.
            while true {
                let batch = try await db.write("""
                    MATCH (e:Episode) WHERE e.interacted IS NULL
                    WITH e LIMIT 256 SET e.interacted = true RETURN e.id
                    """)
                if batch.isEmpty { break }
            }
        }
        try await Self.migrator.migrate(db)
        return db
    }

    private func prepare(at url: URL, embeddings: Bool, beforePublication: () throws -> Void) throws {
        let files = FileManager.default
        let parent = url.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let source = try hasBundle(at: url) ? Database(url: url, readOnly: true) : nil
        defer { withExtendedLifetime(source) {} }
        let version = try source.map(Self.checkedVersion) ?? 0
        let plan = try plan(embeddings: embeddings)
        let candidate = parent.appending(component: ".\(url.lastPathComponent).schema-stage.rl")
        if let source, version == Self.migrator.latestVersion, try plan.complete(source) {
            // An inaccessible scratch path cannot invalidate a healthy library.
            try? discardStage(at: candidate)
            return
        }

        try discardStage(at: candidate)
        defer { try? discardStage(at: candidate) }
        if source != nil { try files.copyItem(at: url, to: candidate) }
        try plan.build(at: candidate)
        do {
            let verified = try Database(url: candidate, readOnly: true)
            guard try Self.checkedVersion(of: verified) == version, try plan.complete(verified) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        try beforePublication()
        try Task.checkCancellation()
        if source == nil {
            try files.moveItem(at: candidate, to: url)
        } else if rename(candidate.path, url.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    // Only ENOENT means a fresh installation. A protected or unreadable
    // library must never take the create path.
    private func hasBundle(at url: URL) throws -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return true
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
    }

    private func discardStage(at url: URL) throws {
        if try hasBundle(at: url) { try FileManager.default.removeItem(at: url) }
    }
}
