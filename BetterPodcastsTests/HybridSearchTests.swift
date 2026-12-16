#if DEBUG
import Relate
import XCTest
@testable import BetterPodcasts

final class HybridSearchTests: EpisodeFixtureTests {
    @MainActor
    private func prepare(_ search: SearchRepository, using provider: any EmbeddingProvider) async throws {
        let job = IndexJob(store: search.store, embeddings: provider)
        var progress = try await job.start(selected: [], manual: [], pinned: [])
        for _ in 0..<20 where !progress.complete { progress = try await job.advance(progress) }
        XCTAssertTrue(progress.complete)
    }

    @MainActor
    func testFilteredTopOneAndDuplicateSamePostSupport() async throws {
        let provider = KnownEmbeddings()
        let (corpus, search, library, downloads) = try await searchBenchmark(embeddings: provider)
        try await prepare(search, using: provider)
        let closest = try CypherValue(vector: [Float(1)] + Array(repeating: 0, count: 511))
        let next = try CypherValue(vector: [Float(0.8), 0.6] + Array(repeating: 0, count: 510))
        try await search.store.db.write([
            """
            MATCH (u:HNUser {id:2}), (p:Podcast {id:'173001861'})
            CREATE (u)-[:WROTE]->(n:Post {id:20, revision:'judgments-1', state:'present'}),
                   (n)-[:MENTIONS {stance:'positive'}]->(p)
            """,
            """
            MATCH (v:EnglishVector)
            WHERE v.sourceID IN ['a-stale','b-finished','c-critic','d-unknown','f-partial']
            SET v.value = \(closest), v.space = CASE WHEN v.sourceID = 'f-partial' THEN 'old' ELSE v.space END
            """,
            """
            MATCH (e:Episode {id:'e-partial'})-[:HAS_PASSAGE]->(d:Passage), (v:EnglishVector {id:d.id})
            CREATE (e)-[:HAS_PASSAGE]->(copy:Passage), (second:EnglishVector)
            SET copy = d{.*, id:'notes:e-partial:1'}, second = v{.*, id:'notes:e-partial:1', value:\(next)}
            """
        ])
        let query = SearchRepository.Query(term: "payment networks", topicIDs: ["arts", "history"], seedShowID: show,
                                           requireShared: true, unfinished: true, maxMinutes: 3, localOnly: true)
        for mode in SearchRepository.Experiment.allCases {
            let top = try await search.evaluate(query, mode: mode, using: provider, library: library, downloads: downloads, limit: 1)
            XCTAssertEqual(top.map(\.id), ["e-partial"])
            let best = try XCTUnwrap(top.first)
            XCTAssertEqual(best.semantic?.id, "notes:e-partial:1")
            XCTAssertEqual(try XCTUnwrap(best.semantic?.score), 0.9, accuracy: 0.0001)
            XCTAssertEqual(best.supporters, [.init(id: 2, seedPosts: [50876509], candidatePosts: [20, 50876509])])
            let all = try await search.evaluate(query, mode: mode, using: provider, library: library, downloads: downloads)
            XCTAssertEqual(all.map(\.id), ["e-partial", "f-partial", "g-long"])
            XCTAssertEqual(all.first { $0.id == "f-partial" }?.semantic?.id, "topic:history")
        }
        let winner = try XCTUnwrap(corpus.episodes.first { $0.id == "e-partial" })
        try FileManager.default.removeItem(at: XCTUnwrap(downloads.localURL(for: winner)))
        let refill = try await search.evaluate(query, mode: .hybrid, using: provider, library: library, downloads: downloads, limit: 1)
        XCTAssertEqual(refill.map(\.id), ["f-partial"])
    }

