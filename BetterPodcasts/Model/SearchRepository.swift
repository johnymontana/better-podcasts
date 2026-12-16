import Foundation
import Relate

struct SearchRepository: Sendable {
    let store: LibraryStore

    static let isPublishedNote: Statement = """
        d.kind = 'notes' AND d.revision = owner.notesRevision AND d.text = substring(e.summary, 0, 4096)
        """

    private static var hasPublishedNote: Statement {
        get throws {
            try "EXISTS { MATCH (owner:Player), (e)-[:HAS_PASSAGE]->(d:Passage) WHERE \(isPublishedNote) }"
        }
    }

    // Keep bounded fallback text until the published passage takes over.
    static var indexEpisode: Statement {
        get throws {
            try """
            SET e.searchTitleV1 = substring(coalesce(e.title, ''), 0, 512),
                e.searchNotesV1 = CASE WHEN e.searchNotesV1 = '' AND \(hasPublishedNote)
                    THEN '' ELSE substring(coalesce(e.summary, ''), 0, 4096) END
            """
        }
    }

    func prepare(afterSchema: @MainActor @Sendable () async -> Void = {}) async throws {
        #if DEBUG
        try await store.onLaunchStep?(.creatingIndexes)
        #endif
        try await store.db.write([
            "CREATE FULLTEXT INDEX shows_v1 IF NOT EXISTS FOR (p:Podcast) ON EACH [p.title, p.author]",
            "CREATE FULLTEXT INDEX episodes_v1 IF NOT EXISTS FOR (e:Episode) ON EACH [e.searchTitleV1, e.searchNotesV1]",
            "CREATE FULLTEXT INDEX notes_v1 IF NOT EXISTS FOR (d:Passage) ON EACH [d.text]",
            "CREATE FULLTEXT INDEX mentions_v1 IF NOT EXISTS FOR ()-[m:MENTIONS]-() ON EACH [m.context]"
        ])
        #if DEBUG
        try await store.onLaunchStep?(.createdIndexes)
        #endif
        await afterSchema()
        // Existing libraries may have stopped midway through the backfill.
        while true {
            try Task.checkCancellation()
            let rows = try await store.db.write("""
                MATCH (e:Episode) WHERE e.searchTitleV1 IS NULL OR e.searchNotesV1 IS NULL
                    OR (e.searchNotesV1 = '' AND e.summary <> '' AND NOT \(Self.hasPublishedNote))
                WITH e LIMIT 128 \(Self.indexEpisode) RETURN e.id
                """)
            if rows.count < 128 { break }
        }
    }

    struct SharedTopic: Sendable {
        let origin: TopicEvidence
        let inherited: Bool
    }

    struct EpisodeHit: Identifiable, Sendable {
        let episode: Episode
        let snippet: String?
        var supporters: [DiscussionRepository.Supporter] = []
        var sharedTopic: SharedTopic?
        var semantic: LibraryStore.EmbeddingHit?
        var keywordPassageID: String?
        var exactName = false
        var fusionScore: Double?
        var id: String { episode.id }
    }

    struct Comment: Identifiable, Sendable {
        let post: Int
        let showID: String
        let snippet: String
        var id: String { "\(post).\(showID)" }
    }

    fileprivate struct Revision: Decodable, Equatable, Sendable {
        let catalog: String
        let taxonomy: Int
        let seed: String?
        let feedRevision: String?
        let discussion: String?
        let noteIndex: String?
    }

    struct Cursor: Sendable, Equatable {
        fileprivate let revision: Revision
        fileprivate let term: String
        fileprivate let topicID: String?
        fileprivate let offset: Int
    }

    struct Page: Sendable {
        var shows: [Podcast] = []
        var episodes: [EpisodeHit] = []
        var comments: [Comment] = []
        var next: Cursor?
    }

    // Collapse a hit on both the title and notes before applying any window.
    // A correction is immediately searchable via the publisher's fallback,
    // even if a job stopped between building and compacting this episode.
    static func episodeMatches(_ phrase: String, retainingEvidence: Bool = false) throws -> Statement {
        let collapse: Statement = retainingEvidence ? """
            WITH e, score, passage ORDER BY score DESC, passage
            WITH e, max(score) AS score, head(collect({id:passage})).id AS passage
            """ : "WITH e, max(score) AS score"
        return try """
        CALL {
            CALL db.index.fulltext.queryNodes('episodes_v1', \(phrase)) YIELD node, score
            RETURN node AS e, score, null AS passage
            UNION ALL
            CALL db.index.fulltext.queryNodes('notes_v1', \(phrase)) YIELD node AS d, score
            MATCH (owner:Player), (e:Episode)-[:HAS_PASSAGE]->(d)
            WHERE \(isPublishedNote)
            RETURN e, score, d.id AS passage
        }
        \(collapse)
        """
    }

