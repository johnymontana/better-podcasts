import CryptoKit
import Foundation
import Observation
import os
import Relate

struct LibraryStore: Sendable {
    let db: Database
    let taxonomy: TopicTaxonomy
    let publication = Publication()

    struct Revision: Hashable, Sendable {
        let catalog: String
        let starter: String?
        let feed: String?
        let discussion: String?
        let coupled: Bool

        init(in tx: Transaction) throws {
            guard let row = try tx.run("""
                MATCH (s:Player)
                RETURN s.catalog AS catalog, s.seed AS starter, s.feedRevision AS feed,
                       s.discussion AS discussion, s.discussionStarter AS expectedStarter,
                       s.discussionCatalog AS expectedCatalog LIMIT 1
                """).first else { throw CocoaError(.fileReadCorruptFile) }
            catalog = try row.get("catalog")
            starter = try row.get("starter")
            feed = try row.get("feed")
            let expectedStarter: String? = try row.get("expectedStarter")
            let expectedCatalog: String? = try row.get("expectedCatalog")
            coupled = expectedStarter != nil || expectedCatalog != nil
            guard !coupled || (expectedStarter != nil && expectedStarter == starter && expectedCatalog == catalog)
            else { throw CocoaError(.fileReadCorruptFile) }
            discussion = try row.get("discussion")
        }
    }

    struct Snapshot: Sendable {
        let revision: Revision
        let topicIDs: Set<String>
        fileprivate let order: Int
    }

    @MainActor @Observable
    final class Publication {
        private var snapshot: Snapshot?
        var current: Revision? { snapshot?.revision }
        var topicIDs: Set<String> { snapshot?.topicIDs ?? [] }
        nonisolated init() {}

        func install(_ next: Snapshot) {
            guard next.order > (snapshot?.order ?? 0) else { return }
            snapshot = next
        }
    }

    // Number snapshots on Relate's serial writer. A failed commit can skip a
    // number, but a late continuation can never replace a newer publication.
    private let order = OSAllocatedUnfairLock(initialState: 0)

    func capturePublication(in tx: Transaction) throws -> Snapshot {
        precondition(!tx.isReadOnly)
        let revision = try Revision(in: tx)
        let topicIDs = try Self.selectableTopicIDs(in: tx)
        let sequence = order.withLock {
            $0 += 1
            return $0
        }
        return Snapshot(revision: revision, topicIDs: topicIDs, order: sequence)
    }

    // Read at startup or with the final import batch. Only a successful commit
    // reaches the nonthrowing main actor install, even if the caller cancelled.
    @discardableResult
    func updatePublication(_ batch: @escaping @Sendable (Transaction) throws -> Bool = { _ in true }) async throws -> Bool {
        let snapshot = try await db.write { tx -> Snapshot? in
            guard try batch(tx) else { return nil }
            return try capturePublication(in: tx)
        }
        guard let snapshot else { return false }
        await publication.install(snapshot)
        return true
    }

    private init(db: Database, taxonomy: TopicTaxonomy) {
        self.db = db
        self.taxonomy = taxonomy
    }

    struct NewerLibrary: Error {}

    // Relate groups checkpoint mismatches with other storage failures. Never
    // infer a cause from the diagnostic, which can contain private data.
    enum OpenFailure: String {
        case unavailable = "OPEN"
        case storage = "STORE"
        case lowSpace = "SPACE"
        case newer = "UPDATE"

        init(_ error: Error) {
            switch error {
            case is NewerLibrary: self = .newer
            case POSIXError.ENOSPC, CocoaError.fileWriteOutOfSpace: self = .lowSpace
            case RelateError.engine(let detail) where detail.kind == "StorageError": self = .storage
            case RelateError.unexpectedResult, CocoaError.fileReadCorruptFile: self = .storage
            default: self = .unavailable
            }
        }
    }

