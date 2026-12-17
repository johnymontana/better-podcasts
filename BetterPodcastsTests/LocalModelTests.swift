#if DEBUG
import XCTest
@testable import RelatedPodcasts

@MainActor
final class LocalModelTests: XCTestCase {
    private let source = AnswerSource(origin: .post(.init(id: 7, show: "one", revision: "1", author: 1,
                                                           parent: nil, stance: "neutral", contextHash: "fixture")),
                                      text: "Local source.")

    @MainActor final class Probe: LocalModel {
        var current = ModelReadiness.ready
        var checks = 0
        var calls = 0
        var summaryVersion = SummaryCache.Version(variant: "probe")
        var filterCalls = 0
        var filters: @MainActor (String) async throws -> SearchIntent.Suggestion = { .init(phrase: $0) }
        var generate: @MainActor ([AnswerExcerpt]) async throws -> AnswerClaim = { context in
            AnswerClaim(key: context[0].key, quote: context[0].text, claim: context[0].text)
        }

        var readiness: ModelReadiness {
            checks += 1
            return current
        }

        func suggestFilters(for phrase: String) async throws -> SearchIntent.Suggestion {
            filterCalls += 1
            return try await filters(phrase)
        }

        func respond(to question: String, context: [AnswerExcerpt]) async throws -> AnswerClaim {
            calls += 1
            return try await generate(context)
        }
    }

    func testOptOutNeverTouchesAdapterAndSuppressesExistingResults() async throws {
        let services = offlineServices()
        let probe = Probe()
        let answers = LocalAnswers(preferences: services.preferences, model: probe)
        answers.refresh()
        answers.ask(.search("Question"), sources: [source]) { _ in true }
        XCTAssertFalse(answers.enabled)
        XCTAssertNil(answers.readiness)
        XCTAssertEqual(probe.checks, 0)
        XCTAssertEqual(probe.calls, 0)

        answers.setEnabled(true)
        XCTAssertTrue(LocalAnswers(preferences: services.preferences, model: probe).enabled)
        XCTAssertEqual(probe.calls, 0)
        answers.ask(.search("Question"), sources: [source]) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .excerpt(source))
        answers.setEnabled(false)
        let checks = probe.checks
        answers.refresh()
        answers.ask(.search("Question"), sources: [source]) { _ in true }
        XCTAssertEqual(answers.state, .idle)
        XCTAssertEqual(probe.checks, checks)
        XCTAssertEqual(probe.calls, 1)
        answers.setEnabled(true)
        XCTAssertEqual(answers.state, .idle)
    }

    func testReadinessChangesOnReturnAndBeforeEveryRequest() {
        let probe = Probe()
        let answers = LocalAnswers(preferences: offlineServices().preferences, model: probe)
        answers.setEnabled(true)
        for unavailable in [ModelReadiness.requiresUpdate, .ineligible, .intelligenceOff,
                            .modelNotReady, .unsupportedLocale, .unavailable] {
            XCTAssertEqual(answers.readiness, .ready)
            probe.current = unavailable
            answers.ask(.search("Question"), sources: [source]) { _ in true }
            XCTAssertEqual(answers.readiness, unavailable)
            XCTAssertEqual(answers.state, .idle)
            XCTAssertTrue(answers.enabled)
            probe.current = .ready
            answers.refresh()
        }
        XCTAssertEqual(probe.calls, 0)
    }

    func testOptOutDuringLateResponseAndRelaunch() async throws {
        let services = offlineServices()
        let probe = Probe()
        var release: CheckedContinuation<Void, Never>?
        var wasCanceled = false
        probe.generate = { context in
            await withCheckedContinuation { release = $0 }
            wasCanceled = Task.isCancelled
            return AnswerClaim(key: context[0].key, quote: context[0].text, claim: context[0].text)
        }
        let answers = LocalAnswers(preferences: services.preferences, model: probe)
        answers.setEnabled(true)
        answers.ask(.search("Question"), sources: [source]) { _ in true }
        try await waitUntil { release != nil }
        answers.setEnabled(false)
        answers.refresh()
        let after = Probe()
        let restored = LocalAnswers(preferences: services.preferences, model: after)
        XCTAssertFalse(restored.enabled)
        XCTAssertEqual(restored.state, .idle)
        XCTAssertEqual(after.checks, 0)
        XCTAssertEqual(after.calls, 0)

        // Consent may have been granted again before a canceled operation returns.
        answers.setEnabled(true)
        release?.resume()
        try await waitUntil { wasCanceled }
        XCTAssertEqual(answers.state, .idle)
        XCTAssertEqual(probe.calls, 1)
    }

    func testOfflineFallbacksKeepResultsAndPlaylistActions() async throws {
        var services = offlineServices()
        services.policy.setOffline(true)
        let probe = Probe()
        services.localModel = probe
        let app = AppModel(services: services)
        await app.load()
        XCTAssertEqual(app.policy.state, .offline)
        let repository = try XCTUnwrap(app.search)
        let show = try XCTUnwrap(app.shows["1050462261"])
        let sources = try await app.answerSources(page: .init(shows: [show]), passages: [], term: show.title)
        let context = try XCTUnwrap(sources.first?.text)
        let answers = app.answers
        answers.setEnabled(true)
        let first = try await repository.search("ferry")
        XCTAssertFalse(first.comments.isEmpty)
        XCTAssertEqual(probe.calls, 0)

        for status in [ModelReadiness.requiresUpdate, .ineligible, .intelligenceOff,
                       .modelNotReady, .unsupportedLocale, .unavailable] {
            probe.current = status
            answers.refresh()
            let result = try await repository.search("ferry")
            XCTAssertEqual(result.comments.first?.post, first.comments.first?.post)
            XCTAssertEqual(answers.readiness, status)
        }
        probe.current = .ready
        probe.generate = { _ in throw ModelFailure.refused }
        answers.ask(.search("Question"), sources: sources) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .refused)
        probe.generate = { _ in throw CancellationError() }
        answers.ask(.search("Question"), sources: sources) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .interrupted)
        probe.generate = { _ in throw ModelFailure.unavailable(.modelNotReady) }
        answers.ask(.search("Question"), sources: sources) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.readiness, .modelNotReady)
        probe.generate = { _ in .init(key: "", quote: "", claim: "Invented text.") }
        answers.ask(.search("Question"), sources: sources) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .noMatch)
        XCTAssertEqual(probe.calls, 4)

        let latest = try await app.discussion?.source(show: show)
        XCTAssertEqual(latest?.context, context)
        XCTAssertTrue(app.library.playlists.isEmpty)
        app.createPlaylist("Trip")
        XCTAssertEqual(app.library.playlists.first?.name, "Trip")
        await app.checkpoint()
        let fixtures = try XCTUnwrap(services.fixtures)
        XCTAssertEqual(fixtures.dispatched, [:])
        XCTAssertEqual(fixtures.blocked, [:])
    }
}
#endif
