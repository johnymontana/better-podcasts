import Foundation
import Relate

// Relate 1.6.0 publishes the manifest before its schema mirror. A checkpoint
// that changes the catalog can strand the bundle between those writes. Only
// a disposable sibling may cross that boundary (ADR-0037).
actor LibrarySchema {
    static let shared = LibrarySchema()
    static let revision = 2
    struct NewerLibrary: Error {}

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

    // No suspension between inspecting the source, publishing the candidate
    // and taking the writer lease. Never open an unverified source writable:
    // even releasing a writable handle can trigger an automatic checkpoint.
    func open(at url: URL, embeddings: Bool,
              beforePublication: @Sendable () throws -> Void = {}) throws -> Database {
        try prepare(at: url, embeddings: embeddings, beforePublication: beforePublication)
        return try Database(url: url)
    }

    private func prepare(at url: URL, embeddings: Bool, beforePublication: () throws -> Void) throws {
        let files = FileManager.default
        let parent = url.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let source = try hasBundle(at: url) ? Database(url: url, readOnly: true) : nil
        defer { withExtendedLifetime(source) {} }
        let version = try source.map { try Migrator().currentVersion($0.connect()) } ?? 0
        guard version >= 0 else { throw CocoaError(.fileReadCorruptFile) }
        guard version <= Self.revision else { throw NewerLibrary() }
        // A killed upgrade can leave this private scratch file. It is never
        // authoritative. Clean it up even when the next launch skips vectors.
        let candidate = parent.appending(component: ".\(url.lastPathComponent).schema-stage.rl")
        if try hasBundle(at: candidate) { try files.removeItem(at: candidate) }
        if let source, version == Self.revision, try complete(source, embeddings: embeddings) { return }

        defer { try? files.removeItem(at: candidate) }
        if source != nil { try files.copyItem(at: url, to: candidate) }
        try build(at: candidate, embeddings: embeddings)
        do {
            let verified = try Database(url: candidate, readOnly: true)
            guard try Migrator().currentVersion(verified.connect()) == version,
                  try complete(verified, embeddings: embeddings) else {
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

    private func build(at url: URL, embeddings: Bool) throws {
        let db = try Database(url: url)
        let connection = try db.connect()
        for statement in Self.base + (embeddings ? Self.vectors : []) {
            try Task.checkCancellation()
            try connection.run(statement)
        }
        try db.checkpoint()
    }

    private func complete(_ db: Database, embeddings: Bool) throws -> Bool {
        let connection = try db.connect()
        let indexes = try Set(connection.run("SHOW INDEXES").map { try $0.get("name", as: String.self) })
        let constraints = try Set(connection.run("SHOW CONSTRAINTS").map { try $0.get("name", as: String.self) })
        return indexes.isSuperset(of: ["interacted", "shows_v1", "episodes_v1", "notes_v1", "mentions_v1"])
            && constraints.isSuperset(of: ["show_id", "person_id", "topic_id", "episode_id", "playlist_id"])
            && (!embeddings || (indexes.contains("english_v1") && constraints.contains("english_id")))
    }
}
