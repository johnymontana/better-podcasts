#if DEBUG
import XCTest
@testable import RelatedPodcasts

final class SearchEligibilityTests: EpisodeFixtureTests {
    // Synthetic corpus v1. Keep IDs, evidence, timing and expected sets
    // independent of production rankings when extending the judged suite.
    private let history = "173001861"
    private let critic = "394775318"

    @MainActor
    private func corpus() async throws -> (SearchRepository, Library, Downloads) {
        let services = offlineServices()
        let pair = try JSONDecoder().decode([Podcast].self, from: catalog("FixturePairCatalog"))
        let extra = try JSONDecoder().decode([Podcast].self, from: catalog()).filter { $0.id == critic }
        let (store, downloads) = try await openDownloads(services, catalog: JSONEncoder().encode(pair + extra))
        let search = SearchRepository(store: store)
        let pairServices = AppServices(environment: ["BP_TEST_MODE": "fixtures", "BP_TEST_DISCUSSION": "retracted"])
        var review = try await DiscussionRepository.Seed.bundled(services: pairServices)
        review.mentions.append(.init(post: 11, show: critic, method: "title", start: 0, end: 10,
                                     stance: "critical", context: "I would skip this."))
        try await DiscussionRepository(store: store).importSeed(review)
        let episodes = ["a-stale", "b-finished", "c-critic", "d-unknown", "e-partial", "f-partial", "g-long"].map { id in
            Episode(id: id, showID: id == "c-critic" ? critic : history,
                    title: id.hasPrefix("e") || id.hasPrefix("f") ? "The crossing" : "Ferry",
                    summary: "Stories about the ferry", audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                    published: nil, duration: id == "d-unknown" ? 0 : 180)
        }
        try await EpisodeRepository(store: store).importSeed(seed(episodes))
        try await search.prepare()
        downloads.setTransfersAllowed(true)
        for episode in episodes { downloads.start(episode) }
        await downloads.waitForIdle()
        let (_, state) = try await store.load(catalog: JSONEncoder().encode(pair + extra))
        var library = state
        library.records["b-finished"]?.finished = true
        library.records["e-partial"]?.position = 60
        library.records["f-partial"]?.position = 60
        try await store.save(library, replacing: state)
        XCTAssertEqual(library.records.values.filter(\.downloaded).count, episodes.count)
        try FileManager.default.removeItem(at: XCTUnwrap(downloads.localURL(for: episodes[0])))
        return (search, library, downloads)
    }

    @MainActor
    func testEligibilityAndSamePostEvidenceInEveryMode() async throws {
        let (search, state, downloads) = try await corpus()
        var library = state
        var query = SearchRepository.Query(term: "ferry", topicIDs: ["history", "arts"], seedShowID: show,
                                           requireShared: true, unfinished: true, maxMinutes: 1, localOnly: true)
        for mode in SearchRepository.Ranking.allCases {
            library.rate = 1
            let tooLong = try await search.ranked(query, mode: mode, library: library, downloads: downloads)
            XCTAssertTrue(tooLong.isEmpty)
            library.rate = 2
            let hits = try await search.ranked(query, mode: mode, library: library, downloads: downloads)
            XCTAssertEqual(hits.map(\.id), ["e-partial", "f-partial"])
            XCTAssertEqual(hits.first?.snippet, "Stories about the ferry")
            XCTAssertEqual(hits.first?.supporters, [.init(id: 2, seedPosts: [50876509], candidatePosts: [50876509])])
            let one = try await search.ranked(query, mode: mode, library: library, downloads: downloads, limit: 1)
            XCTAssertEqual(one.first?.id, "e-partial")
        }
        query.topicIDs = ["arts"]
        let excluded = try await search.ranked(query, library: library, downloads: downloads)
        XCTAssertTrue(excluded.isEmpty)
    }

    @MainActor
    func testStaleFirstFileRefillsAndUnknownDurationRequiresNoCap() async throws {
        let (search, library, downloads) = try await corpus()
        var query = SearchRepository.Query(seedShowID: show, requireShared: true, unfinished: true, localOnly: true)
        for mode in SearchRepository.Ranking.allCases {
            let result = try await search.ranked(query, mode: mode, library: library, downloads: downloads, limit: 1)
            XCTAssertEqual(result.map(\.id), ["d-unknown"])
        }
        query.maxMinutes = 3
        let known = try await search.ranked(query, library: library, downloads: downloads)
        XCTAssertEqual(known.map(\.id), ["e-partial", "f-partial", "g-long"])
        query.localOnly = false
        let all = try await search.ranked(query, library: library, downloads: downloads)
        XCTAssertEqual(all.map(\.id), ["a-stale", "e-partial", "f-partial", "g-long"])
        query.requireShared = false
        query.topicIDs = ["arts"]
        let criticOnly = try await search.ranked(query, library: library, downloads: downloads)
        XCTAssertEqual(criticOnly.map(\.id), ["c-critic"])
        XCTAssertEqual(criticOnly.first?.supporters, [])
    }

    @MainActor
    func testKeywordAndGraphOrderingKeepTheSameHardConstraints() async throws {
        let (search, library, downloads) = try await corpus()
        let query = SearchRepository.Query(term: "ferry", seedShowID: show, unfinished: true, localOnly: true)
        for mode in SearchRepository.Ranking.allCases {
            let hits = try await search.ranked(query, mode: mode, library: library, downloads: downloads)
            let expected = switch mode {
            case .keyword: ["c-critic", "d-unknown", "g-long", "e-partial", "f-partial"]
            case .graph: ["d-unknown", "e-partial", "f-partial", "g-long", "c-critic"]
            case .combined: ["d-unknown", "g-long", "e-partial", "f-partial", "c-critic"]
            }
            XCTAssertEqual(hits.map(\.id), expected)
        }
    }
}
#endif
