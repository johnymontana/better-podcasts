#if DEBUG
import XCTest
@testable import RelatedPodcasts

struct SearchBenchmark: Decodable {
    static let digest = "72384e1c4c350e970aa5465b59bcb110e5bff5b0740294c474e7752afb25cf74"

    let version: String
    let catalog: [Podcast]
    let discussion: DiscussionRepository.Seed
    let episodes: [Episode]
    let downloaded, deleted, finished: Set<String>
    let positions: [String: Double]
    let filters: [String: Scope]
    let evaluation, tuning: [Request]

    struct Scope: Decodable {
        let topicIDs: Set<String>
        let seedShowID: String?
        let requireShared, unfinished: Bool
        let maxMinutes: Int?
        let localOnly: Bool
        let rate: Float
        let eligible: Set<String>

        func query(_ term: String) -> SearchRepository.Query {
            .init(term: term, topicIDs: topicIDs, seedShowID: seedShowID, requireShared: requireShared,
                  unfinished: unfinished, maxMinutes: maxMinutes, localOnly: localOnly)
        }
    }

    struct Request: Decodable {
        let id, slice, term, scope: String
        let grades: [String: Int]
    }

    struct Result: Encodable {
        let id, slice: String
        let orderedIDs, forbidden: [String]
        let repeatedShows: Int
        let recall10, ndcg10: Double?

        init(_ request: Request, ids: [String], eligible: Set<String>, shows: [String: String]) {
            id = request.id
            slice = request.slice
            orderedIDs = ids
            forbidden = ids.filter { !eligible.contains($0) }
            let top = ids.prefix(10)
            let showIDs = top.compactMap { shows[$0] }
            repeatedShows = showIDs.count - Set(showIDs).count

            // Never give credit for a forbidden hit, even if it has a perfect grade.
            let relevant = request.grades.filter { eligible.contains($0.key) && $0.value > 0 }
            guard !relevant.isEmpty else {
                recall10 = nil
                ndcg10 = nil
                return
            }
            func dcg(_ grades: [Int]) -> Double {
                grades.prefix(10).enumerated().reduce(0) { total, pair in
                    total + (pow(2.0, Double(pair.element)) - 1) / log2(Double(pair.offset + 2))
                }
            }
            recall10 = Double(Set(top).intersection(relevant.keys).count) / Double(relevant.count)
            ndcg10 = dcg(top.map { relevant[$0] ?? 0 }) / dcg(relevant.values.sorted(by: >))
        }
    }

    struct Metrics: Encodable {
        let requests, noEligibleAnswer, misses, repeatedShows, violations: Int
        let recall10, ndcg10: Double?

        init(_ results: [Result]) {
            let recalls = results.compactMap(\.recall10)
            requests = results.count
            noEligibleAnswer = requests - recalls.count
            misses = recalls.filter { $0 == 0 }.count
            repeatedShows = results.map(\.repeatedShows).reduce(0, +)
            violations = results.flatMap(\.forbidden).count
            recall10 = recalls.isEmpty ? nil : recalls.reduce(0, +) / Double(recalls.count)
            ndcg10 = recalls.isEmpty ? nil : results.compactMap(\.ndcg10).reduce(0, +) / Double(recalls.count)
        }
    }

    struct Ranking: Encodable {
        let results: [Result]
        let aggregate: Metrics
        let slices: [String: Metrics]
    }

    // The candidate sees the production request, never the grades or expected IDs.
    @MainActor
    func evaluate(_ requests: [Request], mode: String, library: Library,
                  rank: (SearchRepository.Query, Library) async throws -> [String]) async throws -> Ranking {
        let shows = Dictionary(uniqueKeysWithValues: episodes.map { ($0.id, $0.showID) })
        var results: [Result] = []
        for request in requests {
            let scope = try XCTUnwrap(filters[request.scope])
            var state = library
            state.rate = scope.rate
            let ids = try await rank(scope.query(request.term), state)
            let row = Result(request, ids: ids, eligible: scope.eligible, shows: shows)
            XCTAssertEqual(Set(ids).count, ids.count, "\(mode) \(request.id) repeated episode in \(ids)")
            XCTAssertEqual(row.forbidden, [], "\(mode) \(request.id) violates \(request.scope)")
            results.append(row)
        }
        return Ranking(results: results, aggregate: Metrics(results),
                       slices: Dictionary(grouping: results, by: \.slice).mapValues(Metrics.init))
    }
}