    static func open(at url: URL? = nil, taxonomy: TopicTaxonomy = .reviewed) async throws -> LibraryStore {
        let url = try url ?? Database.defaultStoreURL(named: "BetterPodcasts.rl")
        let db = try Database(url: url)
        var migrator = Migrator()
        migrator.schema = [
            "CREATE CONSTRAINT show_id IF NOT EXISTS FOR (p:Podcast) REQUIRE p.id IS UNIQUE",
            "CREATE CONSTRAINT person_id IF NOT EXISTS FOR (n:Person) REQUIRE n.id IS UNIQUE",
            "CREATE CONSTRAINT topic_id IF NOT EXISTS FOR (t:Topic) REQUIRE t.id IS UNIQUE",
            "CREATE CONSTRAINT episode_id IF NOT EXISTS FOR (e:Episode) REQUIRE e.id IS UNIQUE",
            "CREATE CONSTRAINT playlist_id IF NOT EXISTS FOR (l:Playlist) REQUIRE l.id IS UNIQUE",
            "CREATE INDEX interacted IF NOT EXISTS FOR (e:Episode) ON (e.interacted)"
        ]
        migrator.register(version: 1, [])
        let version = try migrator.currentVersion(db.connect())
        guard version >= 0 else { throw CocoaError(.fileReadCorruptFile) }
        guard version <= migrator.latestVersion else { throw NewerLibrary() }
        if version == 0 {
            // No imports or edits can run until open returns. Committed batches
            // are skipped on retry if the app stops before publishing the version.
            while true {
                let batch = try await db.write("""
                    MATCH (e:Episode) WHERE e.interacted IS NULL
                    WITH e LIMIT 256 SET e.interacted = true RETURN e.id
                    """)
                if batch.isEmpty { break }
            }
        }
        try await migrator.migrate(db)
        return LibraryStore(db: db, taxonomy: taxonomy)
    }

    // Keep older show nodes for saved episodes even if a future catalog drops a feed.
    func load(catalog: Data) async throws -> ([Podcast], Library) {
        let revision = Data(SHA256.hash(data: catalog)).base64EncodedString()
        let current = try await db.read("MATCH (s:Player) RETURN s.catalog AS revision, s.taxonomy AS taxonomy LIMIT 1")
        let changed = try current.first?.get("revision", as: String?.self) != revision
        let oldTaxonomy = try current.first?.get("taxonomy", as: Int?.self)
        if changed {
            let shows = try JSONDecoder().decode([Podcast].self, from: catalog)
            // Withdraw incompatible sources even if the later topic rebuild is interrupted.
            try await updatePublication { tx in
                try tx.run("""
                    UNWIND \(try CypherValue(encoding: shows)) AS show
                    MERGE (p:Podcast {id: show.id}) SET p += show, p.catalog = \(revision)
                    """)
                try tx.run("MERGE (s:Player) SET s.catalog = \(revision) REMOVE s.taxonomy")
                try tx.run("""
                    MATCH (s:Player) WHERE s.discussionCatalog <> s.catalog
                    REMOVE s.discussion, s.discussionCatalog, s.discussionStarter
                    """)
                return true
            }
        }
        if changed || oldTaxonomy != taxonomy.revision {
            try await rebuildTopics()
        } else {
            try await updatePublication()
        }
        return try await db.read { tx in
            var library = Library()
            for row in try tx.run("MATCH (p:Podcast) WHERE p.followed = true RETURN p.id AS id") {
                library.following.insert(try row.get("id"))
            }
            let items = try tx.run("""
                MATCH (l:Playlist)-[r:CONTAINS]->(e:Episode)
                RETURN l.id AS listID, e.id AS episodeID ORDER BY r.ordinal
                """)
            var members: [String: [String]] = [:]
            for row in items {
                members[try row.get("listID"), default: []].append(try row.get("episodeID"))
            }
            for row in try tx.run("MATCH (l:Playlist) RETURN l.id AS id, l.name AS name ORDER BY l.created") {
                let id: String = try row.get("id")
                let list = Playlist(id: id, name: try row.get("name"), episodeIDs: members[id] ?? [])
                if id == library.queue.id {
                    library.queue = list
                } else {
                    library.playlists.append(list)
                }
            }
            if let player = try tx.run("MATCH (s:Player) RETURN s.currentID AS id, s.speed AS speed, s.trips AS trips LIMIT 1").first {
                if let json = try player.get("trips", as: String?.self) {
                    library.trips = try JSONDecoder().decode([Trip].self, from: Data(json.utf8))
                }
                library.currentID = try player.get("id")
                library.rate = try player.get("speed", as: Float?.self) ?? 1
            }
            // Only materialize the listener's episodes, including an otherwise cold
            // listing pinned by a playlist, the queue or the current player.
            var ids = Set(members.values.joined())
            if let current = library.currentID { ids.insert(current) }
            for row in try tx.run("MATCH (e:Episode {interacted: true}) RETURN e.id AS id") {
                ids.insert(try row.get("id"))
            }
            for row in try tx.run("""
                MATCH (s:Player) UNWIND \(Array(ids)) AS id MATCH (e:Episode {id: id})
                RETURN \(EpisodeRepository.metadata) AS e, e.elapsed AS elapsed, e.length AS length, e.playedAt AS playedAt,
                    e.finished AS finished, e.saved AS saved, e.downloaded AS downloaded
                """) {
                let episode = try row.decode(Episode.self, column: "e")
                library.records[episode.id] = try ListeningRecord(
                    episode: episode, position: row.get("elapsed") ?? 0, duration: row.get("length") ?? 0,
                    lastPlayed: row.get("playedAt") ?? 0, finished: row.get("finished") ?? false,
                    saved: row.get("saved") ?? false, downloaded: row.get("downloaded") ?? false)
            }
            let retained = library.following.union(library.records.values.map(\.episode.showID))
            var shows: [Podcast] = []
            for row in try tx.run("""
                MATCH (p:Podcast) WHERE p.catalog = \(revision) OR p.id IN \(Array(retained))
                RETURN p, p.catalog AS catalog ORDER BY p.title
                """) {
                let show = try row.decode(Podcast.self, column: "p")
                if try row.get("catalog", as: String?.self) == revision {
                    shows.append(show)
                } else {
                    library.retainedShows.append(show)
                }
            }
            return (shows, library)
        }
    }

