import Foundation
import Relate

// A fixed registry. New widths or language spaces need their own schema.
// No identifiers from a model, query or feed are interpolated as Cypher.
enum EmbeddingIndex {
    static let english: Statement = """
        CREATE VECTOR INDEX english_v1 IF NOT EXISTS FOR (v:EnglishVector) ON (v.value)
        WITH [v.space, v.revision] OPTIONS {indexConfig: {
            `vector.dimensions`: 512, `vector.similarity_function`: 'cosine',
            `vector.quantization.type`: 'NONE'}}
        """

    static func registered(_ provider: any EmbeddingProvider) async -> EmbeddingSpace? {
        guard let space = await provider.space(for: "en"), space.language == "en", space.width == 512 else { return nil }
        return space
    }

    static func value(_ text: String, provider: any EmbeddingProvider, space: EmbeddingSpace) async -> CypherValue? {
        let normalized = text.precomposedStringWithCanonicalMapping
        guard let values = try? await provider.vector(for: normalized, in: space),
              values.count == space.width, values.contains(where: { $0 != 0 }),
              values.allSatisfy(\.isFinite) else { return nil }
        return try? CypherValue(vector: values)
    }
}

extension IndexJob {
    struct VectorBatch {
        let end: Int
        let space: String
        let items: [CypherValue]
        let skipped: [String]
    }

    // Continue in saved episode order, then canonical topic order. The
    // document read closes before any system model work begins.
    @concurrent
    func encode(_ progress: IndexProgress) async throws -> VectorBatch? {
        guard let embeddings, let cursor = progress.vectorCursor, let total = progress.vectorTotal,
              let space = await EmbeddingIndex.registered(embeddings),
              progress.space == nil || progress.space == space.fingerprint else { return nil }
        if cursor == 0 {
            try await store.db.write([
                "CREATE CONSTRAINT english_id IF NOT EXISTS FOR (v:EnglishVector) REQUIRE v.id IS UNIQUE",
                EmbeddingIndex.english
            ])
        }
        let end = min(total, cursor + batchSize)
        let topicStart = progress.total + (progress.transcriptCount ?? 0)
        let inputs = try await store.db.read("""
            MATCH (j:IndexJob {kind:'notes', revision:\(progress.revision)})
            CALL (j) {
                UNWIND j.ids[\(cursor)..\(min(progress.total, end))] AS id
                MATCH (e:Episode {id:id})-[:HAS_PASSAGE]->(d:Passage {kind:'notes'})
                WHERE d.revision = j.revision AND d.text = substring(e.summary, 0, 4096)
                RETURN d.id AS key, d.kind AS kind, id AS source, d.language AS language,
                    d.text AS text, d.sourceHash AS hash
                UNION ALL
                UNWIND j.passages[\(max(0, cursor - progress.total))..\(max(0, end - progress.total))] AS id
                MATCH (e:Episode)-[:HAS_PASSAGE]->(d:Passage {id:id})
                WHERE \(SearchRepository.isPublishedTranscript)
                RETURN d.id AS key, d.kind AS kind, e.id AS source, d.language AS language,
                    d.text AS text, d.sourceHash AS hash
                UNION ALL
                UNWIND j.topics[\(max(0, cursor - topicStart))..\(max(0, end - topicStart))] AS id
                MATCH (t:Topic {id:id}) WHERE t.revision = j.taxonomy
                RETURN 'topic:' + id AS key, 'topic' AS kind, id AS source, 'en' AS language,
                    t.label AS text, null AS hash
            }
            OPTIONAL MATCH (v:EnglishVector {id:key})
            RETURN key, kind, source, language, text, hash, v.space AS space, v.sourceHash AS oldHash,
                v.value IS NOT NULL AS cached
            """)
        guard inputs.count == end - cursor else { throw ChangedSource() }
        var items: [CypherValue] = []
        var skipped: [String] = []
        for row in inputs {
            try Task.checkCancellation()
            guard try row.get("language", as: String.self) == space.language else {
                skipped.append(try row.get("key"))
                continue
            }
            let text: String = try row.get("text")
            let hash = try row.get("hash", as: String?.self) ?? Data(text.precomposedStringWithCanonicalMapping.utf8).sha256Hex
            let cached = try row.get("cached", as: Bool.self) && row.get("space", as: String?.self) == space.fingerprint
                && row.get("oldHash", as: String?.self) == hash
            var item: [String: CypherValue] = try [
                "id": .string(row.get("key")), "kind": .string(row.get("kind")),
                "sourceID": .string(row.get("source")), "sourceHash": .string(hash)
            ]
            if !cached {
                guard let value = await EmbeddingIndex.value(text, provider: embeddings, space: space) else { return nil }
                item["value"] = value
            }
            items.append(.map(item))
        }
        guard await EmbeddingIndex.registered(embeddings) == space else { return nil }
        return VectorBatch(end: end, space: space.fingerprint, items: items, skipped: skipped)
    }

