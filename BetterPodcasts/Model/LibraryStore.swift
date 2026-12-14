import CryptoKit
import Foundation
import Relate

struct LibraryStore: Sendable {
    private let db: Database

    static func open(at url: URL? = nil) async throws -> LibraryStore {
        let url = try url ?? Database.defaultStoreURL(named: "BetterPodcasts.rl")
        let db = try Database(url: url)
        var migrator = Migrator()
        migrator.schema = [
            "CREATE CONSTRAINT show_id IF NOT EXISTS FOR (p:Podcast) REQUIRE p.id IS UNIQUE",
            "CREATE CONSTRAINT episode_id IF NOT EXISTS FOR (e:Episode) REQUIRE e.id IS UNIQUE",
            "CREATE CONSTRAINT playlist_id IF NOT EXISTS FOR (l:Playlist) REQUIRE l.id IS UNIQUE"
        ]
        try await migrator.migrate(db)
        return LibraryStore(db: db)
    }

    // Keep older show nodes for saved episodes even if a future catalog drops a feed.
    func load(catalog: Data) async throws -> ([Podcast], Library) {
        let revision = Data(SHA256.hash(data: catalog)).base64EncodedString()
        let current = try await db.read("MATCH (s:Player) RETURN s.catalog AS revision LIMIT 1")
        if try current.first?.get("revision", as: String?.self) != revision {
            let shows = try JSONDecoder().decode([Podcast].self, from: catalog)
            try await db.write { tx in
                try tx.run("""
                    UNWIND \(try CypherValue(encoding: shows)) AS show
                    MERGE (p:Podcast {id: show.id}) SET p += show, p.catalog = \(revision)
                    """)
                try tx.run("MERGE (s:Player) SET s.catalog = \(revision)")
            }
        }
        return try await db.read { tx in
            var library = Library()
            let shows = try tx.run("""
                MATCH (p:Podcast) WHERE p.catalog = \(revision) OR p.followed = true OR (p)-[:PUBLISHED]->()
                RETURN p ORDER BY p.title
                """).decode(Podcast.self, column: "p")
            for row in try tx.run("MATCH (p:Podcast) WHERE p.followed = true RETURN p.id AS id") {
                library.following.insert(try row.get("id"))
            }
            for row in try tx.run("""
                MATCH (e:Episode) RETURN e, e.elapsed AS elapsed, e.length AS length, e.playedAt AS playedAt,
                    e.finished AS finished, e.saved AS saved, e.downloaded AS downloaded
                """) {
                let episode = try row.decode(Episode.self, column: "e")
                library.records[episode.id] = try ListeningRecord(
                    episode: episode, position: row.get("elapsed"), duration: row.get("length"),
                    lastPlayed: row.get("playedAt"), finished: row.get("finished"),
                    saved: row.get("saved"), downloaded: row.get("downloaded"))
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
            if let player = try tx.run("MATCH (s:Player) RETURN s.currentID AS id, s.speed AS speed LIMIT 1").first {
                library.currentID = try player.get("id")
                library.rate = try player.get("speed", as: Float?.self) ?? 1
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
                if previous.records[id]?.episode != state.episode {
                    try tx.run("""
                        MATCH (p:Podcast {id: \(state.episode.showID)})
                        MERGE (e:Episode {id: \(id)}) SET e += \(try CypherValue(encoding: state.episode))
                        MERGE (p)-[:PUBLISHED]->(e)
                        """)
                }
                try tx.run("""
                    MATCH (e:Episode {id: \(id)})
                    SET e.elapsed = \(state.position), e.length = \(state.duration), e.playedAt = \(state.lastPlayed),
                        e.finished = \(state.finished), e.saved = \(state.saved), e.downloaded = \(state.downloaded)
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
            if library.currentID != previous.currentID || library.rate != previous.rate {
                try tx.run("MATCH (s:Player) SET s.currentID = \(library.currentID), s.speed = \(library.rate)")
            }
        }
    }

    func checkpoint() async throws {
        try await db.checkpointInBackground()
    }
}
