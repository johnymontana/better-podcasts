import Foundation
import Relate

extension SearchRepository {
    static let isPublishedTranscript: Statement = """
        d.kind = 'transcript' AND d.revision = e.passageRevision AND e.transcript IS NOT NULL
        """

    struct PassageHit: Identifiable, Sendable {
        let id: String
        let parent: EpisodeHit
        var episode: Episode { parent.episode }
        let match: Transcript.Match
        let snippet: String
        let language: String
        let transcribedOnDevice: Bool
    }

    func passages(_ query: Query, library: Library, downloads: Downloads,
                  using provider: (any EmbeddingProvider)? = nil, limit: Int = 20) async throws -> [PassageHit] {
        let term = query.searchTerm.precomposedStringWithCanonicalMapping
        let (indexed, phrase) = Self.literal(term)
        guard indexed, limit > 0 else { return [] }
        let request: EmbeddingIndex.Request?
        if let provider { request = await EmbeddingIndex.Request(term, using: provider) }
        else { request = nil }
        return try await eligible(query, downloads: downloads, episode: { $0.episode }) { scope, tx in
            guard !(try tx.run("MATCH (d:Passage {kind:'transcript'}) RETURN 1 LIMIT 1")).isEmpty else { return [] }
            let keywords = try tx.run("""
                CALL db.index.fulltext.queryNodes('notes_v1', \(phrase)) YIELD node, score
                WHERE node.kind = 'transcript' RETURN node.id AS id, score
                """)
            var relevance: [String: Double] = [:]
            for row in keywords { relevance[try row.get("id")] = try row.get("score") }
            let ranks = try CypherValue(encoding: relevance)
            let vectors = try request?.scores(in: tx, eligible: "v.kind = 'transcript'") ?? []
            let scores = try CypherValue(encoding: Dictionary(uniqueKeysWithValues: vectors.map { ($0.id, $0.score) }))
            let related = try scope.related(keeping: "d, relevance, similarity")
            var results: [PassageHit] = []
            var seen = Set<String>()
            var offset = 0
            let size = 64
            while results.count < limit {
                try Task.checkCancellation()
                let rows = try tx.run("""
                    \(scope.listings)
                    MATCH (e)-[:HAS_PASSAGE]->(d:Passage)
                    WHERE \(Self.isPublishedTranscript)
                    WITH DISTINCT s,e,p,d, \(scores)[d.id] AS similarity,
                        \(ranks)[d.id] AS relevance
                    WHERE relevance IS NOT NULL OR similarity IS NOT NULL OR toLower(coalesce(d.normalized,d.text)) CONTAINS \(term.lowercased())
                    \(related)
                    RETURN \(scope.reasonColumns) \(EpisodeRepository.metadata) AS entry, d AS passage,
                        coalesce(\(scope.votes)[p.id],0) AS shared, coalesce(relevance,0.0) AS keyword,
                        coalesce(similarity,0.0) AS semantic, d.id AS id, d.revision AS revision, e.id AS episodeID, d.ordinal AS ordinal
                    ORDER BY shared DESC, keyword DESC, semantic DESC, episodeID, ordinal
                    SKIP \(offset) LIMIT \(size)
                    """)
                for row in rows {
                    guard let parent = try scope.episodeHit(row, library: library) else { continue }
                    let window = try row.decode(Transcript.Window.self, column: "passage")
                    let id: String = try row.get("id")
                    guard let revision = UUID(uuidString: try row.get("revision")) else { continue }
                    let body = window.text
                    let flat = body.replacingOccurrences(of: "\n", with: " ")
                    let range = Self.match(in: flat, term: term) ?? flat.startIndex..<flat.endIndex
                    let location = NSRange(range, in: flat)
                    let start = window.offset + location.location
                    let cue = body.utf16.prefix(location.location).filter { $0 == 10 }.count
                    let line = body.split(separator: "\n", omittingEmptySubsequences: false)[cue]
                    let key = line.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    guard seen.insert(key).inserted else { continue }
                    let match = Transcript.Match(revision: revision, cue: window.firstCue + cue,
                                                 span: start..<(start + location.length))
                    results.append(PassageHit(id: id, parent: parent, match: match,
                        snippet: Self.excerpt(flat, matching: term) ?? String(flat.prefix(160)),
                        language: window.language, transcribedOnDevice: window.transcribedOnDevice == true))
                    if results.count == limit { break }
                }
                if rows.count < size { break }
                offset += rows.count
            }
            return results
        }
    }
}
