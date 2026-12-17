import Foundation
import NaturalLanguage
import Relate

struct IndexProgress: Decodable, Equatable, Sendable {
    enum Stage: String, Decodable, Sendable {
        case reclaim, transcripts, notes, compact, ready, embeddings, speech
    }

    let revision: String
    var stage: Stage
    var attempts: Int
    var cursor: Int
    let total: Int
    var stopped: Bool
    var vectorCursor: Int?
    let vectorTotal: Int?
    var transcriptCount: Int?
    var space: String?
    var complete: Bool { stage == .ready }
}

// Stages perform expensive work outside transactions and commit one restartable
// batch. The caller checks cancellation and playback pressure between batches.
protocol IndexStage: Sendable {
    func advance(_ progress: IndexProgress) async throws -> IndexProgress
}

struct IndexJob: IndexStage {
    let store: LibraryStore
    let cap: Int
    let batchSize: Int

    let embeddings: (any EmbeddingProvider)?

    static let maximum = 10_000

    init(store: LibraryStore, cap: Int = maximum, batchSize: Int = 32,
         embeddings: (any EmbeddingProvider)? = nil) {
        // A provider cannot add schema to the active writer. Keep the local
        // text fallback on both new and resumed jobs without a verified index.
        self.embeddings = store.supportsEmbeddings ? embeddings : nil
        self.store = store
        self.cap = min(Self.maximum, max(1, cap))
        self.batchSize = min(128, max(1, batchSize))
    }

    struct Usage: Equatable, Sendable {
        let passages: Int
        let textBytes: Int
    }

    // Never count only the published revision. An interrupted build and
    // detached passages still cost memory until reclaimed.
    static func usage(in tx: Transaction) throws -> Usage {
        let row = try tx.run("""
            MATCH (d:Passage) RETURN count(d) AS passages, coalesce(sum(d.textBytes), 0) AS bytes
            """).single()
        return try Usage(passages: row.get("passages"), textBytes: row.get("bytes"))
    }

    // Project only the cursor, never all 10,000 source IDs on each batch.
    private static let fields: Statement = """
        j{.revision, .stage, .attempts, .cursor, .total, .stopped, .vectorCursor, .vectorTotal, .transcriptCount, .space} AS progress
        """

    private static func progress(in tx: Transaction) throws -> IndexProgress? {
        try tx.run("MATCH (j:IndexJob {kind:'notes'}) RETURN \(fields) LIMIT 1")
            .first?.decode(IndexProgress.self, column: "progress")
    }

    func progress() async throws -> IndexProgress? {
        try await store.db.read { try Self.progress(in: $0) }
    }

    // Snapshot the bounded source IDs once. No text, documents or vectors
    // cross into the observed state. An explicit selection outranks recency.
    func start(selected: [String], manual: [String], pinned: [String]) async throws -> IndexProgress {
        try await store.db.write { tx in
            let reserved = try tx.run("""
                MATCH (d:Passage) WHERE coalesce(d.kind, '') <> 'notes' RETURN count(d) AS occupied
                """).single().get("occupied", as: Int.self)
            let available = max(0, cap - reserved)
            let rows = try tx.run("""
                MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
                WHERE p.catalog = s.catalog AND \(EpisodeRepository.isReadable)
                    AND coalesce(e.summary, '') <> ''
                RETURN e.id AS id, CASE WHEN e.id IN \(selected) THEN 0
                    WHEN e.id IN \(manual) THEN 1 WHEN e.id IN \(pinned) THEN 2
                    WHEN e.saved = true THEN 3 ELSE 4 END AS priority,
                    coalesce(e.published, \(Date.distantPast)) AS stamp
                ORDER BY priority, stamp DESC, id LIMIT \(available)
                """)
            let ids = try rows.map { try $0.get("id", as: String.self) }
            let topics = embeddings == nil ? [] : store.taxonomy.topics.prefix(available - ids.count).map(\.id)
            let passages: [String] = embeddings == nil ? [] : try tx.run("""
                MATCH (e:Episode)-[:HAS_PASSAGE]->(d:Passage)
                WHERE \(SearchRepository.isPublishedTranscript)
                RETURN d.id AS id, d.ordinal AS ordinal,
                       CASE WHEN e.id IN \(selected) THEN 0 WHEN e.downloaded = true THEN 1 ELSE 2 END AS priority
                ORDER BY priority, ordinal, id LIMIT \(reserved)
                """).map { try $0.get("id") }
            let vectorTotal: Int? = embeddings == nil ? nil : ids.count + passages.count + topics.count
            return try tx.run("""
                MATCH (s:Player) MERGE (j:IndexJob {kind:'notes'})
                SET j.ids = \(ids), j.total = \(ids.count), j.revision = \(UUID().uuidString),
                    j.cursor = 0, j.stage = 'reclaim', j.attempts = 1, j.stopped = false,
                    j.catalog = s.catalog, j.seed = s.seed, j.feed = s.feedRevision,
                    j.taxonomy = s.taxonomy, j.topics = \(topics), j.space = null,
                    j.passages = \(passages), j.transcriptCount = \(passages.count),
                    j.vectorCursor = \(vectorTotal.map { _ in 0 }), j.vectorTotal = \(vectorTotal)
                RETURN \(Self.fields)
                """).single().decode(IndexProgress.self, column: "progress")
        }
    }