extension EpisodeFixtureTests {
    @MainActor
    func searchBenchmark(embeddings: (any EmbeddingProvider)? = nil) async throws -> (SearchBenchmark, SearchRepository, Library, Downloads) {
        let bundle = Bundle(for: SearchBenchmarkTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "SearchCorpusV1", withExtension: "json"))
        let data = try Data(contentsOf: url)
        XCTAssertEqual(data.sha256Hex, SearchBenchmark.digest)
        let corpus = try JSONDecoder().decode(SearchBenchmark.self, from: data)
        var services = offlineServices()
        services.embeddings = embeddings
        let catalog = try JSONEncoder().encode(corpus.catalog)
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        try await EpisodeRepository(store: store).importSeed(seed(corpus.episodes))
        try await DiscussionRepository(store: store).importSeed(corpus.discussion)
        let search = SearchRepository(store: store)
        try await search.prepare()

        downloads.setTransfersAllowed(true)
        for episode in corpus.episodes where corpus.downloaded.contains(episode.id) { downloads.start(episode) }
        await downloads.waitForIdle()
        downloads.setTransfersAllowed(false)
        services.policy.setOffline(true)
        await services.policy.confirmOffline()
        let (_, original) = try await store.load(catalog: catalog)
        var library = original
        XCTAssertEqual(Set(library.records.values.filter(\.downloaded).map(\.episode.id)), corpus.downloaded)
        for id in corpus.finished { library.records[id]?.finished = true }
        for (id, position) in corpus.positions { library.records[id]?.position = position }
        try await store.save(library, replacing: original)
        for episode in corpus.episodes where corpus.deleted.contains(episode.id) {
            try FileManager.default.removeItem(at: XCTUnwrap(downloads.localURL(for: episode)))
        }
        if let embeddings {
            XCTAssertTrue(store.supportsEmbeddings)
            let job = IndexJob(store: store, embeddings: embeddings)
            var progress = try await job.start(selected: [], manual: [], pinned: [])
            for _ in 0..<20 where !progress.complete { progress = try await job.advance(progress) }
            XCTAssertTrue(progress.complete)
        }
        return (corpus, search, library, downloads)
    }
}

final class SearchBenchmarkTests: EpisodeFixtureTests {
    func testHandScoredRankingAndEmptyAnswers() throws {
        let request = SearchBenchmark.Request(id: "tie", slice: "exact", term: "", scope: "",
                                              grades: ["a": 1, "b": 2, "d": 1, "missing": 2])
        let shows = ["a": "1", "b": "1", "c": "2", "d": "3"]
        let eligible = Set(shows.keys)
        // Tied scores resolve to a, b, c. Ideal grades 2,1,1 vs actual 1,2,0.
        let tie = SearchBenchmark.Result(request, ids: ["a", "b", "c"], eligible: eligible, shows: shows)
        XCTAssertEqual(try XCTUnwrap(tie.recall10), 2.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tie.ndcg10), 0.7002755876478819, accuracy: 1e-12)
        let miss = SearchBenchmark.Result(request, ids: [], eligible: eligible, shows: shows)
        let empty = SearchBenchmark.Result(request, ids: [], eligible: ["c"], shows: shows)
        XCTAssertNil(empty.recall10)
        XCTAssertNil(empty.ndcg10)
        let metrics = SearchBenchmark.Metrics([tie, miss, empty])
        XCTAssertEqual(metrics.noEligibleAnswer, 1)
        XCTAssertEqual(metrics.misses, 1)
        XCTAssertEqual(metrics.repeatedShows, 1)
        XCTAssertEqual(try XCTUnwrap(metrics.recall10), 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(metrics.ndcg10), 0.35013779382394095, accuracy: 1e-12)

        let perfect = SearchBenchmark.Result(request, ids: ["b", "a", "d", "missing"],
                                             eligible: eligible, shows: shows)
        XCTAssertEqual(perfect.ndcg10, 1)
        XCTAssertEqual(perfect.recall10, 1)
        XCTAssertEqual(perfect.forbidden, ["missing"])
        XCTAssertEqual(SearchBenchmark.Metrics([perfect]).violations, 1)

