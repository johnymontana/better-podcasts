#if DEBUG
import Foundation
import Relate

extension SearchRepository {
    // Evaluation only. Production callers keep using ranked(_:mode:library:downloads:limit:).
    enum Experiment: CaseIterable, Sendable { case exactSemantic, hybrid }

    func evaluate(_ query: Query, mode: Experiment, using provider: any EmbeddingProvider,
                  library: Library, downloads: Downloads, limit: Int = 20) async throws -> [EpisodeHit] {
        try Task.checkCancellation()
        guard limit > 0 else { return [] }
        let term = query.searchTerm
        let request = term.isEmpty ? nil : await EmbeddingIndex.Request(term, using: provider)
        // Exclude missing files before any signal takes its top candidates.
        let files: Statement
        if query.localOnly {
            let ids = await MainActor.run {
                library.records.values.compactMap { record in
                    downloads.verifiedMedia(for: record.episode) == nil ? nil : record.episode.id
                }
            }
            files = try "AND e.id IN \(ids)"
        } else {
            files = ""
        }
        try Task.checkCancellation()
        let hits = try await store.db.read { tx in
            let scope = try Scope(query, files: files, in: tx)
            let size = max(60, limit)
            if let request, let hits = try scope.candidates(term, request: request, mode: mode,
                                                            library: library, size: size, in: tx) {
                return hits
            }
            guard term.isEmpty || Self.literal(term).0 else { return [] }
            return try scope.baseline(term, mode: .combined, library: library, limit: size, in: tx)
        }
        try Task.checkCancellation()
        guard query.localOnly else { return Array(hits.prefix(limit)) }
        // Refill from this snapshot's reserves if a file vanished during the read.
        return await MainActor.run {
            Array(hits.lazy.filter { downloads.verifiedMedia(for: $0.episode) != nil }.prefix(limit))
        }
    }
}