    static func literal(_ term: String) -> (Bool, String) {
        let indexed = term.rangeOfCharacter(from: .alphanumerics) != nil
        let phrase = "\"" + term.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        return (indexed, phrase)
    }

    // Analyzed phrase only. Quotes, operators and wildcards in user text
    // are literals. Keep the original punctuation for the name lookup.
    func search(_ query: String, topicID: String? = nil, after: Cursor? = nil, limit: Int = 20) async throws -> Page {
        try Task.checkCancellation()
        let term = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        guard !term.isEmpty else { return Page() }
        let (indexed, phrase) = Self.literal(term)
        let size = min(100, max(1, limit))
        let offset = after?.offset ?? 0
        let page = try await store.db.read { tx in
            let revision = try tx.run("MATCH (s:Player) RETURN s LIMIT 1")
                .single().decode(Revision.self, column: "s")
            if let after, after.revision != revision || after.term != term || after.topicID != topicID {
                throw EpisodeRepository.ExpiredCursor()
            }
            let window: Statement = try "SKIP \(offset) LIMIT \(size + 1)"
            var topic: Statement = ""
            if let topicID { topic = try "MATCH (p)-[:ABOUT]->(:Topic {id: \(topicID)})" }
            let names: Statement = indexed ? try """
                CALL db.index.fulltext.queryNodes('shows_v1', \(phrase)) YIELD node
                WITH collect(node.id) AS matches
                """ : "WITH [] AS matches"
            let lower = term.lowercased()
            let shows = try tx.run("""
                \(names)
                MATCH (s:Player), (p:Podcast)
                WHERE p.catalog = s.catalog AND (p.id IN matches OR toLower(p.title) CONTAINS \(lower)
                    OR toLower(p.author) CONTAINS \(lower))
                \(topic)
                RETURN p, toLower(p.title) = \(lower) OR toLower(p.author) = \(lower) AS exact
                ORDER BY exact DESC, p.title, p.id \(window)
                """)
            var result = Page(shows: try shows.prefix(size).map { try $0.decode(Podcast.self, column: "p") })
            var more = shows.count > size
            if indexed {
                var episodeTopic: Statement = ""
                if let topicID { episodeTopic = try "\(EpisodeRepository.effectiveTopics) WHERE topic.id = \(topicID)" }
                let episodes = try tx.run("""
                    \(Self.episodeMatches(phrase))
                    MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e)
                    WHERE p.catalog = s.catalog AND p.id = e.showID AND \(EpisodeRepository.isReadable)
                    \(episodeTopic)
                    RETURN DISTINCT \(EpisodeRepository.metadata) AS entry, substring(coalesce(e.summary, ''), 0, 4096) AS notes, score, e.id AS id
                    ORDER BY score DESC, id \(window)
                    """)
                result.episodes = try episodes.prefix(size).map {
                    try EpisodeHit(episode: $0.decode(Episode.self, column: "entry"),
                                   snippet: Self.excerpt($0.get("notes"), matching: term))
                }
                let comments = try tx.run("""
                    CALL db.index.fulltext.queryRelationships('mentions_v1', \(phrase)) YIELD relationship AS m, score
                    MATCH (s:Player), (n:Post)-[m:MENTIONS]->(p:Podcast)
                    WHERE p.catalog = s.catalog AND n.revision = s.discussion AND n.state = 'present'
                    \(topic)
                    RETURN n.id AS post, p.id AS showID, m.context AS context, score
                    ORDER BY score DESC, post, showID \(window)
                    """)
                result.comments = try comments.prefix(size).map {
                    let context: String = try $0.get("context")
                    return try Comment(post: $0.get("post"), showID: $0.get("showID"),
                                       snippet: Self.excerpt(context, matching: term) ?? String(context.prefix(160)))
                }
                more = more || episodes.count > size || comments.count > size
            }
            if more { result.next = Cursor(revision: revision, term: term, topicID: topicID, offset: offset + size) }
            return result
        }
        try Task.checkCancellation()
        return page
    }

    static func match(in text: String, term: String) -> Range<String.Index>? {
        let literal = term.trimmingCharacters(in: .punctuationCharacters)
        let words = term.split { !$0.isNumber && !$0.isLetter }
        return text.localizedStandardRange(of: term)
                ?? text.localizedStandardRange(of: literal)
                ?? words.lazy.compactMap({ text.localizedStandardRange(of: String($0)) }).first
    }