        let ten = (0..<10).map(String.init)
        let invalid = SearchBenchmark.Result(request, ids: ten + ["missing", "b"],
                                             eligible: eligible.union(ten), shows: shows)
        XCTAssertEqual(invalid.forbidden, ["missing"])
        XCTAssertEqual(invalid.recall10, 0)
        XCTAssertEqual(invalid.ndcg10, 0)
    }

    @MainActor
    func testIndependentEligibilityAndJudgments() async throws {
        let (corpus, search, library, downloads) = try await searchBenchmark()
        let requests = corpus.evaluation + corpus.tuning
        XCTAssertEqual(corpus.evaluation.count, 44)
        XCTAssertEqual(corpus.tuning.count, 3)
        XCTAssertEqual(Set(requests.map(\.id)).count, requests.count)
        XCTAssertTrue(Set(corpus.evaluation.map(\.term)).isDisjoint(with: corpus.tuning.map(\.term)))
        let episodes = Set(corpus.episodes.map(\.id))
        for request in requests {
            XCTAssertNotNil(corpus.filters[request.scope], request.id)
            XCTAssertFalse(request.grades.isEmpty, request.id)
            XCTAssertTrue(request.grades.allSatisfy { episodes.contains($0.key) && (1...2).contains($0.value) }, request.id)
        }
        for (name, scope) in corpus.filters {
            var state = library
            state.rate = scope.rate
            for mode in SearchRepository.Ranking.allCases {
                let hits = try await search.ranked(scope.query(""), mode: mode, library: state,
                                                   downloads: downloads, limit: episodes.count + 1)
                XCTAssertEqual(hits.map(\.id).sorted(), scope.eligible.sorted(), "\(name) \(mode)")
            }
        }
    }

    @MainActor
    func testPaymentNetworksAndNegativeSupport() async throws {
        let (corpus, search, library, downloads) = try await searchBenchmark()
        let showResults = try await search.search("Acquired")
        XCTAssertEqual(showResults.shows.first?.id, show)
        let all = try await search.search("payment networks")
        XCTAssertTrue(all.episodes.contains { $0.id == "wires" })
        let local = try XCTUnwrap(corpus.filters["local"])
        let shared = try XCTUnwrap(corpus.filters["shared"])
        for mode in SearchRepository.Ranking.allCases {
            let playable = try await search.ranked(local.query("payment networks"), mode: mode,
                                                   library: library, downloads: downloads)
            XCTAssertEqual(playable.map(\.id).sorted(), ["chip", "gate"])
            let missing = try await search.ranked(local.query("Mint"), mode: mode,
                                                 library: library, downloads: downloads)
            XCTAssertTrue(missing.isEmpty)
            let endorsed = try await search.ranked(shared.query("payment networks"), mode: mode,
                                                  library: library, downloads: downloads)
            XCTAssertEqual(endorsed.map(\.id), ["chip"])
            let negative = try await search.ranked(shared.query("Toll Gates"), mode: mode,
                                                  library: library, downloads: downloads)
            XCTAssertTrue(negative.isEmpty)
        }
    }

    @MainActor
    private func baseline() async throws -> Data {
        struct Report: Encodable {
            let version, sha256: String
            let heldOut, tuning: Int
            var modes: [String: SearchBenchmark.Ranking] = [:]
        }
        let (corpus, search, library, downloads) = try await searchBenchmark()
        var report = Report(version: corpus.version, sha256: SearchBenchmark.digest,
                            heldOut: corpus.evaluation.count, tuning: corpus.tuning.count)
        for mode in SearchRepository.Ranking.allCases {
            let name = String(describing: mode)
            let ranking = try await corpus.evaluate(corpus.evaluation, mode: name, library: library) { query, state in
                try await search.ranked(query, mode: mode, library: state, downloads: downloads, limit: 10).map(\.id)
            }
            XCTAssertEqual(ranking.aggregate.noEligibleAnswer, 5)
            XCTAssertEqual(ranking.results.first { $0.id == "F09" }?.orderedIDs, ["e-partial", "f-partial"])
            report.modes[name] = ranking
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(report)
    }

    @MainActor
    func testReproducibleOfflineBaseline() async throws {
        let first = try await baseline()
        let attachment = XCTAttachment(data: first, uniformTypeIdentifier: "public.json")
        attachment.name = "search-baseline"
        attachment.lifetime = .keepAlways
        add(attachment)
        let second = try await baseline()
        XCTAssertEqual(first, second, "Fresh offline stores must agree on order, metrics and corpus version")
    }
}
#endif
