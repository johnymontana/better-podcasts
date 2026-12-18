import Foundation
import Relate

struct EpisodeRepository: Sendable {
    let store: LibraryStore

    struct Seed: Sendable {
        let revision: String
        let captured: String
        let episodes: [Episode]
        let requiresReview: Bool

        // Appended entries need active review evidence. Overlaps are ordinary listings.
        let addedListings: Int

        init(data: Data, expectedHash: String, addedListings: Int? = nil) throws {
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
                  (0...document.episodes.count).contains(addedListings ?? 0),
                  Set(document.episodes.map(\.id)).count == document.episodes.count
            else { throw CocoaError(.fileReadCorruptFile) }
            requiresReview = addedListings != nil
            self.addedListings = addedListings ?? 0
            revision = hash
            captured = document.captured
            episodes = document.episodes
        }

        init(data: Data, manifest: Data) throws {
            struct Manifest: Decodable {
                let outputSHA256: String
                let addedListings: Int?

                private enum Key: CodingKey { case outputSHA256, generatorVersion, addedListings }

                init(from decoder: Decoder) throws {
                    let values = try decoder.container(keyedBy: Key.self)
                    outputSHA256 = try values.decode(String.self, forKey: .outputSHA256)
                    if values.contains(.generatorVersion) || values.contains(.addedListings) {
                        guard try values.decode(Int.self, forKey: .generatorVersion) == 2
                        else { throw CocoaError(.fileReadCorruptFile) }
                        addedListings = try values.decode(Int.self, forKey: .addedListings)
                    } else {
                        addedListings = nil
                    }
                }
            }
            let digest = try JSONDecoder().decode(Manifest.self, from: manifest)
            try self.init(data: data, expectedHash: digest.outputSHA256, addedListings: digest.addedListings)
        }

        @concurrent
        static func bundled(services: AppServices = .current) async throws -> Seed? {
            #if DEBUG
            if services.fixtures?.variant.isBaseline == true { return try BaselineFixture.seed() }
            #endif
            let resources = services.resources
            guard let catalog = Bundle.main.url(forResource: resources.starterCatalog, withExtension: "json"),
                  let manifest = Bundle.main.url(forResource: resources.starterManifest, withExtension: "json")
            else { return nil }
            return try Seed(data: Data(contentsOf: catalog), manifest: Data(contentsOf: manifest))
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
        var includeLibraryFallback = false
    }

    enum Scope: Equatable, Sendable {
        case show(String, ShowFilter)
        case discover(topicID: String?, verified: Set<String>?)
        case playlist(query: String)
    }

    struct Cursor: Sendable, Equatable {
        let revision: String?
        let discussion: String?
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
        enum Source: Sendable { case listings, library, downloads }
        let source: Source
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
        guard !seed.requiresReview else { throw CocoaError(.fileReadCorruptFile) }
        return try await store.updatePublication { tx in
            try Self.stage(seed, in: tx, limit: limit)
        }
    }

    // A joint import stops after the last listing batch. The discussion writer
    // rechecks this completed offset on every batch, including publication.
    static func stage(_ seed: Seed, in tx: Transaction, limit: Int, discussion: String? = nil) throws -> Bool {
        if let current = try published(tx) {
            if current.id == seed.revision { return true }
            if current.captured > seed.captured {
                guard discussion == nil else { throw CocoaError(.fileReadCorruptFile) }
                return true
            }
        }
        guard let state = try tx.run("""
            MATCH (s:Player) RETURN s.importing AS importing, s.nextOffset AS cursor,
                s.importingDiscussion AS discussion, s.discussionStarter AS coupled LIMIT 1
            """).first else { throw CocoaError(.fileReadCorruptFile) }
        guard try discussion != nil || state.get("coupled", as: String?.self) == nil
        else { throw CocoaError(.fileReadCorruptFile) }
        let same = try state.get("importing", as: String?.self) == seed.revision
            && state.get("discussion", as: String?.self) == discussion
        let offset = same ? try state.get("cursor", as: Int.self) : 0
        guard (0...seed.episodes.count).contains(offset) else { throw CocoaError(.fileReadCorruptFile) }
        if same && offset == seed.episodes.count { return true }
        let batch = seed.episodes.dropFirst(offset).prefix(limit)
        let end = offset + batch.count
        let added = batch.suffix(max(0, end - (seed.episodes.count - seed.addedListings))).map(\.id)
        // Preserve any published rows whose staging fields this batch will reuse.
        try tx.run("""
            MATCH (s:Player) UNWIND \(batch.map(\.id)) AS id MATCH (e:Episode {id: id})
            WHERE e.pendingSeed = s.seed
            \(foldPublished)
            """)
        let staged = try tx.run("""
            MATCH (s:Player)
            UNWIND \(try CypherValue(encoding: Array(batch))) AS item
            MATCH (p:Podcast {id: item.showID}) WHERE p.catalog = s.catalog
            MERGE (e:Episode {id: item.id})
            ON CREATE SET e += item, e.seedOwned = true
            WITH e, item, p WHERE e.showID = item.showID
            SET e.pendingSeed = \(seed.revision), e.nextTitle = item.title, e.nextSummary = item.summary,
                e.nextURL = item.audioURL, e.nextPublished = item.published, e.nextDuration = item.duration,
                e.nextAdded = item.id IN \(added)
            MERGE (p)-[:PUBLISHED]->(e)
            RETURN e.id
            """)
        guard staged.count == batch.count else { throw CocoaError(.fileReadCorruptFile) }
        if discussion == nil, end == seed.episodes.count {
            try publish(seed, in: tx)
            return true
        }
        try tx.run("""
            MATCH (s:Player) SET s.importing = \(seed.revision), s.nextOffset = \(end),
                s.importingDiscussion = \(discussion)
            """)
        return false
    }