    // Each user action, including the queue and its referenced episodes, commits atomically.
    func save(_ library: Library, replacing previous: Library) async throws {
        try await db.write { tx in
            for id in library.following.symmetricDifference(previous.following) {
                try tx.run("MATCH (p:Podcast {id: \(id)}) SET p.followed = \(library.following.contains(id))")
            }
            for (id, state) in library.records where previous.records[id] != state {
                // A late progress or transfer callback can seed a missing episode,
                // but only a publisher update may replace existing metadata.
                if previous.records[id] == nil {
                    try tx.run("""
                        MATCH (p:Podcast {id: \(state.episode.showID)})
                        MERGE (e:Episode {id: \(id)}) ON CREATE SET e += \(try CypherValue(encoding: state.episode))
                        MERGE (p)-[:PUBLISHED]->(e)
                        WITH e WHERE e.searchTitleV1 IS NULL
                        \(SearchRepository.indexEpisode)
                        """)
                }
                // Progress and download completions may both start from the same
                // prior record. Apply only the listener fields this action changed.
                let old = previous.records[id] ?? ListeningRecord(episode: state.episode)
                var changes: [String: CypherValue] = [:]
                if state.position != old.position { changes["elapsed"] = .float(state.position) }
                if state.duration != old.duration { changes["length"] = .float(state.duration) }
                if state.lastPlayed != old.lastPlayed { changes["playedAt"] = .float(state.lastPlayed) }
                if state.finished != old.finished { changes["finished"] = .bool(state.finished) }
                if state.saved != old.saved { changes["saved"] = .bool(state.saved) }
                try tx.run("""
                    MATCH (e:Episode {id: \(id)})
                    SET e.interacted = true, e += \(CypherValue.map(changes)),
                        e.downloaded = CASE WHEN e.media IS NULL AND \(state.downloaded != old.downloaded)
                            THEN \(state.downloaded) ELSE e.downloaded END
                    """)
            }
            for list in previous.playlists where !library.playlists.contains(where: { $0.id == list.id }) {
                try tx.run("MATCH (l:Playlist {id: \(list.id)}) DETACH DELETE l")
            }
            let prior = previous.playlists + [previous.queue]
            for list in library.playlists + [library.queue] where !prior.contains(list) {
                try tx.run("""
                    MERGE (l:Playlist {id: \(list.id)}) ON CREATE SET l.created = \(Date.now.timeIntervalSince1970)
                    SET l.name = \(list.name)
                    """)
                try tx.run("MATCH (:Playlist {id: \(list.id)})-[r:CONTAINS]->() DELETE r")
                if !list.episodeIDs.isEmpty {
                    let items = list.episodeIDs.enumerated().map {
                        ["id": CypherValue.string($0.element), "ordinal": .int(Int64($0.offset))]
                    }
                    try tx.run("""
                        MATCH (l:Playlist {id: \(list.id)}) UNWIND \(items) AS item
                        MATCH (e:Episode {id: item.id})
                        CREATE (l)-[:CONTAINS {ordinal: item.ordinal}]->(e)
                        """)
                }
            }
            if library.trips != previous.trips {
                let json = String(decoding: try JSONEncoder().encode(library.trips), as: UTF8.self)
                try tx.run("MATCH (s:Player) SET s.trips = \(json)")
            }
            if library.currentID != previous.currentID || library.rate != previous.rate {
                try tx.run("MATCH (s:Player) SET s.currentID = \(library.currentID), s.speed = \(library.rate)")
            }
        }
    }

    #if DEBUG
    enum LaunchStep { case checkpoint, checkpointed, creatingIndexes, createdIndexes }
    var onLaunchStep: (@MainActor @Sendable (LaunchStep) async throws -> Void)?
    #endif

    func checkpoint() async throws {
        #if DEBUG
        try await onLaunchStep?(.checkpoint)
        #endif
        try await db.checkpointInBackground()
        #if DEBUG
        try await onLaunchStep?(.checkpointed)
        #endif
    }
}