    @MainActor
    func testIndexedWindowRefillsPastRepeatedPassages() async throws {
        let provider = KnownEmbeddings()
        let (_, search, library, downloads) = try await searchBenchmark(embeddings: provider)
        try await prepare(search, using: provider)
        let closest = try CypherValue(vector: [Float(1)] + Array(repeating: 0, count: 511))
        let debit = try CypherValue(vector: [Float(0.8), 0.6] + Array(repeating: 0, count: 510))
        let chip = try CypherValue(vector: [Float(0.6), 0.8] + Array(repeating: 0, count: 510))
        try await search.store.db.write([
            """
            MATCH (v:EnglishVector)
            WHERE v.sourceID IN ['a-stale','f-partial','debit','chip']
            SET v.value = CASE v.sourceID WHEN 'debit' THEN \(debit) WHEN 'chip' THEN \(chip) ELSE \(closest) END,
                v.space = CASE WHEN v.sourceID = 'f-partial' THEN 'old' ELSE v.space END
            """,
            """
            MATCH (e:Episode {id:'debit'})-[:HAS_PASSAGE]->(d:Passage), (v:EnglishVector {id:d.id})
            UNWIND range(1,64) AS ordinal
            WITH e, d, v, 'notes:debit:' + toString(ordinal) AS key
            CREATE (e)-[:HAS_PASSAGE]->(copy:Passage), (second:EnglishVector)
            SET copy = d{.*, id:key}, second = v{.*, id:key}
            """
        ])
        // 17 verified candidates use the index. More than a full window of
        // tied passages belong to one episode, so the runner must widen it.
        let query = SearchRepository.Query(term: "debit authorization", localOnly: true)
        let hits = try await search.evaluate(query, mode: .hybrid, using: provider, library: library, downloads: downloads, limit: 2)
        XCTAssertEqual(hits.map(\.id), ["debit", "chip"])
        XCTAssertEqual(hits.map(\.semantic?.id), ["notes:debit:0", "notes:chip:0"])
        XCTAssertTrue(hits.allSatisfy { $0.snippet == nil && $0.supporters.isEmpty })
    }

    @MainActor
    func testIndependentUnionExactNamesFusionAndEvidence() async throws {
        let provider = KnownEmbeddings()
        let (_, search, library, downloads) = try await searchBenchmark(embeddings: provider)
        try await prepare(search, using: provider)
        var query = SearchRepository.Query(term: "payment networks", topicIDs: ["technology"], seedShowID: show)
        let pair = try await search.evaluate(query, mode: .hybrid, using: provider, library: library, downloads: downloads)
        let chip = try XCTUnwrap(pair.first)
        XCTAssertEqual(chip.id, "chip")
        XCTAssertEqual(chip.supporters.map(\.id), [2, 3])
        XCTAssertEqual(chip.keywordPassageID, "notes:chip:0")
        XCTAssertTrue(chip.snippet?.contains("payment networks") == true)
        XCTAssertEqual(try XCTUnwrap(chip.fusionScore), 3.0 / 61, accuracy: 1e-12)

        query.topicIDs = []
        try await search.store.db.write("""
            MATCH (v:EnglishVector) WHERE v.sourceID IN ['history','coins','arts','gate'] DELETE v
            """)
        let hits = try await search.evaluate(query, mode: .hybrid, using: provider, library: library, downloads: downloads)
        XCTAssertEqual(hits.first?.id, "wires")
        XCTAssertEqual(hits.first?.exactName, true)
        XCTAssertEqual(Set(hits.map(\.id)).count, hits.count)
        XCTAssertEqual(Set(hits.prefix(4).map(\.episode.showID)).count, 4)
        let graph = try XCTUnwrap(hits.first { $0.id == "coins" })
        XCTAssertNil(graph.semantic)
        XCTAssertNil(graph.snippet)
        XCTAssertEqual(graph.supporters.map(\.id), [2])
        let text = try XCTUnwrap(hits.first { $0.id == "gate" })
        XCTAssertNil(text.semantic)
        XCTAssertTrue(text.supporters.isEmpty)
        XCTAssertEqual(text.keywordPassageID, "notes:gate:0")
        let vector = try XCTUnwrap(hits.first { $0.id == "debit" })
        XCTAssertEqual(vector.semantic?.sourceID, vector.id)
        XCTAssertTrue(vector.supporters.isEmpty)
        XCTAssertNil(vector.snippet)
    }