    static func excerpt(_ text: String, matching term: String) -> String? {
        guard let match = match(in: text, term: term) else { return nil }
        let start = text.index(match.lowerBound, offsetBy: -48, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: 160, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }
}

extension SearchRepository {
    enum Ranking: CaseIterable, Sendable { case keyword, graph, combined }

    struct Query: Hashable, Sendable {
        var term = ""
        var topicIDs: Set<String> = []
        var seedShowID: String?
        var seedEpisodeID: String?
        var requireShared = false
        var unfinished = false
        var maxMinutes: Int?
        var localOnly = false
        var showID: String?

        // Only a single topic and a nonempty phrase can narrow the mixed
        // show, comment and episode results. Listening filters rank episodes.
        var episodeOnly: Bool {
            seedEpisodeID != nil || seedShowID != nil || showID != nil || localOnly || unfinished
                || maxMinutes != nil || topicIDs.count > 1 || (searchTerm.isEmpty && !topicIDs.isEmpty)
        }

        var searchTerm: String { String(term.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256)) }

        func accepts(_ episode: Episode, in library: Library) -> Bool {
            accepts(id: episode.id, duration: episode.duration, in: library)
        }

        func accepts(id: String, duration: Double, in library: Library) -> Bool {
            if unfinished, library.records[id]?.finished == true { return false }
            guard let maxMinutes else { return true }
            guard let seconds = SearchRepository.remainingSeconds(id: id, duration: duration, in: library) else { return false }
            return seconds <= Double(maxMinutes) * 60
        }
    }

    static func remainingSeconds(_ episode: Episode, in library: Library, verifiedDuration: Double? = nil) -> Double? {
        remainingSeconds(id: episode.id, duration: episode.duration, in: library, verifiedDuration: verifiedDuration)
    }

    private static func remainingSeconds(id: String, duration published: Double, in library: Library,
                                         verifiedDuration: Double? = nil) -> Double? {
        let record = library.records[id]
        let measured = record?.duration ?? 0
        let known = measured > 0 ? measured : published
        let duration = verifiedDuration ?? known
        let elapsed = record?.resumeAt ?? 0
        // A stale listing past its resume point causes Playback.start to reset to zero.
        if verifiedDuration != nil, published > 0, elapsed >= published { return nil }
        guard known.isFinite, known > 0, elapsed < known, duration.isFinite, duration > elapsed,
              elapsed.isFinite, elapsed >= 0,
              library.rate.isFinite, library.rate > 0 else { return nil }
        return (duration - elapsed) / Double(library.rate)
    }

    // Rank only readable episodes matching the phrase and hard filters.
    func ranked(_ query: Query, mode: Ranking = .combined, library: Library,
                downloads: Downloads, limit: Int = 20) async throws -> [EpisodeHit] {
        let term = query.searchTerm
        let (indexed, _) = Self.literal(term)
        guard limit > 0, term.isEmpty || indexed else { return [] }
        return try await eligible(query, downloads: downloads, episode: { $0.episode }) { scope, tx in
            try scope.baseline(term, mode: mode, library: library, limit: limit, in: tx)
        }
    }

    // Transcript and episode results share the same prefilter and media
    // recheck. Refill past stale files before returning the requested window.
    func eligible<Hit: Sendable>(_ query: Query, downloads: Downloads,
                                 episode: @Sendable @escaping (Hit) -> Episode,
                                 read: @Sendable @escaping (Scope, Transaction) throws -> [Hit]) async throws -> [Hit] {
        var stale = Set<String>()
        while true {
            try Task.checkCancellation()
            let hits = try await store.db.read { [stale] tx in
                let files: Statement = stale.isEmpty ? "" : try "AND NOT e.id IN \(Array(stale))"
                return try read(Scope(query, files: files, in: tx), tx)
            }
            try Task.checkCancellation()
            guard query.localOnly else { return hits }
            let ids = hits.map { episode($0).id }
            let ready = await downloads.readyAudio(for: ids)
            let verified = try await downloads.verifiedIDs(in: ready)
            let missing = Set(ids).subtracting(verified)
            if missing.isEmpty { return hits }
            stale.formUnion(missing)
        }
    }

    // One recommendation revision and one listing predicate for every path.
    struct Scope {
        let query: Query
        let evidence: [String: [DiscussionRepository.Supporter]]
        let votes: CypherValue
        let listings: Statement
        private let originTopics: [TopicEvidence]
        let reasonColumns: Statement

