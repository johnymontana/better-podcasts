import Foundation
import Observation
import Relate

struct DiscussionRepository: Sendable {
    let store: LibraryStore
    static let story = 50876124

    // Shared by readers of this library. Invalidate visible and cached
    // excerpts at publication, before older revisions are purged.
    @MainActor @Observable
    final class Publication {
        private(set) var revision: String?
        nonisolated init() {}
        func publish(_ revision: String) { self.revision = revision }
    }

    struct Post: Codable, Identifiable, Sendable {
        enum State: String, Codable { case present, deleted, unavailable }
        let id: Int
        let parent: Int?
        let ordinal: Int
        let created: Int?
        var state: State
        var author: Int?
        var context: String?
    }

    struct Mention: Codable, Sendable {
        let post: Int
        var show: String
        let method: String
        let start: Int
        let end: Int
        let stance: String
        let context: String?
    }

    struct Reference: Codable, Sendable {
        let post: Int
        let show: String
        let episodeID: String
        var verified: Bool
        let publisher: String
    }

    struct Seed: Decodable, Sendable {
        let story: Int
        var revision: String
        var posts: [Post]
        var mentions: [Mention]
        var references: [Reference]?

        @concurrent
        static func bundled(services: AppServices = .current) async throws -> Seed {
            var name = switch services.catalogName {
            case "Catalog": "seed"
            case "FixturePairCatalog": "FixturePairDiscussion"
            default: "FixtureDiscussion"
            }
            #if DEBUG
            if services.reviewedDiscussion { name = "seed" }
            #endif
            guard let url = Bundle.main.url(forResource: name, withExtension: "json")
            else { throw CocoaError(.fileNoSuchFile) }
            var seed = try JSONDecoder().decode(Seed.self, from: Data(contentsOf: url))
            #if DEBUG
            if services.retractPair {
                seed.revision += "-retracted"
                seed.mentions.removeAll { $0.post == 12 }
            }
            #endif
            return seed
        }
    }

    // The seed is in preorder. Its committed offset covers posts, then mentions,
    // then independent episode references. No reader sees a partially built tree.
    func importBatch(_ seed: Seed, limit: Int) async throws -> Bool {
        guard (1...256).contains(limit), seed.story == Self.story, seed.posts.first?.id == seed.story,
              !seed.revision.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let revision = seed.revision
        let published = try await store.db.write { tx in
            guard let row = try tx.run("""
                MATCH (s:Player)
                MERGE (d:Discussion:DiscussionData {revision: \(revision)})
                ON CREATE SET d.id = \(seed.story), d.cursor = 0
                RETURN s.discussion AS active, d.cursor AS cursor
                """).first else { throw CocoaError(.fileReadCorruptFile) }
            if try row.get("active", as: String?.self) == revision { return true }
            let offset = try row.get("cursor", as: Int.self)
            let refs = seed.references ?? []
            let referenceStart = seed.posts.count + seed.mentions.count
            let total = referenceStart + refs.count
            guard (0...total).contains(offset) else { throw CocoaError(.fileReadCorruptFile) }
            let end = min(offset + limit, total)
            if offset < seed.posts.count {
                let posts = seed.posts[offset..<min(end, seed.posts.count)].map { item in
                    var post = item
                    // Only reviewed MENTIONS may supply display text.
                    post.context = nil
                    if post.state != .present { post.author = nil }
                    return post
                }
                try tx.run("""
                    MATCH (d:Discussion {revision: \(revision)})
                    UNWIND \(try CypherValue(encoding: posts)) AS item
                    CREATE (n:Post:DiscussionData {revision: \(revision)})-[:PART_OF]->(d)
                    SET n += item
                    """)
                let ids = posts.map(\.id)
                try tx.run("""
                    MATCH (n:Post {revision: \(revision)}) WHERE n.id IN \(ids) AND n.author IS NOT NULL
                    MERGE (u:HNUser:DiscussionData {revision: \(revision), id: n.author})
                    CREATE (u)-[:WROTE]->(n)
                    """)
                let replies = try tx.run("""
                    MATCH (n:Post {revision: \(revision)}) WHERE n.id IN \(ids) AND n.parent IS NOT NULL
                    MATCH (parent:Post {revision: \(revision), id: n.parent})
                    CREATE (n)-[:REPLY_TO]->(parent) RETURN n.id
                    """)
                guard replies.count == posts.count - (offset == 0 ? 1 : 0)
                else { throw CocoaError(.fileReadCorruptFile) }
            }
            if end > seed.posts.count, offset < referenceStart {
                let start = max(0, offset - seed.posts.count)
                let mentions = Array(seed.mentions[start..<min(end, referenceStart) - seed.posts.count])
                try tx.run("""
                    MATCH (s:Player)
                    UNWIND \(try CypherValue(encoding: mentions)) AS item
                    MATCH (n:Post {revision: \(revision), id: item.post, state: 'present'}),
                          (p:Podcast {id: item.show})
                    WHERE p.catalog = s.catalog
                    MERGE (n)-[m:MENTIONS]->(p)
                    SET m += item
                    """)
            }
            if end > referenceStart {
                let verified = refs[max(0, offset - referenceStart)..<end - referenceStart].filter {
                    $0.verified && $0.publisher.hasPrefix("https://") && !$0.episodeID.isEmpty
                }
                try tx.run("""
                    MATCH (s:Player)
                    UNWIND \(try CypherValue(encoding: verified)) AS item
                    MATCH (n:Post {revision: \(revision), id: item.post, state: 'present'}),
                          (p:Podcast {id: item.show})
                    WHERE p.catalog = s.catalog
                    MERGE (n)-[r:VERIFIED_FOR {episodeID: item.episodeID}]->(p)
                    SET r.publisher = item.publisher
                    """)
                try Self.resolve(verified.map(\.episodeID), in: tx, staging: revision)
            }
            try tx.run("MATCH (d:Discussion {revision: \(revision)}) SET d.cursor = \(end)")
            if end == total {
                try tx.run("MATCH (s:Player) SET s.discussion = \(revision)")
            }
            return end == total
        }
        if published { await store.discussionPublication.publish(revision) }
        return published
    }

