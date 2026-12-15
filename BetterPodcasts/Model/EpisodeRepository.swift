import Foundation
import Relate

struct EpisodeRepository: Sendable {
    let store: LibraryStore

    struct Seed: Sendable {
        let revision: String
        let captured: String
        let episodes: [Episode]

        init(data: Data, expectedHash: String) throws {
            struct Document: Decodable {
                let format: Int
                let captured: String
                let episodes: [Episode]
            }
            let hash = data.sha256Hex
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            let document = try decoder.decode(Document.self, from: data)
            guard hash == expectedHash, document.format == 1, document.captured.count == 10,
                  ISO8601DateFormatter().date(from: document.captured + "T00:00:00Z") != nil,
                  Set(document.episodes.map(\.id)).count == document.episodes.count
            else { throw CocoaError(.fileReadCorruptFile) }
            revision = hash
            captured = document.captured
            episodes = document.episodes
        }

        @concurrent
        static func bundled(services: AppServices = .current) async throws -> Seed? {
            #if DEBUG
            if services.fixtures?.isBaseline == true { return try BaselineFixture.seed() }
            #endif
            struct Manifest: Decodable { let outputSHA256: String }
            let prefix = services.catalogName == "Catalog" ? "Starter" : "FixtureStarter"
            guard let catalog = Bundle.main.url(forResource: prefix + "Catalog", withExtension: "json"),
                  let manifest = Bundle.main.url(forResource: prefix + "Manifest", withExtension: "json")
            else { return nil }
            let digest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifest))
            return try Seed(data: Data(contentsOf: catalog), expectedHash: digest.outputSHA256)
        }
    }

    struct Revision: Sendable, Equatable {
        let id: String
        let captured: String
        var checked: Date?
    }

    struct ShowFilter: Equatable, Sendable {
        var title = ""
        var oldestFirst = false
        var finished: Set<String>?
        var verified: Set<String>?
        var retained: Set<String> = []
    }

    enum Scope: Equatable, Sendable {
        case show(String, ShowFilter)
        case discover(topicID: String?, verified: Set<String>?)
        case playlist(query: String)
    }

    struct Cursor: Sendable, Equatable {
        let revision: String?
        let scope: Scope
        let catalog: String?
        let taxonomy: Int?
        let published: Date?
        let id: String
    }

    struct Page: Sendable {
        let revision: Revision?
        let episodes: [Episode]
        let next: Cursor?
        var fromLibrary = false
    }

    struct ExpiredCursor: LocalizedError {
        var errorDescription: String? { "The episode list changed. Start again from the first page." }
    }

    private static func published(_ tx: Transaction) throws -> Revision? {
        let rows = try tx.run("MATCH (s:Player) RETURN s.seed AS id, s.captured AS captured LIMIT 1")
        guard let row = rows.first, let id = try row.get("id", as: String?.self) else { return nil }
        return try Revision(id: id, captured: row.get("captured"))
    }

    func publishedRevision() async throws -> Revision? {
        try await store.db.read { try Self.published($0) }
    }

    // New membership and metadata are invisible until the marker and final offset commit.
    // Existing feed metadata wins over a generated label. A publisher update clears seedOwned.
    func importBatch(_ seed: Seed, limit: Int) async throws -> Bool {
        guard (1...256).contains(limit) else { throw RelateError.invalidParameter("Use 1 to 256 listings per batch.") }
        return try await store.db.write { tx in
            let current = try Self.published(tx)
            if let current, current.id == seed.revision || current.captured > seed.captured { return true }
            guard let state = try tx.run("""
                MATCH (s:Player) RETURN s.importing AS importing, s.nextOffset AS cursor LIMIT 1
                """).first else { throw CocoaError(.fileReadCorruptFile) }
            let same = try state.get("importing", as: String?.self) == seed.revision
            let offset = same ? try state.get("cursor", as: Int.self) : 0
            guard (0...seed.episodes.count).contains(offset) else { throw CocoaError(.fileReadCorruptFile) }
            let batch = seed.episodes.dropFirst(offset).prefix(limit)
            let end = offset + batch.count
            // Publication can precede cleanup. Preserve any published rows whose
            // staging fields this batch is about to reuse, in the same transaction.
            if let current {
                try tx.run("""
                    UNWIND \(batch.map(\.id)) AS id MATCH (e:Episode {id: id})
                    WHERE e.pendingSeed = \(current.id)
                    \(Self.foldPublished)
                    """)
            }
            let staged = try tx.run("""
                UNWIND \(try CypherValue(encoding: Array(batch))) AS item
                MATCH (p:Podcast {id: item.showID})
                MERGE (e:Episode {id: item.id})
                ON CREATE SET e += item, e.seedOwned = true
                WITH e, item, p WHERE e.showID = item.showID
                SET e.pendingSeed = \(seed.revision), e.nextTitle = item.title, e.nextSummary = item.summary,
                    e.nextURL = item.audioURL, e.nextPublished = item.published, e.nextDuration = item.duration
                MERGE (p)-[:PUBLISHED]->(e)
                RETURN e.id
                """)
            guard staged.count == batch.count else { throw CocoaError(.fileReadCorruptFile) }
            if end == seed.episodes.count {
                try tx.run("""
                    MATCH (s:Player) SET s.seed = \(seed.revision), s.captured = \(seed.captured)
                    REMOVE s.importing, s.nextOffset, s.feedRevision, s.listingDate
                    """)
                return true
            }
            try tx.run("MATCH (s:Player) SET s.importing = \(seed.revision), s.nextOffset = \(end)")
            return false
        }
    }

    func importSeed(_ seed: Seed, batchSize: Int = 64, retryCheckpoint: Bool = false) async throws {
        guard (1...256).contains(batchSize) else { throw RelateError.invalidParameter("Use 1 to 256 listings per batch.") }
        let current = try await publishedRevision()
        // Resume cleanup if the process exited after publication.
        if let current { try await finish(current.id, limit: batchSize) }
        if let current, current.captured > seed.captured { return }
        if current?.id == seed.revision {
            // Publication committed even if its subsequent checkpoint failed.
            guard retryCheckpoint else { return }
        } else {
            while try await !importBatch(seed, limit: batchSize) { try Task.checkCancellation() }
            try await finish(seed.revision, limit: batchSize)
        }
        try await store.checkpoint()
    }

    // Fold only published metadata into the canonical episode. Readers see the
    // same result on either side of each bounded cleanup transaction.
    private func finish(_ revision: String, limit: Int) async throws {
        while true {
            let rows = try await store.db.write("""
                MATCH (e:Episode {pendingSeed: \(revision)}) WITH e LIMIT \(limit)
                \(Self.foldPublished)
                RETURN e.id
                """)
            if rows.count < limit { return }
        }
    }

    private static let pending = """
        {id:e.id, showID:e.showID, title:e.nextTitle, summary:e.nextSummary, audioURL:e.nextURL,
         published:e.nextPublished, duration:e.nextDuration}
        """
    private static var foldPublished: Statement {
        get throws {
            try """
            SET e += CASE WHEN e.seedOwned = true THEN \(raw: pending) ELSE {} END, e.seed = e.pendingSeed
            \(SearchRepository.indexEpisode)
            REMOVE e.pendingSeed, e.nextTitle, e.nextSummary, e.nextURL, e.nextPublished, e.nextDuration
            """
        }
    }
    static let isListed = Statement(
        "(e.inFeed = true OR (p.feedRevision IS NULL AND (e.seed = s.seed OR e.pendingSeed = s.seed)))"
    )
    static var isReadable: Statement {
        get throws { try "(e.interacted = true OR \(isListed))" }
    }
    static let metadata = Statement(
        "CASE WHEN e.pendingSeed = s.seed AND e.seedOwned = true THEN " + pending + " ELSE e END"
    )

    func page(showID: String, filter: ShowFilter = ShowFilter(),
              after: Cursor? = nil, limit: Int = 30) async throws -> Page {
        try await page(scope: .show(showID, filter), after: after, limit: limit)
    }

    func discover(topicID: String? = nil, verified: Set<String>? = nil, after: Cursor? = nil, limit: Int = 30) async throws -> Page {
        try await page(scope: .discover(topicID: topicID, verified: verified), after: after, limit: limit)
    }

    func playlistPage(matching query: String, after: Cursor? = nil, limit: Int = 30) async throws -> Page {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try await page(scope: .playlist(query: term), after: after, limit: limit)
    }

    private func page(scope: Scope, after: Cursor?, limit: Int) async throws -> Page {
        try await store.db.read { tx in
            let version: Statement
            if case .show(let id, _) = scope {
                version = try """
                    MATCH (p:Podcast {id: \(id)})
                    RETURN p.feedRevision AS revision, coalesce(p.checked, p.listingDate) AS checked,
                        null AS catalog, null AS taxonomy
                    """
            } else {
                version = """
                    MATCH (s:Player)
                    RETURN s.feedRevision AS revision, s.listingDate AS checked, s.catalog AS catalog,
                        s.taxonomy AS taxonomy LIMIT 1
                    """
            }
            let row = try tx.run(version).first
            let catalog = try row?.get("catalog", as: String?.self)
            let taxonomy = try row?.get("taxonomy", as: Int?.self)
            let revision: Revision?
            if let row, let id = try row.get("revision", as: String?.self) {
                let date = try Date(timeIntervalSince1970: row.get("checked"))
                revision = Revision(id: id, captured: String(date.ISO8601Format().prefix(10)), checked: date)
            } else {
                revision = try Self.published(tx)
            }
            if let after, after.revision != revision?.id || after.scope != scope ||
                after.catalog != catalog || after.taxonomy != taxonomy {
                throw ExpiredCursor()
            }
            var filter: Statement
            var fromLibrary = false
            var oldestFirst = false
            var topics: Statement = ""
            var search: Statement = ""
            switch scope {
            case .show(let id, let selection):
                oldestFirst = selection.oldestFirst
                filter = try "p.id = \(id) AND \(Self.isListed)"
                // Only fall back to retained records when the unfiltered show has no listings.
                if !selection.retained.isEmpty {
                    fromLibrary = try tx.run("""
                        MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
                        WHERE \(filter) RETURN e.id LIMIT 1
                        """).isEmpty
                }
                if let verified = selection.verified {
                    filter = try "p.id = \(id) AND e.id IN \(Array(verified))"
                } else if fromLibrary {
                    filter = try "p.id = \(id) AND e.id IN \(Array(selection.retained))"
                }
                if let finished = selection.finished, !finished.isEmpty {
                    filter = try "\(filter) AND NOT (e.id IN \(Array(finished)))"
                }
                if !selection.title.isEmpty {
                    // Keep Foundation's localized, diacritic-insensitive title matching. Only
                    // project candidate IDs and titles, then page matches in this same snapshot.
                    let candidates = try tx.run("""
                        MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
                        WHERE \(filter)
                        WITH \(Self.metadata) AS entry
                        RETURN entry.id AS id, entry.title AS title
                        """)
                    let matches = try candidates.compactMap { row -> String? in
                        let title: String = try row.get("title")
                        return title.localizedStandardContains(selection.title) ? try row.get("id") : nil
                    }
                    search = try "WHERE entry.id IN \(matches)"
                }
            case .discover(let topicID, let verified):
                let local: Statement = try verified.map { try "AND e.id IN \(Array($0))" } ?? ""
                filter = try "p.catalog = s.catalog AND \(Self.isListed) \(local)"
                if let topicID { topics = try "\(Self.effectiveTopics) WHERE topic.id = \(topicID)" }
            case .playlist(let query):
                // Retained episodes are selectable even before a seed or feed is published.
                filter = try "e.interacted = true OR (p.catalog = s.catalog AND \(Self.isListed))"
                if !query.isEmpty {
                    search = try "WHERE toLower(entry.title) CONTAINS \(query) OR toLower(p.title) CONTAINS \(query)"
                }
            }
            let size = min(100, max(1, limit))
            let undated = oldestFirst ? Date.distantFuture : Date.distantPast
            let date = after?.published ?? undated
            let beyond: Statement = try oldestFirst ? "stamp > \(date)" : "stamp < \(date)"
            let order: Statement = oldestFirst ? "ASC" : "DESC"
            let rows = try tx.run("""
                MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
                WHERE \(filter)
                \(topics)
                WITH \(Self.metadata) AS entry, p
                \(search)
                WITH entry, coalesce(entry.published, \(undated)) AS stamp
                WHERE \(after == nil) OR \(beyond) OR (stamp = \(date) AND entry.id > \(after?.id ?? ""))
                RETURN entry ORDER BY stamp \(order), entry.id ASC LIMIT \(size + 1)
                """)
            let episodes = try rows.prefix(size).map { try $0.decode(Episode.self, column: "entry") }
            var next: Cursor?
            if rows.count > size, let last = episodes.last {
                next = Cursor(revision: revision?.id, scope: scope, catalog: catalog, taxonomy: taxonomy,
                              published: last.published, id: last.id)
            }
            return Page(revision: revision, episodes: episodes, next: next, fromLibrary: fromLibrary)
        }
    }

    func latest(showID: String) async throws -> Episode? {
        try await page(showID: showID, limit: 1).episodes.first
    }

    func episode(id: String) async throws -> Episode? {
        let rows = try await store.db.read("""
            MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode {id: \(id)})
            WHERE \(Self.isReadable)
            RETURN \(Self.metadata) AS entry
            """)
        return try rows.first?.decode(Episode.self, column: "entry")
    }
}
