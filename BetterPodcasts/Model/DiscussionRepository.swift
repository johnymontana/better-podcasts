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
        private(set) var current: Revision?
        private(set) var topicIDs: Set<String> = []
        var revision: String? { current?.discussion }
        @ObservationIgnored private var generation = 0
        nonisolated init() {}

        func reload(from db: Database) async throws {
            generation += 1
            let request = generation
            // Once the writer commits, cancellation of its caller must not
            // suppress invalidation of a withdrawn review.
            // Discussion-only publication can change the last eligible source
            // for a topic. Read both from the same snapshot, including on retry.
            let snapshot = try await Task {
                try await db.read { tx in
                    try (Revision(in: tx), LibraryStore.selectableTopicIDs(in: tx))
                }
            }.value
            if request == generation { (current, topicIDs) = snapshot }
        }
    }

    struct Revision: Hashable, Sendable {
        let catalog: String
        let starter: String?
        let feed: String?
        let discussion: String?
        fileprivate let coupled: Bool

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

    struct Post: Codable, Identifiable, Sendable {
        enum State: String, Codable { case present, deleted, unavailable }
        let id: Int
        let parent: Int?
        let ordinal: Int
        let created: Int?
        var state: State
        var author: Int?
        var context: String?
        var preorder: Int?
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

    struct EpisodeMention: Codable, Sendable, Equatable {
        enum Certainty: String, Codable { case confirmed, possible }
        enum Listing: String, Codable { case listed, unavailable }

        let post: Int
        var start, end: Int
        let show, publisher, label: String
        let certainty: Certainty
        let listing: Listing
        var parent: Int?
        var explanation: String?
        var episodeID: String?
        var published: Double?
    }

    struct Seed: Decodable, Sendable {
        let story: Int
        var revision: String
        var posts: [Post]
        var mentions: [Mention]
        var references: [Reference]?
        let catalogSHA256: String?
        let starterSHA256: String?
        var episodeMentions: [EpisodeMention]?

        private enum Key: CodingKey {
            case story, revision, posts, mentions, references
            case format, catalogSHA256, starterSHA256, episodeMentions
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            story = try values.decode(Int.self, forKey: .story)
            revision = try values.decode(String.self, forKey: .revision)
            posts = try values.decode([Post].self, forKey: .posts)
            mentions = try values.decode([Mention].self, forKey: .mentions)
            if values.contains(.format) {
                guard try values.decode(Int.self, forKey: .format) == 2, !values.contains(.references)
                else { throw CocoaError(.fileReadCorruptFile) }
                catalogSHA256 = try values.decode(String.self, forKey: .catalogSHA256)
                starterSHA256 = try values.decode(String.self, forKey: .starterSHA256)
                episodeMentions = try values.decode([EpisodeMention].self, forKey: .episodeMentions)
            } else {
                guard !values.contains(.catalogSHA256), !values.contains(.starterSHA256),
                      !values.contains(.episodeMentions) else { throw CocoaError(.fileReadCorruptFile) }
                references = try values.decodeIfPresent([Reference].self, forKey: .references)
                catalogSHA256 = nil
                starterSHA256 = nil
            }
        }

        @concurrent
        static func bundled(services: AppServices = .current) async throws -> Seed {
            var name = switch services.catalogName {
            case "Catalog": "seed"
            case "FixturePairCatalog": "FixturePairDiscussion"
            default: "FixtureDiscussion"
            }
            #if DEBUG
            if let fixture = services.episodeFixture { name = fixture + "Discussion" }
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

    // Validate once, outside the writer. If a source or its supporting
    // parent was withdrawn, its associations must not survive the revision.
    private struct Review: Sendable {
        let starter: EpisodeRepository.Seed
        let catalog: String
        let entries: [EpisodeMention]

        init?(_ seed: Seed, starter: EpisodeRepository.Seed?) throws {
            guard let mentions = seed.episodeMentions else { return nil }
            guard let starter, seed.starterSHA256 == starter.revision,
                  let hex = seed.catalogSHA256, hex.utf8.count == 64,
                  hex.allSatisfy({ "0123456789abcdef".contains($0) }),
                  seed.references == nil, Set(seed.posts.map(\.id)).count == seed.posts.count
            else { throw CocoaError(.fileReadCorruptFile) }
            self.starter = starter
            // Player.catalog stores the digest bytes in Base64.
            let bytes = stride(from: 0, to: 64, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) }
            catalog = Data(bytes).base64EncodedString()
            let shows = Dictionary(uniqueKeysWithValues: starter.episodes.map { ($0.id, $0.showID) })
            let posts = Dictionary(uniqueKeysWithValues: seed.posts.filter {
                $0.state == .present && $0.author != nil
            }.map { ($0.id, $0) })
            let approved = Dictionary(grouping: seed.mentions, by: \.post)
            var normalized: [EpisodeMention] = []
            var byPost: [Int: [String: Int]] = [:]
            var labels: [String: String] = [:]
            for item in mentions {
                guard let url = URLComponents(string: item.publisher), url.scheme == "https",
                      url.host?.isEmpty == false, url.user == nil, url.password == nil,
                      item.start >= 0, item.end > item.start, !item.label.isEmpty,
                      item.certainty == .confirmed || item.explanation?.isEmpty == false,
                      (item.listing == .listed) == (item.episodeID != nil)
                else { throw CocoaError(.fileReadCorruptFile) }
                if let id = item.episodeID, id.isEmpty || shows[id] != item.show {
                    throw CocoaError(.fileReadCorruptFile)
                }
                guard let post = posts[item.post] else { continue }
                if let parent = item.parent {
                    guard post.parent == parent, posts[parent] != nil,
                          approved[parent]?.contains(where: { $0.show == item.show }) == true else { continue }
                }
                let target = item.show + "\0" + (item.episodeID ?? item.publisher)
                if let label = labels[target], label != item.label { throw CocoaError(.fileReadCorruptFile) }
                labels[target] = item.label
                if let index = byPost[item.post]?[target] {
                    var previous = normalized[index]
                    let earlier = (item.start, item.end) < (previous.start, previous.end)
                    previous.start = item.start
                    previous.end = item.end
                    guard previous == item else { throw CocoaError(.fileReadCorruptFile) }
                    if earlier { normalized[index] = item }
                } else {
                    byPost[item.post, default: [:]][target] = normalized.count
                    normalized.append(item)
                }
            }
            entries = normalized
        }
    }

    func importBatch(_ seed: Seed, starter: EpisodeRepository.Seed? = nil, limit: Int) async throws -> Bool {
        try await importBatch(seed, review: Review(seed, starter: starter), limit: limit)
    }

    // The committed offset covers posts, then show mentions, then episode
    // evidence. Only the last writer makes the staged graph and listings visible.
    private func importBatch(_ seed: Seed, review: Review?, limit: Int) async throws -> Bool {
        guard (1...256).contains(limit), seed.story == Self.story, seed.posts.first?.id == seed.story,
              !seed.revision.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        let revision = seed.revision
        let published = try await store.db.write { tx in
            if let review {
                guard try !tx.run("MATCH (s:Player {catalog: \(review.catalog)}) RETURN 1").isEmpty
                else { throw CocoaError(.fileReadCorruptFile) }
                guard try EpisodeRepository.stage(review.starter, in: tx, limit: limit, discussion: revision)
                else { return false }
            }
            guard let row = try tx.run("""
                MATCH (s:Player)
                MERGE (d:Discussion:DiscussionData {revision: \(revision)})
                ON CREATE SET d.id = \(seed.story), d.cursor = 0,
                    d.starter = \(review?.starter.revision), d.catalog = \(review?.catalog)
                RETURN s.discussion AS active, d.cursor AS cursor, d.starter AS starter, d.catalog AS catalog
                """).first, try row.get("starter", as: String?.self) == review?.starter.revision,
                  try row.get("catalog", as: String?.self) == review?.catalog
            else { throw CocoaError(.fileReadCorruptFile) }
            if try row.get("active", as: String?.self) == revision { return true }
            let offset = try row.get("cursor", as: Int.self)
            let refs = seed.references ?? []
            let referenceStart = seed.posts.count + seed.mentions.count
            let total = referenceStart + (review?.entries.count ?? refs.count)
            guard (0...total).contains(offset) else { throw CocoaError(.fileReadCorruptFile) }
            let end = min(offset + limit, total)
            if offset < seed.posts.count {
                let posts = seed.posts[offset..<min(end, seed.posts.count)].enumerated().map { index, item in
                    var post = item
                    post.preorder = offset + index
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
            if end > referenceStart, let review {
                let entries = review.entries[max(0, offset - referenceStart)..<end - referenceStart]
                try Self.stage(entries, revision: revision, starter: review.starter.revision, in: tx)
            } else if end > referenceStart {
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
                try Task.checkCancellation()
                if let review { try EpisodeRepository.publish(review.starter, in: tx) }
                try tx.run("""
                    MATCH (s:Player) SET s.discussion = \(revision),
                        s.discussionStarter = \(review?.starter.revision), s.discussionCatalog = \(review?.catalog)
                    """)
            }
            return end == total
        }
        if published { try await store.discussionPublication.reload(from: store.db) }
        return published
    }

    private static func stage(_ batch: ArraySlice<EpisodeMention>, revision: String,
                              starter: String, in tx: Transaction) throws {
        let sources: Statement = try """
            MATCH (s:Player)
            UNWIND \(try CypherValue(encoding: Array(batch))) AS item
            MATCH (n:Post {revision: \(revision), id: item.post, state: 'present'}), (p:Podcast {id: item.show})
            WHERE p.catalog = s.catalog AND n.author IS NOT NULL
            """
        // No episode node or verified link is created for an unavailable listing.
        let unavailable = try tx.run("""
            \(sources) AND item.listing = 'unavailable'
            CREATE (n)-[m:EPISODE_MENTION]->(p) SET m += item RETURN n.id
            """)
        let listed = try tx.run("""
            \(sources) AND item.listing = 'listed'
            MATCH (p)-[:PUBLISHED]->(e:Episode {id: item.episodeID})
            WHERE e.showID = p.id AND (e.pendingSeed = \(starter) OR e.seed = \(starter))
            CREATE (n)-[m:EPISODE_MENTION]->(e) SET m += item RETURN n.id
            """)
        guard unavailable.count + listed.count == batch.count else { throw CocoaError(.fileReadCorruptFile) }
        // These exact listings become readable with their source in the same
        // publication. A possible association has only EPISODE_MENTION.
        try tx.run("""
            \(sources) AND item.listing = 'listed' AND item.certainty = 'confirmed'
            MATCH (p)-[:PUBLISHED]->(e:Episode {id: item.episodeID})
            CREATE (n)-[:VERIFIED_FOR {episodeID: item.episodeID, publisher: item.publisher}]->(p)
            CREATE (n)-[:REFERS_TO {verified: true, publisher: item.publisher}]->(e)
            """)
    }

    func importSeed(_ seed: Seed, starter: EpisodeRepository.Seed? = nil, batchSize: Int = 64) async throws {
        let review = try Review(seed, starter: starter)
        while try await !importBatch(seed, review: review, limit: batchSize) { try Task.checkCancellation() }
        if let review {
            let episodes = EpisodeRepository(store: store)
            try await episodes.finish(review.starter.revision, limit: batchSize)
            try await episodes.purgeRetired(limit: batchSize)
        }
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
        if review != nil { try await store.checkpoint() }
    }

    // Consume FeedUpdate.changed on the publisher's writer, after upserting PUBLISHED.
    // VERIFIED_FOR survives eviction. A new review removes it with the source post.
    static func resolve(_ ids: [String], in tx: Transaction, staging: String? = nil) throws {
        try tx.run("""
            MATCH (s:Player), (n:Post)-[v:VERIFIED_FOR]->(p:Podcast)-[:PUBLISHED]->(e:Episode)
            WHERE n.revision = coalesce(\(staging), s.discussion) AND p.catalog = s.catalog AND e.showID = p.id
              AND n.state = 'present' AND v.episodeID = e.id AND e.id IN \(ids)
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

    struct Source: Identifiable, Sendable {
        let id: Int
        let created: Int?
        let context: String?
        // nil is the show's source, unrelated to a particular episode.
        let certainty: EpisodeMention.Certainty?
        let explanation: String?
        var isEpisode: Bool { certainty == .confirmed }
        fileprivate let preorder: Int
        fileprivate let start: Int
    }

    struct MentionedEpisode: Identifiable, Sendable {
        struct ID: Hashable, Sendable {
            let show: String
            let target: String // exact episode ID, or publisher reference for an unavailable listing
        }

        let id: ID
        let episode: Episode?
        let title: String
        let published: Date?
        fileprivate(set) var sources: [Source]
        var primary: Source { sources.first(where: \.isEpisode) ?? sources[0] }
        var certainty: EpisodeMention.Certainty { primary.isEpisode ? .confirmed : .possible }
    }

    struct MentionCollection: Sendable {
        let revision: Revision
        let items: [MentionedEpisode]
    }

    func mentionedEpisodes() async throws -> MentionCollection {
        try await store.db.read { tx in
            let revision = try Revision(in: tx)
            guard revision.discussion != nil else { throw CocoaError(.fileNoSuchFile) }
            return try MentionCollection(revision: revision, items: Self.associations(in: tx, revision: revision))
        }
    }

    // Group all reviewed edges before sorting. A later confirmed source can move an earlier possible hit.
    private static func associations(in tx: Transaction, revision: Revision, post: Int? = nil,
                                     show: String? = nil, episodeID: String? = nil) throws -> [MentionedEpisode] {
        let link: Statement = revision.coupled ? "m:EPISODE_MENTION" : "m:REFERS_TO {verified: true}"
        let active: Statement = try """
            n.revision = s.discussion AND n.state = 'present' AND p.catalog = s.catalog
              AND (\(post) IS NULL OR n.id = \(post))
            """
        let source: Statement = """
            OPTIONAL MATCH (n)-[c:MENTIONS]->(p)
            RETURN n.id AS post, n.created AS created, n.preorder AS preorder, c.context AS context,
                   p.id AS show, m,
            """
        var rows = Array(try tx.run("""
            MATCH (s:Player), (n:Post)-[\(link)]->(e:Episode)<-[:PUBLISHED]-(p:Podcast)
            WHERE \(active) AND e.showID = p.id AND \(EpisodeRepository.isReadable)
              AND (\(show) IS NULL OR p.id = \(show)) AND (\(episodeID) IS NULL OR e.id = \(episodeID))
            \(source) \(EpisodeRepository.metadata) AS entry
            """))
        if revision.coupled, episodeID == nil {
            rows += try tx.run("""
                MATCH (s:Player), (n:Post)-[m:EPISODE_MENTION]->(p:Podcast)
                WHERE \(active) AND m.listing = 'unavailable' AND m.show = p.id
                \(source) null AS entry
                """)
        }
        var groups: [MentionedEpisode.ID: MentionedEpisode] = [:]
        for row in rows {
            try Task.checkCancellation()
            let item = revision.coupled ? try row.decode(EpisodeMention.self, column: "m") : nil
            let episode = item?.listing == .unavailable ? nil : try row.decode(Episode.self, column: "entry")
            guard let key = episode?.id ?? item?.publisher, let title = episode?.title ?? item?.label
            else { throw CocoaError(.fileReadCorruptFile) }
            let id = try MentionedEpisode.ID(show: row.get("show"), target: key)
            let post: Int = try row.get("post")
            let source = try Source(id: post, created: row.get("created"), context: row.get("context"),
                                    certainty: item?.certainty ?? .confirmed, explanation: item?.explanation,
                                    preorder: row.get("preorder") ?? post, start: item?.start ?? 0)
            let published = episode?.published ?? item?.published.map(Date.init(timeIntervalSince1970:))
            groups[id, default: MentionedEpisode(id: id, episode: episode, title: title,
                published: published, sources: [])].sources.append(source)
        }
        for id in groups.keys {
            groups[id]?.sources.sort { ($0.preorder, $0.start, $0.id) < ($1.preorder, $1.start, $1.id) }
        }
        return groups.values.sorted { lhs, rhs in
            if post == nil, lhs.certainty != rhs.certainty { return lhs.certainty == .confirmed }
            let a = lhs.primary, b = rhs.primary
            return (a.preorder, a.start, lhs.id.target, lhs.id.show) < (b.preorder, b.start, rhs.id.target, rhs.id.show)
        }
    }

    func sources(show: Podcast, episodeID: String? = nil) async throws -> [Source] {
        try await store.db.read { tx in
            let revision = try Revision(in: tx)
            if let episodeID, let match = try Self.associations(in: tx, revision: revision,
                                                               show: show.id, episodeID: episodeID).first {
                return match.sources
            }
            let row = try tx.run("""
                MATCH (s:Player), (p:Podcast {id: \(show.id)}) WHERE p.catalog = s.catalog
                OPTIONAL MATCH (n:Post)-[m:MENTIONS]->(p)
                WHERE n.revision = s.discussion AND n.id = p.commentID
                RETURN p.commentID AS id, n.created AS created, m.context AS context LIMIT 1
                """).first
            return [try Source(id: row?.get("id") ?? show.commentID, created: row?.get("created"),
                               context: row?.get("context"), certainty: nil, explanation: nil,
                               preorder: 0, start: 0)]
        }
    }

    func source(show: Podcast, episodeID: String? = nil) async throws -> Source {
        let results = try await sources(show: show, episodeID: episodeID)
        return results.first(where: \.isEpisode) ?? results[0]
    }

    struct Thread: Sendable {
        let post: Post
        let mentions: [Mention]
        let associations: [MentionedEpisode]
        var episodes: [Episode] { associations.filter { $0.certainty == .confirmed }.compactMap(\.episode) }
    }

    func thread(id: Int) async throws -> Thread? {
        try await store.db.read { tx in
            try Self.thread(id: id, revision: Revision(in: tx), in: tx)
        }
    }

    private static func thread(id: Int, revision: Revision, in tx: Transaction) throws -> Thread? {
        guard let row = try tx.run("""
            MATCH (s:Player), (n:Post {id: \(id)}) WHERE n.revision = s.discussion RETURN n LIMIT 1
            """).first else { return nil }
        let mentions = try tx.run("""
            MATCH (s:Player), (n:Post {id: \(id)})-[m:MENTIONS]->(p:Podcast)
            WHERE n.revision = s.discussion AND p.catalog = s.catalog
            RETURN m ORDER BY m.start, p.id
            """)
        let active = try mentions.map { try $0.decode(Mention.self, column: "m") }
        var post = try row.decode(Post.self, column: "n")
        // Every searchable excerpt must be visible here. Ignore any copy
        // on older Post nodes that may now belong to a retired show.
        let contexts = active.compactMap(\.context)
        post.context = contexts.isEmpty ? nil : contexts.joined(separator: "\n\n")
        return try Thread(post: post, mentions: active,
                          associations: Self.associations(in: tx, revision: revision, post: id))
    }

    struct ReplyCursor: Equatable, Sendable {
        fileprivate let revision: Revision
        fileprivate let parent: Int
        fileprivate let ordinal: Int
    }

    struct ThreadPage: Sendable {
        let revision: Revision
        let thread: Thread?
        let replies: [Post]
        let next: ReplyCursor?
    }

    func threadPage(id: Int, after: ReplyCursor? = nil, limit: Int = 20) async throws -> ThreadPage {
        try await store.db.read { tx in
            try Self.threadPage(id: id, after: after, limit: limit, revision: Revision(in: tx), in: tx)
        }
    }

    static func threadPage(id: Int, after: ReplyCursor?, limit: Int,
                           revision: Revision, in tx: Transaction) throws -> ThreadPage {
        if let after, after.parent != id || after.revision != revision {
            throw EpisodeRepository.ExpiredCursor()
        }
        let detail = try thread(id: id, revision: revision, in: tx)
        let size = min(100, max(1, limit))
        let rows = try tx.run("""
            MATCH (s:Player), (n:Post)-[:REPLY_TO]->(:Post {id: \(id)})
            WHERE n.revision = s.discussion AND n.ordinal > \(after?.ordinal ?? -1)
            WITH n, s ORDER BY n.ordinal LIMIT \(size + 1)
            OPTIONAL MATCH (n)-[m:MENTIONS]->(p:Podcast) WHERE p.catalog = s.catalog
            WITH n, m ORDER BY m.start, p.id
            RETURN n, head(collect(m.context)) AS excerpt ORDER BY n.ordinal
            """)
        let replies = try rows.prefix(size).map {
            var post = try $0.decode(Post.self, column: "n")
            post.context = try $0.get("excerpt")
            return post
        }
        let next = rows.count > size ? ReplyCursor(revision: revision, parent: id, ordinal: replies[size - 1].ordinal) : nil
        return ThreadPage(revision: revision, thread: detail, replies: replies, next: next)
    }
}