    func importSeed(_ seed: Seed, batchSize: Int = 64) async throws {
        while try await !importBatch(seed, limit: batchSize) { try Task.checkCancellation() }
        // A starter listing may have appeared while the app was closed.
        let ids = (seed.references ?? []).map(\.episodeID)
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            let batch = Array(ids.dropFirst(start).prefix(batchSize))
            try await store.db.write { try Self.resolve(batch, in: $0) }
        }
        // This also resumes an interrupted purge and discards abandoned stages.
        while true {
            let removed = try await store.db.write("""
                MATCH (s:Player), (n:DiscussionData) WHERE n.revision <> s.discussion
                WITH n LIMIT \(batchSize) DETACH DELETE n RETURN 1
                """)
            if removed.count < batchSize { break }
        }
    }

    // Consume FeedUpdate.changed on the publisher's writer, after upserting PUBLISHED.
    // VERIFIED_FOR survives eviction. A new review removes it with the source post.
    static func resolve(_ ids: [String], in tx: Transaction, staging: String? = nil) throws {
        try tx.run("""
            MATCH (s:Player), (n:Post)-[v:VERIFIED_FOR]->(p:Podcast)-[:PUBLISHED]->(e:Episode)
            WHERE n.revision = coalesce(\(staging), s.discussion) AND p.catalog = s.catalog AND e.showID = p.id
              AND v.episodeID = e.id AND e.id IN \(ids)
              AND \(EpisodeRepository.isReadable)
            MERGE (n)-[r:REFERS_TO]->(e)
            SET r.verified = true, r.publisher = v.publisher
            """)
    }

    struct Supporter: Identifiable, Equatable, Decodable, Sendable {
        let id: Int
        let seedPosts: [Int]
        let candidatePosts: [Int]
    }

    struct Recommendation: Identifiable, Equatable, Sendable {
        let id: String
        let supporters: [Supporter]
    }

    func recommendations(for showID: String) async throws -> [Recommendation] {
        try await store.db.read { try Self.recommendations(for: showID, in: $0, offset: 0, limit: 10) }
    }

    static func recommendations(for showID: String, in tx: Transaction, offset: Int, limit: Int) throws -> [Recommendation] {
        // Only approved matches enter MENTIONS. Split the two MATCHes so a single
        // WROTE can support both shows, then gather the posts once per contributor.
        let rows = try tx.run("""
            MATCH (s:Player), (seed:Podcast {id: \(showID)})<-[:MENTIONS {stance: 'positive'}]-
                  (a:Post)<-[:WROTE]-(u:HNUser)
            WHERE seed.catalog = s.catalog AND a.revision = s.discussion
            WITH DISTINCT u, seed, s
            MATCH (u)-[:WROTE]->(b:Post)-[:MENTIONS {stance: 'positive'}]->(p:Podcast)
            WHERE p.catalog = s.catalog AND b.revision = s.discussion AND p.id <> seed.id
            WITH u, seed, p, b.id AS post ORDER BY post
            WITH u, seed, p, collect(DISTINCT post) AS candidatePosts
            MATCH (u)-[:WROTE]->(a:Post)-[:MENTIONS {stance: 'positive'}]->(seed)
            WHERE a.revision = u.revision
            WITH u, p, candidatePosts, a.id AS source ORDER BY source
            WITH u, p, candidatePosts, collect(DISTINCT source) AS seedPosts ORDER BY u.id
            RETURN p.id AS id, count(DISTINCT u) AS total,
                   collect({id: u.id, seedPosts: seedPosts, candidatePosts: candidatePosts}) AS supporters
            ORDER BY total DESC, id SKIP \(offset) LIMIT \(limit)
            """)
        return try rows.map { row in
            try Recommendation(id: row.get("id"), supporters: row.decode([Supporter].self, column: "supporters"))
        }
    }

    struct Source: Sendable {
        let id: Int
        let context: String?
        let isEpisode: Bool
        let positionsOnly: Bool
    }

    func source(show: Podcast, episodeID: String? = nil) async throws -> Source {
        try await store.db.read { tx in
            if let episodeID, let row = try tx.run("""
                MATCH (s:Player), (n:Post)-[:REFERS_TO {verified: true}]->(e:Episode {id: \(episodeID)})
                    <-[:PUBLISHED]-(p:Podcast {id: \(show.id)})
                WHERE n.revision = s.discussion AND p.catalog = s.catalog
                  AND \(EpisodeRepository.isReadable)
                OPTIONAL MATCH (n)-[m:MENTIONS]->(p)
                RETURN n.id AS id, m.context AS context ORDER BY n.id LIMIT 1
                """).first {
                return try Source(id: row.get("id"), context: row.get("context"), isEpisode: true, positionsOnly: false)
            }
            let row = try tx.run("""
                MATCH (s:Player), (n:Post {id: \(show.commentID)})-[m:MENTIONS]->(p:Podcast {id: \(show.id)})
                WHERE n.revision = s.discussion AND p.catalog = s.catalog
                RETURN m.context AS context, NOT EXISTS {
                    MATCH (other:Post)-[link:MENTIONS]->(p)
                    WHERE other.revision = n.revision AND link.context IS NOT NULL
                } AS positionsOnly LIMIT 1
                """).first
            return try Source(id: show.commentID, context: row?.get("context"), isEpisode: false,
                              positionsOnly: row?.get("positionsOnly") ?? false)
        }
    }

    struct Thread: Sendable {
        let post: Post
        let mentions: [Mention]
        let episodes: [Episode]
    }

    func thread(id: Int) async throws -> Thread? {
        try await store.db.read { tx in
            guard let row = try tx.run("""
                MATCH (s:Player), (n:Post {id: \(id)}) WHERE n.revision = s.discussion RETURN n LIMIT 1
                """).first else { return nil }
            let mentions = try tx.run("""
                MATCH (s:Player), (n:Post {id: \(id)})-[m:MENTIONS]->(p:Podcast)
                WHERE n.revision = s.discussion AND p.catalog = s.catalog
                RETURN m ORDER BY m.start, p.id LIMIT 100
                """)
            let episodes = try tx.run("""
                MATCH (s:Player), (n:Post {id: \(id)})-[:REFERS_TO {verified:true}]->(e:Episode)<-[:PUBLISHED]-(p:Podcast)
                WHERE n.revision = s.discussion AND p.catalog = s.catalog
                  AND \(EpisodeRepository.isReadable)
                RETURN \(EpisodeRepository.metadata) AS entry ORDER BY e.id LIMIT 100
                """)
            let active = try mentions.map { try $0.decode(Mention.self, column: "m") }
            var post = try row.decode(Post.self, column: "n")
            // Every searchable excerpt must be visible here. Ignore any copy
            // on older Post nodes that may now belong to a retired show.
            let contexts = active.compactMap(\.context)
            post.context = contexts.isEmpty ? nil : contexts.joined(separator: "\n\n")
            return try Thread(post: post, mentions: active,
                              episodes: episodes.map { try $0.decode(Episode.self, column: "entry") })
        }
    }

    func replies(to id: Int, after ordinal: Int = -1, limit: Int = 20) async throws -> [Post] {
        let rows = try await store.db.read("""
            MATCH (s:Player), (n:Post)-[:REPLY_TO]->(:Post {id: \(id)})
            WHERE n.revision = s.discussion AND n.ordinal > \(ordinal)
            WITH n, s ORDER BY n.ordinal LIMIT \(min(100, max(1, limit)))
            OPTIONAL MATCH (n)-[m:MENTIONS]->(p:Podcast) WHERE p.catalog = s.catalog
            WITH n, m ORDER BY m.start, p.id
            RETURN n, head(collect(m.context)) AS excerpt ORDER BY n.ordinal
            """)
        return try rows.map {
            var post = try $0.decode(Post.self, column: "n")
            post.context = try $0.get("excerpt")
            return post
        }
    }
}
