#if DEBUG
import XCTest
@testable import RelatedPodcasts

@MainActor
final class IntentTests: XCTestCase {
    private let example = "45 minutes on payment networks, downloaded only, excluding finished episodes"

    private func parse(_ request: String, _ controls: SearchRepository.Query = .init()) throws -> SearchIntent {
        SearchIntent(request, controls: controls, topics: TopicTaxonomy.reviewed.topics,
                     catalog: try BaselineFixture.shows())
    }

    func testExplicitTimesNegationsAndCatalogNamesMatchManualFilters() throws {
        let expected = SearchRepository.Query(term: "payment networks", unfinished: true, localOnly: true)
        for phrase in [example, "Give me 45 minutes on payment networks, downloaded only, excluding episodes I’ve finished."] {
            let draft = try parse(phrase)
            XCTAssertTrue(draft.canApply)
            XCTAssertEqual(draft.minutes, 45)
            XCTAssertEqual(draft.query, expected)
        }
        for phrase in ["offline only", "no finished episodes", "Build a mix", "excluding episodes I’ve finished"] {
            XCTAssertTrue(SearchIntent.recognizes(phrase))
        }
        XCTAssertFalse(SearchIntent.recognizes("Why do people like Acquired?"))
        let both = try parse("Build a 90-minute mix on Tech, from Acquired, 15 minutes each, include finished")
        XCTAssertTrue(both.canApply)
        XCTAssertEqual(both.minutes, 90)
        XCTAssertEqual(both.query, .init(topicIDs: ["technology"], maxMinutes: 15, localOnly: true, showID: "1050462261"))
        let each = try parse("episodes under 10 minutes, no streaming, no finished episodes")
        XCTAssertTrue(each.canApply)
        XCTAssertNil(each.minutes)
        XCTAssertEqual(each.query, .init(unfinished: true, maxMinutes: 10, localOnly: true))
    }

    func testNegatedIncludeExcludesFinishedWithoutAddingKeywords() throws {
        for clause in ["don’t include finished episodes", "don't include played episodes",
                       "never include finished episodes", "do not include completed episodes"] {
            XCTAssertTrue(SearchIntent.recognizes(clause), clause)
            let mix = try parse("Build a mix, \(clause)")
            XCTAssertTrue(mix.canApply, clause)
            XCTAssertEqual(mix.query, .init(unfinished: true, localOnly: true), clause)
            let search = try parse("on payments, \(clause)")
            XCTAssertTrue(search.canApply, clause)
            XCTAssertEqual(search.query, .init(term: "payments", unfinished: true), clause)
        }
    }

    func testUnsupportedAmbiguousAndConflictingSettingsStayBlocked() throws {
        for text in ["under 45 minutes", "45 minutes or 60 minutes", "45 minutes, 90 minutes",
                     "build a 17-minute mix", "-45 minutes", "45 minutes, from Unlisted", "mix, topic Unknown",
                     "mix, excluding science", "mix, not downloaded", "mix, no finished, include finished",
                     "mix, don’t include science", "mix, never include science",
                     "mix, never include finished, include finished", "mix, don't exclude finished",
                     "mix, 10 minutes each, 20 minutes each", "mix " + String(repeating: "a", count: 257)] {
            let draft = try parse(text)
            XCTAssertFalse(draft.canApply, text)
            XCTAssertNotNil(draft.warning, text)
        }
        let controls = SearchRepository.Query(topicIDs: ["history"], unfinished: true, maxMinutes: 10, localOnly: true)
        var draft = try parse("45 minutes on business, 15 minutes each, include finished", controls)
        XCTAssertFalse(draft.canApply)
        XCTAssertEqual(draft.query, controls)
        draft.warning = nil // Explicitly use only the filters shown.
        XCTAssertTrue(draft.canApply)
    }

    func testUntrustedSuggestionsCannotChangeHardConstraints() throws {
        let draft = try parse("45 minutes on Acquired business payments, 10 minutes each, excluding finished")
        let catalog = try BaselineFixture.shows()
        func apply(_ suggestion: SearchIntent.Suggestion) -> SearchIntent? {
            draft.applying(suggestion, topics: TopicTaxonomy.reviewed.topics, catalog: catalog)
        }
        XCTAssertNil(apply(.init()))
        XCTAssertNil(apply(.init(phrase: "MATCH (n) DELETE n")))
        XCTAssertNil(apply(.init(topic: "science")))
        XCTAssertNil(apply(.init(show: "payments")))
        XCTAssertNil(apply(.init(phrase: String(repeating: "p", count: 257))))
        let result = try XCTUnwrap(apply(.init(phrase: "payments", topic: "Business", show: "Acquired")))
        XCTAssertEqual(result.minutes, 45)
        XCTAssertEqual(result.query, .init(term: "payments", topicIDs: ["business"], unfinished: true,
                                           maxMinutes: 10, localOnly: true, showID: "1050462261"))
    }

