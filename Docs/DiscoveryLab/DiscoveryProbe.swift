import Foundation
import NaturalLanguage
import Relate

// A disposable, in-memory Relate graph. No app, downloads, or network required.
func exercise() throws {
    let db = try Database.inMemory()
    let conn = try db.connect()

    // One author explicitly suggests both shows in one post. A third mention is a criticism.
    try conn.run("""
        CREATE (s:Podcast {id:'seed'}), (p:Podcast {id:'pair'}), (x:Podcast {id:'other'}),
               (u:HNUser {id:'one'})-[:WROTE]->(c:Post {id:1}),
               (c)-[:MENTIONS {stance:'recommend'}]->(s),
               (c)-[:MENTIONS {stance:'recommend'}]->(p),
               (c)-[:MENTIONS {stance:'criticize'}]->(x)
        """)
    let seed = "seed"
    let original = try conn.run("""
        MATCH (s:Podcast {id: \(seed)})<-[:MENTIONS]-(:Post)<-[:WROTE]-(u:HNUser)
              -[:WROTE]->(:Post)-[:MENTIONS]->(p:Podcast)
        WHERE p.id <> s.id
        RETURN p.id AS id, count(DISTINCT u) AS supporters
        ORDER BY supporters DESC LIMIT 10
        """)
    print("Unsplit pattern, single source item, returned rows:", original.count)
    let positive = "recommend"
    let pairQuery: Statement = try """
        MATCH (s:Podcast {id: \(seed)})<-[a:MENTIONS]-(:Post)<-[:WROTE]-(u:HNUser)
        WHERE a.stance = \(positive)
        WITH DISTINCT u, s
        MATCH (u)-[:WROTE]->(:Post)-[b:MENTIONS]->(p:Podcast)
        WHERE b.stance = \(positive) AND p.id <> s.id
        RETURN p.id AS id, count(DISTINCT u) AS supporters
        ORDER BY supporters DESC, id LIMIT 10
        """
    func checkPairs() throws {
        let pair = try conn.run(pairQuery).single()
        let id: String = try pair.get("id")
        let count: Int = try pair.get("supporters")
        print("Split pattern, positive mentions:", id, count)
        precondition(id == "pair" && count == 1)
    }
    try checkPairs()
    try conn.run("""
        MATCH (u:HNUser), (p:Podcast {id:'pair'})
        CREATE (u)-[:WROTE]->(:Post {id:2})-[:MENTIONS {stance:'recommend'}]->(p)
        """)
    try checkPairs()

    // The nearest item is unavailable. The best playable item must survive LIMIT 1.
    try conn.run("""
        CREATE VECTOR INDEX passage_vec IF NOT EXISTS FOR (d:Passage) ON (d.embedding)
        WITH [d.space] OPTIONS {indexConfig: {
            `vector.dimensions`: 3, `vector.similarity_function`: 'cosine',
            `vector.quantization.type`: 'NONE'}}
        """)
    try conn.run("CREATE FULLTEXT INDEX passage_text IF NOT EXISTS FOR (d:Passage) ON EACH [d.text]")
    let samples: [(String, Bool, Bool, String, String, [Float])] = [
        ("missing", false, false, "A", "payment system", [1, 0, 0]),
        ("finished", true, true, "A", "payment network", [1, 0, 0]),
        ("wrong-space", true, false, "B", "cosmology", [1, 0, 0]),
        ("local", true, false, "A", "payment rails", [0.8, 0.6, 0]),
        ("other", true, false, "A", "jazz piano", [0, 1, 0])
    ]
    for (id, downloaded, finished, space, text, vector) in samples {
        let value = try CypherValue(vector: vector)
        try conn.run("""
            MATCH (p:Podcast {id: \(seed)})
            CREATE (p)-[:PUBLISHED]->(e:Episode {id: \(id), downloaded: \(downloaded), finished: \(finished)})
                   -[:HAS_PASSAGE]->(:Passage {text: \(text), space: \(space), embedding: \(value)})
            """)
    }
    let space = "A"
    let q = try CypherValue(vector: [Float(1), 0, 0])
    let hit = try conn.run("""
        MATCH (p:Podcast)-[:PUBLISHED]->(e:Episode)-[:HAS_PASSAGE]->(d:Passage)
        SEARCH d IN (VECTOR INDEX passage_vec FOR \(q) WHERE d.space = \(space) LIMIT 1)
        SCORE AS score
        WHERE e.downloaded = true AND e.finished = false
        RETURN p.id AS showID, e.id AS episodeID, score
        ORDER BY score DESC, episodeID
        """).single()
    let episodeID: String = try hit.get("episodeID")
    let score: Double = try hit.get("score")
    print("Filtered graph and vector result:", episodeID, score)
    precondition(episodeID == "local" && abs(score - 0.9) < 0.0001)
    let term = "payment"
    let id = try conn.run("""
        MATCH (e:Episode)-[:HAS_PASSAGE]->(d:Passage)
        SEARCH d IN (FULLTEXT INDEX passage_text FOR \(term) LIMIT 1)
        SCORE AS relevance
        WHERE e.downloaded = true AND e.finished = false
        RETURN e.id AS episodeID ORDER BY relevance DESC
        """).scalar(as: String.self)
    print("Filtered graph and text result:", id)
    precondition(id == "local")

    guard let model = NLEmbedding.sentenceEmbedding(for: .english),
          let query = model.vector(for: "credit card payments"),
          let text = model.vector(for: "banks process debit card transactions") else {
        print("No local English sentence model available. Deterministic graph checks passed.")
        return
    }
    let queryVector = try CypherValue(vector: query.map(Float.init))
    let textVector = try CypherValue(vector: text.map(Float.init))
    let modelKey = "nl-en-\(model.revision)-\(model.dimension)-v1"
    let fixtures = [
        ("pair", "banking", true, textVector),
        ("pair", "no-file", false, queryVector),
        ("other", "negative-mention", true, queryVector)
    ]
    for (showID, id, available, vector) in fixtures {
        try conn.run("""
            MATCH (p:Podcast {id: \(showID)})
            CREATE (p)-[:PUBLISHED]->(e:Episode {id: \(id), downloaded: \(available), finished: false})
                   -[:HAS_PASSAGE]->(:Passage:EnglishText {space: \(modelKey), embeddingEN: \(vector)})
            """)
    }
    // First restrict the graph by endorsement and download. Then score the surviving passages.
    let result = try conn.run("""
        MATCH (s:Podcast {id: \(seed)})<-[a:MENTIONS]-(:Post)<-[:WROTE]-(u:HNUser)
        WHERE a.stance = \(positive)
        WITH DISTINCT u, s
        MATCH (u)-[:WROTE]->(:Post)-[b:MENTIONS]->(p:Podcast)
        WHERE b.stance = \(positive) AND p.id <> s.id
        WITH p, count(DISTINCT u) AS supporters
        MATCH (p)-[:PUBLISHED]->(e:Episode)-[:HAS_PASSAGE]->(d:EnglishText)
        WHERE e.downloaded = true AND e.finished = false AND d.space = \(modelKey)
        WITH p, e, supporters, max(vector.similarity.cosine(d.embeddingEN, \(queryVector))) AS score
        RETURN p.id AS showID, e.id AS episodeID, supporters, score
        ORDER BY score DESC, supporters DESC, episodeID LIMIT 10
        """).single()
    let best: String = try result.get("episodeID")
    let relevance: Double = try result.get("score")
    let authors: Int = try result.get("supporters")
    print("Apple model, local episode, supporters, cosine score:", modelKey, best, authors, relevance)
    precondition(best == "banking" && authors == 1 && relevance.isFinite)
}

do {
    try exercise()
} catch {
    print("Probe failed:", error)
    exit(1)
}