    func commit(_ batch: VectorBatch, to next: inout IndexProgress, in tx: Transaction) throws {
        guard let total = next.vectorTotal, total - next.total - (next.transcriptCount ?? 0) + (try Self.usage(in: tx)).passages <= cap else {
            throw ChangedSource()
        }
        let obsolete = try tx.run("""
            UNWIND \(CypherValue.list(batch.items)) AS item
            WITH item WHERE item.kind = 'transcript'
            OPTIONAL MATCH (e:Episode)-[:HAS_PASSAGE]->(d:Passage {id:item.id})
            WITH item, d, e WHERE d IS NULL OR NOT (\(SearchRepository.isPublishedTranscript))
            RETURN item.id
            """)
        guard obsolete.isEmpty else { throw ChangedSource() }
        if !batch.skipped.isEmpty {
            try tx.run("UNWIND \(batch.skipped) AS id MATCH (v:EnglishVector {id:id}) DELETE v")
        }
        let updated = try tx.run("""
            UNWIND \(CypherValue.list(batch.items)) AS item
            MERGE (v:EnglishVector {id:item.id})
            SET v.kind = item.kind, v.sourceID = item.sourceID, v.sourceHash = item.sourceHash,
                v.value = coalesce(item.value, v.value), v.space = \(batch.space), v.revision = \(next.revision)
            RETURN v.id
            """)
        guard updated.count == batch.items.count else { throw ChangedSource() }
        next.space = batch.space
        next.vectorCursor = batch.end
        if batch.end == total {
            try tx.run("""
                MATCH (s:Player)
                SET s.embeddingRevision = \(next.revision), s.embeddingSpace = \(batch.space),
                    s.embeddingTaxonomy = s.taxonomy
                """)
            next.stage = .ready
        }
    }
}

extension LibraryStore {
    // Evaluation supplies a provider explicitly. Return IDs and exact scores
    // for downstream eligibility and ranking, never the vector payloads.
    struct EmbeddingHit: Decodable, Sendable {
        let id: String
        let kind: String
        let sourceID: String
        let score: Double
    }

    func embeddingScores(_ text: String, language: String, using provider: any EmbeddingProvider) async throws -> [EmbeddingHit] {
        guard language == "en", let request = await EmbeddingIndex.Request(text, using: provider) else { return [] }
        return try await db.read { try request.scores(in: $0) ?? [] }
    }
}

extension EmbeddingIndex {
    struct Request: Sendable {
        let fingerprint: String
        let vector: CypherValue

        init?(_ text: String, using provider: any EmbeddingProvider) async {
            guard let space = await registered(provider),
                  let value = await EmbeddingIndex.value(text, provider: provider, space: space),
                  await registered(provider) == space else { return nil }
            fingerprint = space.fingerprint
            vector = value
        }

        // nil means no compatible generation. An empty list is a valid search.
        func scores(in tx: Transaction, eligible: Statement = "true",
                    indexLimit: Int? = nil) throws -> [LibraryStore.EmbeddingHit]? {
            guard let revision = try tx.run("""
                MATCH (s:Player) WHERE s.notesRevision = s.embeddingRevision
                    AND s.embeddingTaxonomy = s.taxonomy AND s.embeddingSpace = \(fingerprint)
                RETURN s.embeddingRevision AS revision
                """).first?.get("revision", as: String.self) else { return nil }
            try Task.checkCancellation()
            let search: Statement
            let score: Statement
            if let indexLimit {
                search = try """
                    SEARCH v IN (VECTOR INDEX english_v1 FOR \(vector)
                        WHERE v.space = \(fingerprint) AND v.revision = \(revision)
                        LIMIT \(indexLimit)) SCORE AS similarity
                    """
                score = "similarity"
            } else {
                search = ""
                score = try "vector.similarity.cosine(v.value, \(vector))"
            }
            let rows = try tx.run("""
                MATCH (s:Player), (v:EnglishVector)
                \(search)
                WHERE v.revision = \(revision) AND v.space = \(fingerprint) AND (\(eligible))
                    AND ((v.kind IN ['notes','transcript'] AND EXISTS {
                        MATCH (owner:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode {id:v.sourceID})
                            -[:HAS_PASSAGE]->(d:Passage {id:v.id})
                        WHERE p.catalog = s.catalog AND p.id = e.showID AND \(EpisodeRepository.isReadable)
                            AND d.kind = v.kind AND d.sourceHash = v.sourceHash
                            AND ((\(SearchRepository.isPublishedNote)) OR (\(SearchRepository.isPublishedTranscript)))
                    }) OR (v.kind = 'topic' AND EXISTS {
                        MATCH (t:Topic {id:v.sourceID}) WHERE t.revision = s.taxonomy
                    }))
                RETURN {id:v.id, kind:v.kind, sourceID:v.sourceID, score:\(score)} AS hit
                ORDER BY hit.score DESC, hit.id
                """)
            try Task.checkCancellation()
            return try rows.map { try $0.decode(LibraryStore.EmbeddingHit.self, column: "hit") }
        }
    }
}
