#if DEBUG
import XCTest
@testable import RelatedPodcasts

final class SimilarEpisodeTests: EpisodeFixtureTests {
    @MainActor
    func testOriginExcludedBeforeWindowAndTopicOverridesAreExplained() async throws {
        let data = try catalog()
        let (store, downloads) = try await openDownloads(offlineServices(), catalog: data)
        let other = try XCTUnwrap(JSONDecoder().decode([Podcast].self, from: data).last)
        let repository = EpisodeRepository(store: store)
        let search = SearchRepository(store: store)
        try await repository.importSeed(seed([episode("a"), episode("b")]))
        var tagged = episode("c", showID: other.id)
        tagged.publisherTags = ["Science", "Business"]
        _ = try await repository.publish([tagged, episode("d", showID: other.id)], for: other, status: FeedStatus(checked: .now))
        try await search.prepare()

        var query = SearchRepository.Query(seedShowID: show, seedEpisodeID: "a")
        let first = try await search.ranked(query, library: Library(), downloads: downloads, limit: 1)
        XCTAssertEqual(first.map(\.id), ["b"])
        XCTAssertEqual(first.first?.sharedTopic?.origin.topic.label, "Business")
        XCTAssertEqual(first.first?.sharedTopic?.origin.inherited, true)
        XCTAssertEqual(first.first?.sharedTopic?.inherited, true)
        XCTAssertNil(first.first?.recommendationReason)
        let all = try await search.ranked(query, library: Library(), downloads: downloads)
        XCTAssertEqual(all.map(\.id), ["b", "c"])
        query.topicIDs = ["science"]
        let narrowed = try await search.ranked(query, library: Library(), downloads: downloads)
        XCTAssertEqual(narrowed.map(\.id), ["c"])
        XCTAssertEqual(narrowed.first?.sharedTopic?.origin.topic.id, "business")
        XCTAssertEqual(narrowed.first?.sharedTopic?.inherited, false)
        query.requireShared = true
        let empty = try await search.ranked(query, library: Library(), downloads: downloads)
        XCTAssertTrue(empty.isEmpty)
    }

    @MainActor
    func testSharedEndorsementMatchesEpisodeAndPassageOnlyUnderSelectedFilters() async throws {
        let services = offlineServices()
        let (app, ocean) = try await openPassageLibrary(services)
        let search = try XCTUnwrap(app.search)
        let discussion = try XCTUnwrap(app.discussion)
        let ferry = try await app.episodes?.latest(showID: show)
        let origin = try XCTUnwrap(ferry)
        try await app.saveTranscript(ocean, language: "en")
        var query = SearchRepository.Query(term: "harbor", topicIDs: ["arts"], seedShowID: show,
                                           seedEpisodeID: origin.id, unfinished: true, maxMinutes: 1, showID: ocean.showID)
        var library = app.library
        func expectNoMatches() async throws {
            let episodes = try await search.ranked(query, library: library, downloads: app.downloads, limit: 1)
            let passages = try await search.passages(query, library: library, downloads: app.downloads, limit: 1)
            XCTAssertTrue(episodes.isEmpty)
            XCTAssertTrue(passages.isEmpty)
        }
        // The default discussion mentions both shows in one post but only recommends Acquired.
        try await expectNoMatches()
        var approved = try await DiscussionRepository.Seed.bundled(services: services)
        approved.revision += "-shared"
        approved.mentions.removeAll { $0.show == ocean.showID }
        approved.mentions.append(.init(post: 50876509, show: ocean.showID, method: "title", start: 13,
                                        end: 26, stance: "positive", context: nil))
        try await discussion.importSeed(approved)
        let episodes = try await search.ranked(query, library: library, downloads: app.downloads, limit: 1)
        let passages = try await search.passages(query, library: library, downloads: app.downloads, limit: 1)
        XCTAssertEqual(episodes.map(\.id), [ocean.id])
        XCTAssertEqual(passages.map(\.episode.id), [ocean.id])
        XCTAssertEqual(episodes.first?.supporters, [.init(id: 2, seedPosts: [50876509], candidatePosts: [50876509])])
        XCTAssertEqual(passages.first?.parent.supporters, episodes.first?.supporters)
        XCTAssertNil(passages.first?.parent.sharedTopic)

        query.seedShowID = ocean.showID
        try await expectNoMatches()
        query.seedShowID = show
        query.requireShared = true
        query.showID = show
        try await expectNoMatches()
        query.showID = ocean.showID
        query.topicIDs = ["business"]
        try await expectNoMatches()
        query.topicIDs = ["arts"]
        library.records[ocean.id] = ListeningRecord(episode: ocean, finished: true)
        try await expectNoMatches()
        library.records[ocean.id] = ListeningRecord(episode: ocean, duration: 61)
        try await expectNoMatches()
    }