    func stop() async throws {
        try await store.db.write("MATCH (j:IndexJob {kind:'notes'}) WHERE j.stage <> 'ready' SET j.stopped = true")
    }

    func resume() async throws -> IndexProgress {
        try await store.db.write { tx in
            try tx.run("""
                MATCH (j:IndexJob {kind:'notes'}) WHERE j.stage <> 'ready'
                SET j.attempts = j.attempts + 1, j.stopped = false RETURN \(Self.fields)
                """).single().decode(IndexProgress.self, column: "progress")
        }
    }

    struct ChangedSource: Error {}

    private struct Note: Encodable, Sendable {
        let sourceID: String
        let text: String
        let sourceHash: String
        let textBytes: Int
        let language: String
    }

    @concurrent
    private func notes(_ progress: IndexProgress) async throws -> [Note] {
        let end = min(progress.total, progress.cursor + batchSize)
        let rows = try await store.db.read("""
            MATCH (j:IndexJob {kind:'notes', revision:\(progress.revision)})
            UNWIND j.ids[\(progress.cursor)..\(end)] AS id MATCH (e:Episode {id:id})
            RETURN e.id AS id, substring(e.summary, 0, 4096) AS text
            """)
        return try rows.map { row in
            try Task.checkCancellation()
            let text: String = try row.get("text")
            let normalized = text.precomposedStringWithCanonicalMapping
            return try Note(sourceID: row.get("id"), text: text, sourceHash: Data(normalized.utf8).sha256Hex,
                            textBytes: text.utf8.count, language: NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "und")
        }
    }