    @MainActor
    func testEncoderFallbackKeepsProductionRanking() async throws {
        let provider = KnownEmbeddings()
        let (_, search, library, downloads) = try await searchBenchmark(embeddings: provider)
        let query = SearchRepository.Query(term: "payment networks", seedShowID: show, localOnly: true)
        try await prepare(search, using: provider)
        let baseline = try await search.ranked(query, library: library, downloads: downloads)
        XCTAssertEqual(baseline.map(\.id), ["chip", "gate"])
        for provider in [KnownEmbeddings(fault: .missing), KnownEmbeddings(revision: 2)] {
            for mode in SearchRepository.Experiment.allCases {
                let hits = try await search.evaluate(query, mode: mode, using: provider, library: library, downloads: downloads)
                XCTAssertEqual(hits.map(\.id), baseline.map(\.id))
                XCTAssertEqual(hits.map(\.supporters), baseline.map(\.supporters))
                XCTAssertTrue(hits.allSatisfy { $0.semantic == nil && $0.fusionScore == nil })
            }
        }
    }

    @MainActor
    func testConcurrentRefreshKeepsOneRevision() async throws {
        let provider = KnownEmbeddings()
        let (corpus, search, library, downloads) = try await searchBenchmark(embeddings: provider)
        try await prepare(search, using: provider)
        let query = SearchRepository.Query(term: "payment networks", seedShowID: show)
        let encoded = await EmbeddingIndex.Request(query.term, using: provider)
        let request = try XCTUnwrap(encoded)
        let publisher = try XCTUnwrap(corpus.catalog.first { $0.id == show })
        let changed = episode("wires", title: "Correction")
        let started = AsyncStream.makeStream(of: Void.self)
        let committed = DispatchSemaphore(value: 0)
        let refresh = Task {
            defer { committed.signal() }
            for await _ in started.stream {
                _ = try await EpisodeRepository(store: search.store).publish([changed], for: publisher, status: .init())
                break
            }
        }
        defer { started.continuation.finish() }
        // Relate runs the synchronous read on its own queue. Commit a publisher
        // correction after reading the votes but before ranking the episodes.
        let before = try await search.store.db.read { tx in
            let scope = try SearchRepository.Scope(query, in: tx)
            started.continuation.yield()
            XCTAssertEqual(committed.wait(timeout: .now() + 10), .success)
            return try scope.candidates(query.term, request: request, mode: .hybrid, library: library, size: 60, in: tx)
        }
        try await refresh.value
        let old = try XCTUnwrap(before?.first)
        XCTAssertEqual(old.id, "wires")
        XCTAssertTrue(old.exactName)
        XCTAssertEqual(old.episode.title, "Payment Networks")
        XCTAssertEqual(old.semantic?.id, "notes:wires:0")
        let current = try await search.evaluate(query, mode: .hybrid, using: provider, library: library,
                                                downloads: downloads, limit: corpus.episodes.count)
        let new = try XCTUnwrap(current.first { $0.id == changed.id })
        XCTAssertEqual(new.episode.title, changed.title)
        XCTAssertFalse(new.exactName)
        XCTAssertNil(new.keywordPassageID)
        XCTAssertEqual(new.semantic?.id, "topic:business")
    }

    @MainActor
    func testJudgedOfflineSearch() async throws {
        struct Report: Encodable {
            let version, sha256, encoder: String
            var modes: [String: SearchBenchmark.Ranking] = [:]
        }
        let provider = SentenceEmbeddings()
        let (corpus, search, library, downloads) = try await searchBenchmark(embeddings: provider)
        try await prepare(search, using: provider)
        let progress = try await IndexJob(store: search.store).progress()
        var report = Report(version: corpus.version, sha256: SearchBenchmark.digest,
                            encoder: progress?.space ?? "baseline fallback")
        for mode in SearchRepository.Experiment.allCases {
            let name = String(describing: mode)
            let ranking = try await corpus.evaluate(corpus.evaluation, mode: name, library: library) { query, state in
                try await search.evaluate(query, mode: mode, using: provider, library: state, downloads: downloads, limit: 10).map(\.id)
            }
            XCTAssertEqual(ranking.aggregate.requests, 44)
            XCTAssertEqual(ranking.aggregate.noEligibleAnswer, 5)
            XCTAssertEqual(ranking.aggregate.violations, 0)
            report.modes[name] = ranking
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let attachment = try XCTAttachment(data: encoder.encode(report), uniformTypeIdentifier: "public.json")
        attachment.name = "search-experiments"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