    @MainActor
    func testLateSuccessCannotReplaceNewTermOriginOrConstraints() async throws {
        let ranking = AppModel.RankedSearch()
        let original = SearchRepository.Query(term: "old", seedShowID: show, seedEpisodeID: "a")
        let fresh = SearchRepository.EpisodeHit(episode: episode("new"), snippet: nil)
        let stale = SearchRepository.EpisodeHit(episode: episode("old"), snippet: nil)
        for update in [
            SearchRepository.Query(term: String(repeating: "a", count: 300), seedShowID: show, seedEpisodeID: "a"),
            SearchRepository.Query(term: "old", seedShowID: show, seedEpisodeID: "b"),
            SearchRepository.Query(term: "old", topicIDs: ["arts"], seedShowID: show, seedEpisodeID: "a",
                                   requireShared: true, unfinished: true, maxMinutes: 30, localOnly: true)
        ] {
            var pending: CheckedContinuation<Void, Never>?
            let previous = Task {
                try await ranking.run(original) { _ in
                    await withCheckedContinuation { pending = $0 }
                    XCTAssertTrue(Task.isCancelled)
                    return [stale]
                }
            }
            try await waitUntil { pending != nil }
            let current = try await ranking.run(update) { received in
                var expected = update
                expected.term = update.searchTerm
                XCTAssertEqual(received, expected)
                XCTAssertLessThanOrEqual(received.term.count, 256)
                return [fresh]
            }
            XCTAssertEqual(current.map(\.id), ["new"])
            pending?.resume()
            do {
                _ = try await previous.value
                XCTFail("Canceled search delivered its stale result")
            } catch is CancellationError {}
        }
    }

    func testSemanticEvidenceAloneHasNoRecommendationCount() {
        var hit = SearchRepository.EpisodeHit(episode: episode("a"), snippet: nil)
        hit.semantic = .init(id: "notes-a", kind: "notes", sourceID: "a", score: 1)
        XCTAssertNil(hit.recommendationReason)
        hit.supporters = [.init(id: 1, seedPosts: [12, 13], candidatePosts: [14])]
        XCTAssertEqual(hit.recommendationReason, "1 person recommended both shows")
    }

    @MainActor
    func testFileRemovedBetweenResultAndPlayCannotOpenStreamEvenOnline() async throws {
        let services = offlineServices()
        let app = AppModel(services: services)
        await app.load()
        let latest = try await app.episodes?.latest(showID: show)
        let item = try XCTUnwrap(latest)
        app.download(item)
        await app.downloads.waitForIdle()
        try FileManager.default.removeItem(at: XCTUnwrap(app.downloads.localURL(for: item)))
        XCTAssertTrue(app.policy.allowsNetwork)
        app.toggle(item, localOnly: true)
        XCTAssertNotNil(app.playbackError)
        app.retryPlayback()
        XCTAssertNotNil(app.playbackError)
        XCTAssertNil(app.player.startingID)
        XCTAssertNil(app.player.episode)
        XCTAssertNil(services.fixtures?.dispatched[.playerItem])
        await app.downloads.waitForIdle()
        XCTAssertFalse(app.verifiedEpisodes.contains(item))
    }
}
#endif