        init(_ query: Query, files: Statement = "", in tx: Transaction) throws {
            self.query = query
            var evidence: [String: [DiscussionRepository.Supporter]] = [:]
            if let seed = query.seedShowID {
                while true {
                    try Task.checkCancellation()
                    let batch = try DiscussionRepository.recommendations(for: seed, in: tx,
                                                                         offset: evidence.count, limit: 64)
                    for item in batch { evidence[item.id] = item.supporters }
                    if batch.count < 64 { break }
                }
            }
            self.evidence = evidence
            votes = try CypherValue(encoding: evidence.mapValues(\.count))
            var filters: Statement = ""
            if query.requireShared {
                filters = try "AND p.id IN \(Array(evidence.keys))"
            }
            if let show = query.showID {
                filters = try "\(filters) AND p.id = \(show)"
            }
            if let origin = query.seedEpisodeID {
                filters = try "\(filters) AND e.id <> \(origin)"
                originTopics = try EpisodeRepository.topics(for: origin, visibility: EpisodeRepository.isReadable, in: tx)
                reasonColumns = "sharedTopic, inherited,"
            } else {
                originTopics = []
                reasonColumns = ""
            }
            if query.localOnly {
                filters = try "\(filters) AND e.downloaded = true \(files)"
            }
            if !query.topicIDs.isEmpty {
                filters = try "\(filters) \(EpisodeRepository.effectiveTopics) WHERE topic.id IN \(Array(query.topicIDs))"
            }
            listings = try """
                MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
                WHERE p.catalog = s.catalog AND p.id = e.showID AND \(EpisodeRepository.isReadable)
                \(filters)
                """
        }

        // Drop the listener's topic bindings and compare all effective topics.
        // Preserve the match and its scores while collapsing multiple shared tags.
        func related(keeping columns: Statement) throws -> Statement {
            guard query.seedEpisodeID != nil else { return "" }
            let ids = originTopics.map(\.topic.id)
            return try """
                WITH DISTINCT s, p, e, \(columns)
                \(EpisodeRepository.effectiveTopics)
                WITH s, p, e, \(columns), inherited, min(CASE WHEN topic.id IN \(ids) THEN topic.id END) AS sharedTopic
                WHERE sharedTopic IS NOT NULL OR p.id IN \(Array(evidence.keys))
                """
        }

        func episodeHit(_ row: Record, library: Library, matching term: String? = nil) throws -> EpisodeHit? {
            let episode = try row.decode(Episode.self, column: "entry")
            guard query.accepts(episode, in: library) else { return nil }
            let snippet = try term.flatMap { try SearchRepository.excerpt(row.get("notes"), matching: $0) }
            var hit = EpisodeHit(episode: episode, snippet: snippet, supporters: evidence[episode.showID] ?? [])
            if !originTopics.isEmpty, let id = try row.get("sharedTopic", as: String?.self),
               let origin = originTopics.first(where: { $0.topic.id == id }) {
                hit.sharedTopic = try SharedTopic(origin: origin, inherited: row.get("inherited"))
            }
            return hit
        }

        func baseline(_ term: String, mode: Ranking, library: Library, limit: Int,
                      in tx: Transaction) throws -> [EpisodeHit] {
            let (indexed, phrase) = SearchRepository.literal(term)
            let text: Statement = indexed ? try SearchRepository.episodeMatches(phrase) : "WITH 0 AS score"
            let order: Statement = switch mode {
            case .keyword: "score DESC, id"
            case .graph: "shared DESC, id"
            case .combined: "shared DESC, score DESC, id"
            }
            let related = try self.related(keeping: "score")
            var results: [EpisodeHit] = []
            var offset = 0
            let size = min(100, max(20, limit))
            while results.count < limit {
                try Task.checkCancellation()
                let rows = try tx.run("""
                    \(text)
                    \(listings)
                    \(related)
                    RETURN DISTINCT \(reasonColumns) \(EpisodeRepository.metadata) AS entry, substring(coalesce(e.summary, ''), 0, 4096) AS notes,
                           score, coalesce(\(votes)[p.id], 0) AS shared, e.id AS id
                    ORDER BY \(order) SKIP \(offset) LIMIT \(size)
                    """)
                for row in rows {
                    guard let hit = try episodeHit(row, library: library, matching: indexed ? term : nil) else { continue }
                    results.append(hit)
                    if results.count == limit { break }
                }
                if rows.count < size { break }
                offset += rows.count
            }
            return results
        }
    }
}