extension SearchRepository.Scope {
    // The graph list is independent of both text and vectors. Only carry IDs
    // through the common filter and hydrate the bounded union at the end.
    func candidates(_ term: String, request: EmbeddingIndex.Request, mode: SearchRepository.Experiment,
                    library: Library, size: Int, in tx: Transaction) throws -> [SearchRepository.EpisodeHit]? {
        let topics: Statement = query.topicIDs.isEmpty ? EpisodeRepository.effectiveTopics : ""
        let lower = term.lowercased()
        let rows = try tx.run("""
            \(listings)
            \(topics)
            WITH p, e, topic, \(EpisodeRepository.metadata) AS entry
            RETURN e.id AS id, p.id AS show, entry.duration AS duration, topic.id AS topic,
                   coalesce(\(votes)[p.id], 0) AS shared,
                   toLower(entry.title) = \(lower) OR toLower(p.title) = \(lower) OR toLower(p.author) = \(lower) AS exact
            ORDER BY shared DESC, id
            """)
        var shows: [String: String] = [:]
        var members: [String: Set<String>] = [:]
        var exact = Set<String>()
        var graph: [String] = []
        for row in rows {
            try Task.checkCancellation()
            let id: String = try row.get("id")
            guard try query.accepts(id: id, duration: row.get("duration"), in: library) else { continue }
            if let topic = try row.get("topic", as: String?.self) { members[topic, default: []].insert(id) }
            guard shows[id] == nil else { continue }
            let show: String = try row.get("show")
            shows[id] = show
            if evidence[show] != nil && graph.count < size { graph.append(id) }
            if try row.get("exact", as: Bool.self) { exact.insert(id) }
        }
        guard !shows.isEmpty else { return [] }
        let ids = Array(shows.keys)
        let useIndex = mode == .hybrid && ids.count > 16
        guard let best = try semanticMatches(request, ids: ids, members: members,
                                             indexLimit: useIndex ? size : nil, in: tx) else { return nil }
        let semantic = best.sorted {
            $0.value.score == $1.value.score ? $0.key < $1.key : $0.value.score > $1.value.score
        }.prefix(size).map(\.key)

        var keywords: [String] = []
        var passages: [String: String] = [:]
        var scores: [String: Double] = [:]
        var ordered = semantic
        if mode == .hybrid {
            keywords = Array(exact.sorted().prefix(size))
            let (indexed, phrase) = SearchRepository.literal(term)
            if indexed {
                let text = try tx.run("""
                    \(SearchRepository.episodeMatches(phrase, retainingEvidence: true))
                    WHERE e.id IN \(ids)
                    RETURN e.id AS id, score, passage ORDER BY score DESC, id LIMIT \(size)
                    """)
                for row in text {
                    let id: String = try row.get("id")
                    if !exact.contains(id) && keywords.count < size { keywords.append(id) }
                    passages[id] = try row.get("passage", as: String?.self)
                }
            }
            for list in [keywords, graph, semantic] {
                for (offset, id) in list.enumerated() {
                    scores[id, default: 0] += 1 / Double(60 + offset + 1)
                }
            }
            let ranked = scores.sorted {
                if exact.contains($0.key) != exact.contains($1.key) { return exact.contains($0.key) }
                return $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }
            var seen = Set<String>()
            var repeated: [String] = []
            ordered = []
            for (id, _) in ranked {
                guard let show = shows[id] else { continue }
                if seen.insert(show).inserted || exact.contains(id) { ordered.append(id) }
                else { repeated.append(id) }
            }
            ordered += repeated
        }
        try Task.checkCancellation()
        let entries = try tx.run("""
            UNWIND \(ordered) AS id MATCH (s:Player), (e:Episode {id:id})
            RETURN \(EpisodeRepository.metadata) AS entry
            """)
        var episodes: [String: Episode] = [:]
        for row in entries {
            let episode = try row.decode(Episode.self, column: "entry")
            episodes[episode.id] = episode
        }
        return ordered.compactMap { id in
            guard let episode = episodes[id] else { return nil }
            let text = keywords.contains(id)
            let shared = query.requireShared || (mode == .hybrid && graph.contains(id))
            return SearchRepository.EpisodeHit(
                episode: episode, snippet: text ? SearchRepository.excerpt(episode.summary, matching: term) : nil,
                supporters: shared ? evidence[episode.showID] ?? [] : [],
                semantic: semantic.contains(id) ? best[id] : nil, keywordPassageID: text ? passages[id] : nil,
                exactName: text && exact.contains(id), fusionScore: scores[id]
            )
        }
    }

    // A source can represent one note or an entire topic. Expand the
    // unquantized index window if duplicate evidence consumes a slot or
    // ties at the cutoff would make the order depend on index insertion.
    private func semanticMatches(_ request: EmbeddingIndex.Request, ids: [String], members: [String: Set<String>],
                                 indexLimit: Int?, in tx: Transaction) throws -> [String: LibraryStore.EmbeddingHit]? {
        let eligible: Statement = try """
            (v.kind = 'notes' AND v.sourceID IN \(ids))
            OR (v.kind = 'topic' AND v.sourceID IN \(Array(members.keys)))
            """
        var window = indexLimit.map { min(IndexJob.maximum, $0) }
        while true {
            guard let vectors = try request.scores(in: tx, eligible: eligible, indexLimit: window) else { return nil }
            var best: [String: LibraryStore.EmbeddingHit] = [:]
            for vector in vectors {
                let episodes = vector.kind == "notes" ? [vector.sourceID] : members[vector.sourceID, default: []]
                for id in episodes where best[id] == nil { best[id] = vector }
            }
            guard let count = window, let target = indexLimit, vectors.count == count, count < IndexJob.maximum,
                  let last = vectors.last else { return best }
            if best.values.lazy.filter({ $0.score > last.score }).prefix(target).count == target { return best }
            window = min(IndexJob.maximum, count * 2)
        }
    }
}
#endif