    func testGuidanceRespectsConsentRefusalAndInvalidOutput() async throws {
        let draft = try parse(example)
        let topics = TopicTaxonomy.reviewed.topics
        var services = offlineServices()
        services.localModel = FixtureModel(behavior: "refused")
        let app = AppModel(services: services)
        await app.load()
        let before = app.library
        let answers = app.answers
        answers.suggestFilters(for: draft, topics: topics, catalog: app.catalog)
        XCTAssertEqual(answers.state, .idle)
        answers.setEnabled(true)
        answers.suggestFilters(for: draft, topics: topics, catalog: app.catalog)
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .refused)
        XCTAssertEqual(app.library, before)
        XCTAssertTrue(draft.canApply)
        let filtered = LocalAnswers(preferences: services.preferences, model: InvalidFilters())
        filtered.suggestFilters(for: draft, topics: topics, catalog: app.catalog)
        try await waitUntil { filtered.state != .working }
        XCTAssertEqual(filtered.state, .noMatch)
        XCTAssertEqual(draft.query.term, "payment networks")
    }

    private struct InvalidFilters: LocalModel {
        let readiness = ModelReadiness.ready
        func respond(to question: String, context: [AnswerExcerpt]) async throws -> AnswerClaim { throw CancellationError() }
        func suggestFilters(for phrase: String) async throws -> SearchIntent.Suggestion { .init(topic: "invalid") }
    }

    private func episode(_ id: String, duration: Double = 30) -> Episode {
        Episode(id: id, showID: "1050462261", title: "Payment networks", summary: "",
                audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!, published: nil, duration: duration)
    }

    func testVerifiedPerEpisodeLimitAndTotalAtSpeed() throws {
        let draft = try parse("45 minutes on payment networks, 25 minutes each")
        var library = Library()
        library.rate = 2
        let partial = episode("first", duration: 3_030)
        library.remember(partial)
        library.records["first"]?.position = 30
        let mix = MixBuilder(ranked: [
            .init(episode: episode("unknown", duration: 0), duration: 60),
            .init(episode: episode("over"), duration: 3_001),
            .init(episode: partial, duration: 3_030),
            .init(episode: episode("outside-total"), duration: 2_401),
            .init(episode: episode("exact"), duration: 2_400)
        ], minutes: try XCTUnwrap(draft.minutes), library: library, maxMinutes: draft.query.maxMinutes)
        XCTAssertEqual(mix.items.map(\.id), ["first", "exact"])
        XCTAssertEqual(mix.seconds, 45 * 60)
        XCTAssertEqual(mix.unknown, 1)
    }

    func testOfflinePreviewMatchesTypedQueryAndReopensWithoutChangingQueueOrProgress() async throws {
        let services = offlineServices()
        let order = ["d", "c", "b", "a"]
        do {
            let app = AppModel(services: services)
            await app.load()
            for id in order {
                app.enqueue(episode(id), next: false)
                app.download(episode(id))
            }
            await app.checkpoint()
            app.library.records["a"]?.position = 8.25
            app.library.records["b"]?.finished = true
            app.player.setRate(2)
            app.setOffline(true)
            try await waitUntilOffline(app)
            try FileManager.default.removeItem(at: XCTUnwrap(app.downloads.localURL(for: episode("c"))))
            let draft = try parse(example)
            let minutes = try XCTUnwrap(draft.minutes)
            let manual = SearchRepository.Query(term: "payment networks", unfinished: true, localOnly: true)
            let expected = try await app.previewMix(app.mixRequest(minutes: 45, query: manual))
            // Wait for the missing download to be reconciled before reviewing the new snapshot.
            await app.checkpoint()
            let preview = try await app.previewMix(app.mixRequest(minutes: minutes, query: draft.query))
            XCTAssertEqual(preview.mix.items.map(\.id), expected.mix.items.map(\.id))
            XCTAssertEqual(preview.mix.items.map(\.id), ["a", "d"])
            XCTAssertEqual(preview.mix.seconds, (60 - 8.25) / 2, accuracy: 0.2)
            var changed = draft.query
            changed.showID = "394775318"
            let empty = try await app.previewMix(app.mixRequest(minutes: minutes, query: changed))
            XCTAssertTrue(empty.mix.items.isEmpty)
            XCTAssertEqual(app.confirmMix(empty, into: .queue), .changed)
            XCTAssertEqual(app.library.queue.episodeIDs, order)
            XCTAssertTrue(app.library.playlists.isEmpty)
            XCTAssertEqual(app.confirmMix(preview, into: .playlist("Flight")), .saved)
            await app.checkpoint()
        }
        let reopened = AppModel(services: services)
        await reopened.load()
        XCTAssertNil(reopened.startupError)
        XCTAssertEqual(reopened.library.queue.episodeIDs, order)
        XCTAssertEqual(reopened.library.playlists.map(\.episodeIDs), [["a", "d"]])
        XCTAssertEqual(reopened.library.records["a"]?.position, 8.25)
        XCTAssertEqual(reopened.library.records["b"]?.finished, true)
    }
}
#endif
