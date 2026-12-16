import Foundation
import Relate

struct Topic: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let label: String
    var aliases: [String] = []

    var terms: [String] { [label] + aliases }
}

struct TopicTaxonomy: Sendable {
    let revision: Int
    let topics: [Topic]
    let episodeTags: [String: String]

    static let reviewed = TopicTaxonomy(revision: 1, topics: [
        Topic(id: "arts", label: "Arts", aliases: ["Art"]),
        Topic(id: "business", label: "Business"),
        Topic(id: "comedy", label: "Comedy"),
        Topic(id: "culture", label: "Culture"),
        Topic(id: "history", label: "History"),
        Topic(id: "news", label: "News"),
        Topic(id: "philosophy", label: "Philosophy"),
        Topic(id: "science", label: "Science"),
        Topic(id: "society", label: "Society"),
        Topic(id: "sports", label: "Sports"),
        Topic(id: "technology", label: "Technology", aliases: ["Tech"])
    ], episodeTags: [
        "arts": "arts", "business": "business", "comedy": "comedy", "culture": "culture",
        "history": "history", "news": "news", "philosophy": "philosophy", "science": "science",
        "society": "society", "sports": "sports", "technology": "technology", "tech": "technology"
    ])

    func topic(named category: String) -> Topic? {
        let key = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return topics.first { $0.terms.contains { $0.lowercased() == key } }
    }
}

struct TopicEvidence: Sendable, Equatable {
    let topic: Topic
    let source: String
    let inherited: Bool
}

extension LibraryStore {
    // Keep the completion marker absent until all the derived links have been
    // rebuilt. On interruption the next load repeats this before exposing the store.
    func rebuildTopics() async throws {
        try await db.write("MATCH (s:Player) REMOVE s.taxonomy")
        while true {
            let removed = try await db.write("""
                MATCH ()-[r:ABOUT]->(:Topic) WITH r LIMIT 256 DELETE r RETURN 1 AS removed
                """)
            if removed.count < 256 { break }
        }
        try await db.write { tx in
            try tx.run("MATCH (t:Topic) DELETE t")
            try tx.run("""
                UNWIND \(try CypherValue(encoding: taxonomy.topics)) AS topic
                CREATE (t:Topic) SET t += topic, t.source = 'editorial', t.revision = \(taxonomy.revision)
                """)
        }
        var last = ""
        while true {
            let after = last
            let ids = try await db.write { tx in
                let rows = try tx.run("""
                    MATCH (s:Player), (p:Podcast) WHERE p.catalog = s.catalog AND p.id > \(after)
                    RETURN p.id AS id, p.category AS category ORDER BY id LIMIT 128
                    """)
                let links = try rows.compactMap { row -> [String: String]? in
                    let category: String = try row.get("category")
                    guard let topic = taxonomy.topic(named: category) else { return nil }
                    return try ["id": row.get("id"), "topic": topic.id]
                }
                try tx.run("""
                    UNWIND \(links) AS link MATCH (p:Podcast {id: link.id}), (t:Topic {id: link.topic})
                    CREATE (p)-[:ABOUT {source: 'Podcast.category', revision: \(taxonomy.revision)}]->(t)
                    """)
                return try rows.map { try $0.get("id", as: String.self) }
            }
            guard ids.count == 128, let id = ids.last else { break }
            last = id
        }

        // The catalog may have invalidated the old discussion before the
        // replacement publishes. Map publisher tags now, gate visibility on read.
        last = ""
        while true {
            let after = last
            let ids = try await db.write { tx in
                let rows = try tx.run("""
                    MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)
                    WHERE p.catalog = s.catalog AND p.id = e.showID AND e.publisherTags IS NOT NULL
                        AND e.id > \(after)
                    RETURN e.id AS id, e.publisherTags AS tags ORDER BY id LIMIT 128
                    """)
                let tags = try rows.map { try ($0.get("id", as: String.self), $0.get("tags", as: [String].self)) }
                try linkEpisodes(tags, tx: tx)
                return tags.map(\.0)
            }
            guard ids.count == 128, let id = ids.last else { break }
            last = id
        }
        try await updatePublication { tx in
            try tx.run("MATCH (s:Player) SET s.taxonomy = \(taxonomy.revision)")
            return true
        }
    }