    func advance(_ progress: IndexProgress) async throws -> IndexProgress {
        try Task.checkCancellation()
        let batch = progress.stage == .notes ? try await notes(progress) : []
        let vectors = progress.stage == .embeddings ? try await encode(progress) : nil
        try Task.checkCancellation()
        return try await store.db.write { tx in
            guard let current = try Self.progress(in: tx), current.revision == progress.revision else {
                throw CancellationError()
            }
            // A repeated delivery cannot append the same range twice.
            guard current == progress, !current.stopped, !current.complete else { return current }
            let valid = try tx.run("""
                MATCH (s:Player), (j:IndexJob {kind:'notes'})
                WHERE s.catalog = j.catalog AND coalesce(s.seed, '') = coalesce(j.seed, '')
                    AND coalesce(s.feedRevision, '') = coalesce(j.feed, '')
                    AND (j.taxonomy IS NULL OR s.taxonomy = j.taxonomy)
                    AND (j.stage <> 'embeddings' OR j.revision = s.notesRevision)
                RETURN j.total AS total
                """)
            guard !valid.isEmpty, current.total <= cap else { throw ChangedSource() }

            var next = current
            switch current.stage {
            case .reclaim:
                // Reconstruct each old fallback and retire its derived copy
                // together. This works even when one generation fills the cap.
                let old = try tx.run("""
                    MATCH (d:Passage {kind:'notes'}) WITH d LIMIT \(batchSize)
                    OPTIONAL MATCH (e:Episode)-[:HAS_PASSAGE]->(d)
                    SET e.searchNotesV1 = substring(coalesce(e.summary, ''), 0, 4096)
                    DETACH DELETE d RETURN 1 AS deleted
                    """)
                let removed = try tx.run("""
                    MATCH (j:IndexJob {kind:'notes'}), (v:EnglishVector)
                    WHERE j.vectorTotal IS NULL OR NOT (v.sourceID IN j.ids AND v.kind = 'notes'
                        OR v.sourceID IN j.topics AND v.kind = 'topic'
                        OR v.kind = 'transcript' AND v.id IN coalesce(j.passages,[]))
                    WITH v LIMIT \(batchSize) DELETE v RETURN 1 AS deleted
                    """)
                try tx.run("MATCH (s:Player) REMOVE s.embeddingRevision, s.embeddingSpace")
                if old.count < batchSize && removed.count < batchSize {
                    try tx.run("MATCH (s:Player) REMOVE s.notesRevision")
                    next.stage = .notes
                }
            case .notes:
                let end = min(current.total, current.cursor + batchSize)
                guard batch.count == end - current.cursor,
                      try Self.usage(in: tx).passages + batch.count <= cap else { throw ChangedSource() }
                let added = try tx.run("""
                    UNWIND \(try CypherValue(encoding: batch)) AS item
                    MATCH (e:Episode {id:item.sourceID}) WHERE substring(e.summary, 0, 4096) = item.text
                    CREATE (e)-[:HAS_PASSAGE]->(d:Passage)
                    SET d += item, d.kind = 'notes', d.ordinal = 0, d.id = 'notes:' + e.id + ':0',
                        d.revision = \(current.revision)
                    RETURN e.id
                    """)
                guard added.count == batch.count else { throw ChangedSource() }
                next.cursor = end
                if end == current.total {
                    let verified = try tx.run("""
                        MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)-[:HAS_PASSAGE]->(d:Passage)
                        WHERE d.revision = \(current.revision) AND p.catalog = s.catalog
                            AND \(EpisodeRepository.isReadable) AND d.text = substring(e.summary, 0, 4096)
                        RETURN count(d) AS total
                        """).single().get("total", as: Int.self)
                    guard verified == end else { throw ChangedSource() }
                    try tx.run("MATCH (s:Player) SET s.notesRevision = \(current.revision)")
                    next.stage = .compact
                }
            case .compact:
                let updated = try tx.run("""
                    MATCH (e:Episode)-[:HAS_PASSAGE]->(d:Passage {revision:\(current.revision)})
                    WHERE e.searchNotesV1 <> '' AND d.text = e.searchNotesV1
                    WITH e LIMIT \(batchSize) SET e.searchNotesV1 = '' RETURN e.id
                    """)
                if updated.count < batchSize {
                    next.stage = next.vectorTotal == nil ? .ready : .embeddings
                }
            case .embeddings:
                if let vectors {
                    try commit(vectors, to: &next, in: tx)
                } else {
                    // A missing, changed or failed encoder cannot unpublish text.
                    next.stage = .ready
                }
            default:
                throw ChangedSource()
            }
            try tx.run("""
                MATCH (j:IndexJob {kind:'notes'}), (s:Player)
                SET j.stage = \(next.stage.rawValue), j.cursor = \(next.cursor),
                    j.vectorCursor = \(next.vectorCursor), j.space = \(next.space),
                    s.noteIndex = CASE WHEN \(current.stage == .embeddings) THEN s.noteIndex ELSE \(UUID().uuidString) END
                """)
            return next
        }
    }
}