    static func publish(_ seed: Seed, in tx: Transaction) throws {
        try tx.run("""
            MATCH (s:Player) SET s.seed = \(seed.revision), s.captured = \(seed.captured)
            REMOVE s.importing, s.nextOffset, s.importingDiscussion, s.feedRevision, s.listingDate
            """)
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
    func finish(_ revision: String, limit: Int) async throws {
        while true {
            let rows = try await store.db.write("""
                MATCH (e:Episode {pendingSeed: \(revision)}) WITH e LIMIT \(limit)
                \(Self.foldPublished)
                RETURN e.id
                """)
            if rows.count < limit { return }
        }
    }

    func purgeRetired(limit: Int) async throws {
        while true {
            try Task.checkCancellation()
            let cleared = try await store.db.write("""
                MATCH (s:Player), (e:Episode)
                WHERE e.pendingSeed <> s.seed AND (s.importing IS NULL OR e.pendingSeed <> s.importing)
                WITH e LIMIT \(limit) \(Self.clearPending) RETURN e.id
                """)
            if cleared.count < limit { break }
        }
        // Never delete an independent feed or listener record. A row from
        // the active starter may be needed by a discussion-only replacement.
        while true {
            try Task.checkCancellation()
            let removed = try await store.db.write("""
                MATCH (s:Player), (e:Episode)
                WHERE e.pendingSeed IS NULL AND ((e.seedOwned = true AND e.seed IS NULL)
                    OR (e.added = true AND e.seed <> s.seed))
                    AND coalesce(e.inFeed, false) = false AND NOT \(Self.listenerOwned)
                    AND coalesce(e.saved, false) = false AND coalesce(e.downloaded, false) = false
                    AND coalesce(e.pinned, false) = false AND e.media IS NULL
                WITH e LIMIT \(limit) DETACH DELETE e RETURN 1
                """)
            if removed.count < limit { break }
        }
    }

    private static let pending = """
        {id:e.id, showID:e.showID, title:e.nextTitle, summary:e.nextSummary, audioURL:e.nextURL,
         published:e.nextPublished, duration:e.nextDuration}
        """
    private static var foldPublished: Statement {
        get throws {
            try """
            SET e += CASE WHEN e.seedOwned = true THEN \(raw: pending) ELSE {} END,
                e.seed = e.pendingSeed, e.added = e.nextAdded
            \(SearchRepository.indexEpisode)
            \(clearPending)
            """
        }
    }
    private static let clearPending: Statement = """
        REMOVE e.pendingSeed, e.nextTitle, e.nextSummary, e.nextURL, e.nextPublished, e.nextDuration, e.nextAdded
        """
    static let ordinary: Statement = """
        (e.inFeed = true OR (p.feedRevision IS NULL AND
            ((e.seed = s.seed AND coalesce(e.added, false) = false) OR
             (e.pendingSeed = s.seed AND coalesce(e.nextAdded, false) = false))))
        """
    static let reviewed: Statement = """
        (s.discussionStarter = s.seed AND s.discussionCatalog = s.catalog AND p.catalog = s.catalog
            AND p.id = e.showID AND EXISTS {
                MATCH (source:Post)-[:EPISODE_MENTION]->(e)
                WHERE source.revision = s.discussion AND source.state = 'present'
            })
        """
    static var isListed: Statement {
        get throws { try "(\(ordinary) OR \(reviewed))" }
    }
    // Match LibraryStore.load even for cold entries. Keep this two-valued for purgeRetired.
    static let listenerOwned: Statement = """
        (coalesce(e.interacted, false) OR coalesce(s.currentID = e.id, false)
            OR EXISTS { MATCH (:Playlist)-[:CONTAINS]->(e) })
        """
    static var isReadable: Statement {
        get throws { try "(\(listenerOwned) OR \(isListed))" }
    }
    static let metadata = Statement(
        "CASE WHEN e.pendingSeed = s.seed AND e.seedOwned = true THEN " + pending + " ELSE e END"
    )

    // The global publication is distinct from a show's pagination cursor.
    func tripWindow(showID: String, limit: Int) async throws -> TripSelection {
        guard Trip.windows.contains(limit) else { throw CocoaError(.fileReadUnknown) }
        return try await store.db.read { tx in
            let window = TripWindow(showID: showID, limit: limit, publication: try LibraryStore.Revision(in: tx))
            let selection = try Self.showSelection(showID, filter: ShowFilter(), in: tx)
            let items = try selection.read(in: tx, after: nil, count: limit)
            return TripSelection(source: .preview(window), episodes: items)
        }
    }

    func page(showID: String, filter: ShowFilter = ShowFilter(),
              after: Cursor? = nil, limit: Int = 30) async throws -> Page {
        try await page(scope: .show(showID, filter), after: after, limit: limit)
    }

    func discover(topicID: String? = nil, verified: Set<String>? = nil, after: Cursor? = nil, limit: Int = 30) async throws -> Page {
        try await page(scope: .discover(topicID: topicID, verified: verified), after: after, limit: limit)
    }

    private static var selectable: Statement {
        get throws { try "e.interacted = true OR (p.catalog = s.catalog AND \(isListed))" }
    }

    // The picker can span several pages and searches. Recheck all pending
    // selections in one snapshot, then restore the listener's order.
    func playlistSelection(ids: [String]) async throws -> [Episode] {
        guard !ids.isEmpty else { return [] }
        let rows = try await store.db.read("""
            MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
            WHERE e.id IN \(ids) AND (\(Self.selectable))
            RETURN \(Self.metadata) AS entry
            """)
        var entries: [String: Episode] = [:]
        for row in rows {
            let episode = try row.decode(Episode.self, column: "entry")
            entries[episode.id] = episode
        }
        return ids.compactMap { entries[$0] }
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
                    MATCH (s:Player), (p:Podcast {id: \(id)})
                    RETURN p.feedRevision AS revision, coalesce(p.checked, p.listingDate) AS checked,
                        s.catalog AS catalog, null AS taxonomy, s.discussion AS discussion
                    """
            } else {
                version = """
                    MATCH (s:Player)
                    RETURN s.feedRevision AS revision, s.listingDate AS checked, s.catalog AS catalog,
                        s.taxonomy AS taxonomy, s.discussion AS discussion LIMIT 1
                    """
            }
            let row = try tx.run(version).first
            let catalog = try row?.get("catalog", as: String?.self)
            let discussion = try row?.get("discussion", as: String?.self)
            let taxonomy = try row?.get("taxonomy", as: Int?.self)
            let revision: Revision?
            if let row, let id = try row.get("revision", as: String?.self) {
                let date = try Date(timeIntervalSince1970: row.get("checked"))
                revision = Revision(id: id, captured: String(date.ISO8601Format().prefix(10)), checked: date)
            } else {
                revision = try Self.published(tx)
            }
            if let after, after.revision != revision?.id || after.scope != scope ||
                after.catalog != catalog || after.taxonomy != taxonomy || after.discussion != discussion {
                throw ExpiredCursor()
            }
            let selection = try Self.select(scope, in: tx)
            let size = min(100, max(1, limit))
            let matches = try selection.read(in: tx, after: after, count: size + 1)
            let episodes = Array(matches.prefix(size))
            var next: Cursor?
            if matches.count > size, let last = episodes.last {
                next = Cursor(revision: revision?.id, discussion: discussion, scope: scope, catalog: catalog, taxonomy: taxonomy,
                              published: last.published, id: last.id)
            }
            return Page(revision: revision, episodes: episodes, next: next, source: selection.source)
        }
    }

    private static func select(_ scope: Scope, in tx: Transaction) throws -> Selection {
        switch scope {
        case .show(let id, let filter):
            return try showSelection(id, filter: filter, in: tx)
        case .discover(let topicID, let verified):
            let local: Statement = try verified.map { try "AND e.id IN \(Array($0))" } ?? ""
            let topics: Statement = try topicID.map { try "\(effectiveTopics) WHERE topic.id = \($0)" } ?? ""
            return try Selection(predicate: "p.catalog = s.catalog AND \(isListed) \(local)", topics: topics)
        case .playlist(let query):
            // Retained episodes are selectable even before a seed or feed is published.
            let search: Statement = query.isEmpty ? "" :
                try "WHERE toLower(entry.title) CONTAINS \(query) OR toLower(p.title) CONTAINS \(query)"
            return try Selection(predicate: selectable, search: search)
        }
    }

    private static func showSelection(_ id: String, filter: ShowFilter, in tx: Transaction) throws -> Selection {
        let listed: Statement = try "p.id = \(id) AND \(isListed)"
        var result: Selection
        if let verified = filter.verified {
            result = try Selection(predicate: "p.id = \(id) AND e.id IN \(Array(verified))", source: .downloads)
        } else if filter.includeLibraryFallback, try tx.run("""
            MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
            WHERE \(listed) RETURN e.id LIMIT 1
            """).isEmpty {
            // Read retained membership from the same snapshot. Saving a listed
            // episode must not change the lookup or invalidate its cursor.
            result = try Selection(predicate: "p.id = \(id) AND e.interacted = true", source: .library)
        } else {
            result = Selection(predicate: listed)
        }
        if let finished = filter.finished, !finished.isEmpty {
            result.predicate = try "\(result.predicate) AND NOT (e.id IN \(Array(finished)))"
        }
        result.title = filter.title
        result.oldestFirst = filter.oldestFirst
        return result
    }

    private struct Selection {
        var predicate: Statement
        var source: Page.Source = .listings
        var topics: Statement = ""
        var search: Statement = ""
        var title = ""
        var oldestFirst = false

        private var undated: Date { oldestFirst ? .distantFuture : .distantPast }

        private func ordered(after date: Date, id: String?, returning columns: Statement, limit: Int) throws -> Statement {
            let order: Statement = oldestFirst ? "ASC" : "DESC"
            let beyond: Statement = try oldestFirst ? "stamp > \(date)" : "stamp < \(date)"
            return try """
                MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
                WHERE \(predicate)
                \(topics)
                WITH \(EpisodeRepository.metadata) AS entry, p
                \(search)
                WITH entry, coalesce(entry.published, \(undated)) AS stamp
                WHERE \(id == nil) OR \(beyond) OR (stamp = \(date) AND entry.id > \(id ?? ""))
                RETURN \(columns) ORDER BY stamp \(order), entry.id ASC LIMIT \(limit)
                """
        }

        func read(in tx: Transaction, after: Cursor?, count: Int) throws -> [Episode] {
            if title.isEmpty {
                let page = try ordered(after: after?.published ?? undated, id: after?.id, returning: "entry", limit: count)
                return try tx.run(page).map { try $0.decode(Episode.self, column: "entry") }
            }
            let ids = try matchingIDs(in: tx, after: after, count: count)
            guard !ids.isEmpty else { return [] }
            let rows = try tx.run("""
                MATCH (s:Player), (e:Episode) WHERE e.id IN \(ids)
                RETURN \(EpisodeRepository.metadata) AS entry
                """)
            let episodes = try rows.map { try $0.decode(Episode.self, column: "entry") }
            let byID = Dictionary(uniqueKeysWithValues: episodes.map { ($0.id, $0) })
            return ids.compactMap { byID[$0] }
        }

        // Only fetch full metadata for the page. Foundation matches localized
        // titles in key order until the first match beyond the page.
        private func matchingIDs(in tx: Transaction, after: Cursor?, count: Int) throws -> [String] {
            let window = 100
            var date = after?.published ?? undated
            var id = after?.id
            var matches: [String] = []
            repeat {
                try Task.checkCancellation()
                let query = try ordered(after: date, id: id, returning: "entry.id AS id, entry.title AS title, stamp",
                                        limit: window)
                let rows = try tx.run(query)
                for row in rows {
                    let candidate: String = try row.get("title")
                    if candidate.localizedStandardContains(title) {
                        matches.append(try row.get("id"))
                        if matches.count == count { return matches }
                    }
                }
                guard rows.count == window, let last = rows.last else { return matches }
                date = try last.get("stamp", as: Date.self)
                id = try last.get("id", as: String.self)
            } while true
        }
    }

    func latest(showID: String) async throws -> Episode? {
        try await page(showID: showID, limit: 1).episodes.first
    }

    // Library records can outlive a listing. Only read rows in the new starter,
    // using the same publisher ownership rules as episode details.
    func starterMetadata(for ids: [String]) async throws -> [Episode] {
        guard !ids.isEmpty else { return [] }
        let rows = try await store.db.read("""
            MATCH (s:Player) UNWIND \(ids) AS id MATCH (e:Episode {id: id})
            WHERE e.seed = s.seed OR e.pendingSeed = s.seed
            RETURN \(Self.metadata) AS entry
            """)
        return try rows.map { try $0.decode(Episode.self, column: "entry") }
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