    private func linkEpisodes(_ entries: [(String, [String])], tx: Transaction) throws {
        let links = entries.flatMap { id, tags in
            Set(tags.compactMap { taxonomy.episodeTags[$0.lowercased()] }).sorted().map {
                ["id": id, "topic": $0]
            }
        }
        guard !links.isEmpty else { return }
        try tx.run("""
            UNWIND \(links) AS link MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode {id: link.id}),
                (t:Topic {id: link.topic})
            WHERE p.catalog = s.catalog AND p.id = e.showID
            CREATE (e)-[:ABOUT {source: 'Episode.category', revision: \(taxonomy.revision)}]->(t)
            """)
    }

    func updateTopics(_ update: FeedUpdate, tx: Transaction) throws {
        // Evicted nodes are detached or kept by the starter for a later review.
        // Only a publisher correction replaces a surviving node's tags.
        let ids = update.changed.map(\.id)
        try tx.run("""
            UNWIND \(ids) AS id MATCH (:Episode {id:id})-[r:ABOUT]->(:Topic) DELETE r
            """)
        try linkEpisodes(update.changed.map { ($0.id, $0.publisherTags ?? []) }, tx: tx)
    }

    static func selectableTopicIDs(in tx: Transaction) throws -> Set<String> {
        let rows = try tx.run("""
            MATCH (s:Player), (p:Podcast)-[:ABOUT]->(t:Topic)
            WHERE s.taxonomy IS NOT NULL AND p.catalog = s.catalog
            RETURN DISTINCT t.id AS id
            UNION ALL
            MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode)-[:ABOUT]->(t:Topic)
            WHERE s.taxonomy IS NOT NULL AND p.catalog = s.catalog AND p.id = e.showID AND \(EpisodeRepository.isListed)
            RETURN DISTINCT t.id AS id
            """)
        return try Set(rows.map { try $0.get("id", as: String.self) })
    }

    @MainActor
    func selectableTopics() -> [Topic] {
        let ids = publication.topicIDs
        return taxonomy.topics.filter { ids.contains($0.id) }
    }
}

extension EpisodeRepository {
    // Apply the ID predicate only AFTER choosing the evidence. A different
    // explicit topic must suppress inheritance just as a matching one does.
    static let effectiveTopics: Statement = """
        OPTIONAL MATCH (e)-[direct:ABOUT]->(explicitTopic:Topic)
        OPTIONAL MATCH (p)-[fallback:ABOUT]->(showTopic:Topic)
        WITH *, coalesce(explicitTopic, showTopic) AS topic,
             coalesce(direct.source, fallback.source) AS source, explicitTopic IS NULL AS inherited
        """

    func topics(for episodeID: String) async throws -> [TopicEvidence] {
        try await store.db.read { tx in
            try Self.topics(for: episodeID, visibility: Self.isListed, in: tx)
        }
    }

    static func topics(for episodeID: String, visibility: Statement, in tx: Transaction) throws -> [TopicEvidence] {
        let rows = try tx.run("""
            MATCH (s:Player), (p:Podcast)-[:PUBLISHED]->(e:Episode {id: \(episodeID)})
            WHERE p.catalog = s.catalog AND \(visibility)
            \(Self.effectiveTopics)
            WHERE topic IS NOT NULL RETURN topic, source, inherited ORDER BY topic.id
            """)
        return try rows.map {
            try TopicEvidence(topic: $0.decode(Topic.self, column: "topic"),
                              source: $0.get("source"), inherited: $0.get("inherited"))
        }
    }
}
