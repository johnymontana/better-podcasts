#if DEBUG
import Relate
import XCTest
@testable import BetterPodcasts

@MainActor
final class GenerationBudgetTests: XCTestCase {
    private let probe = LocalModelTests.Probe()

    private func show(_ id: String = "1") -> Podcast {
        let link = URL(string: "https://fixtures.invalid/")!
        return Podcast(id: id, title: "Show \(id)", author: "", artwork: link, feed: link, category: "", commentID: 1)
    }

    private func post(_ id: Int, show: String = "1", revision: String = "a", text: String = "Local excerpt.") -> AnswerSource {
        .init(origin: .post(.init(id: id, show: show, revision: revision, author: 1, parent: nil, stance: "positive",
                             contextHash: Data(text.utf8).sha256Hex)),
              text: text)
    }

    private func ask(_ answers: LocalAnswers, _ sources: [AnswerSource], show: Podcast,
                     valid: Bool = true) async throws {
        var checked: [AnswerSource] = []
        answers.ask(.recommendation(show), sources: sources, cacheSummary: true) {
            checked.append($0)
            return valid
        }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, valid ? .excerpt(sources[0]) : .noMatch)
        XCTAssertEqual(checked, valid ? sources : [sources[0]])
    }

    func testReopenRevalidateAndInvalidateEveryRevision() async throws {
        let services = offlineServices()
        let cache = SummaryCache(services: services)
        let answers = LocalAnswers(preferences: services.preferences, model: probe, summaries: cache)
        answers.setEnabled(true)
        let original = [post(1), post(2)]
        try await ask(answers, original, show: show())
        let file = cache.file
        let folder = try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(folder.isExcludedFromBackup, true)
        let restored = LocalAnswers(preferences: services.preferences, model: probe, summaries: SummaryCache(services: services))
        try await ask(restored, original, show: show())
        XCTAssertEqual(probe.calls, 1)

        let edited = [post(1), post(2, text: "Different evidence.")]
        try await ask(restored, edited, show: show())
        XCTAssertEqual(probe.calls, 2)
        let revised = [post(1, revision: "b"), post(2, revision: "b")]
        try await ask(restored, revised, show: show())
        try await ask(restored, [post(1, revision: "b"), post(3, revision: "b")], show: show())
        XCTAssertEqual(probe.calls, 4)
        try await ask(restored, original, show: show())
        for field in [\SummaryCache.Version.variant, \.locale, \.prompt, \.os] {
            probe.summaryVersion[keyPath: field] += "-next"
            let before = probe.calls
            try await ask(restored, original, show: show())
            try await ask(restored, original, show: show())
            XCTAssertEqual(probe.calls, before + 1)
        }
        try await ask(restored, original, show: show(), valid: false)
        XCTAssertEqual(probe.calls, 9)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try await ask(restored, original, show: show())
        await cache.reconcile(revision: "withdrawn", shows: ["1"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testEvictionByBytesAndPressure() async throws {
        let services = offlineServices()
        let cache = SummaryCache(services: services, limit: 200)
        let answers = LocalAnswers(preferences: services.preferences, model: probe, summaries: cache)
        answers.setEnabled(true)
        for id in ["1", "2", "2", "1"] {
            try await ask(answers, [post(1, show: id)], show: show(id))
            XCTAssertLessThanOrEqual(try Data(contentsOf: cache.file).count, 200)
        }
        XCTAssertEqual(probe.calls, 3)
        let full = SummaryCache(services: services, capacity: { 0 })
        let constrained = LocalAnswers(preferences: services.preferences, model: probe, summaries: full)
        try await ask(constrained, [post(1)], show: show())
        XCTAssertEqual(probe.calls, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.file.path))
    }

    func testClearPreservesAudioPositionAndPlaylists() async throws {
        var services = offlineServices()
        services.localModel = probe
        let app = AppModel(services: services)
        await app.load()
        let seed = try await EpisodeRepository.Seed.bundled(services: services)
        let episode = try XCTUnwrap(seed?.episodes.first)
        app.download(episode)
        await app.downloads.waitForIdle()
        app.createPlaylist("Trip", episode: episode)
        app.enqueue(episode, next: false)
        app.library.records[episode.id]?.position = 13
        await app.checkpoint()
        let before = app.library
        let audio = try XCTUnwrap(app.downloads.verifiedMedia(for: episode)?.revision)
        let show = try XCTUnwrap(app.shows["1050462261"])
        let sources = try await app.answerSources(page: .init(shows: [show]), passages: [], term: show.title)
        XCTAssertFalse(sources.isEmpty)
        app.answers.setEnabled(true)
        let file = SummaryCache(services: services).file
        for _ in 0..<2 {
            app.answers.ask(.recommendation(show), sources: sources, cacheSummary: true) {
                await app.isCurrent($0, query: .init())
            }
            try await waitUntil { app.answers.state != .working }
            XCTAssertEqual(app.answers.state, .excerpt(try XCTUnwrap(sources.first)))
        }
        XCTAssertEqual(probe.calls, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        await app.answers.clearSummaries()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(app.answers.state, .idle)
        XCTAssertEqual(app.library, before)
        XCTAssertEqual(app.downloads.verifiedMedia(for: episode)?.revision, audio)

        // Even an edit that leaves the quoted span intact must invalidate the selection.
        let repository = try XCTUnwrap(app.discussion)
        let first = try XCTUnwrap(sources.first)
        let postID = try XCTUnwrap(first.post?.id)
        let replaced = first.text + " I have since changed my mind."
        try await repository.store.db.write("""
            MATCH (n:Post {id: \(postID)})-[m:MENTIONS]->(p:Podcast {id: \(show.id)})
            SET m.context = \(replaced)
            """)
        let valid = await app.isCurrent(first, query: .init())
        XCTAssertFalse(valid)
    }

    func testNoPrivateQuestionsIntentOrInvalidSelectionCached() async throws {
        let services = offlineServices()
        let cache = SummaryCache(services: services)
        let answers = LocalAnswers(preferences: services.preferences, model: probe, summaries: cache)
        answers.setEnabled(true)
        let sources = [post(1)]
        let draft = SearchIntent("45 minutes on ferry trips", controls: .init(), topics: [], catalog: [])
        XCTAssertEqual(draft.minutes, 45)
        for _ in 0..<2 {
            let privateQuestion = AnswerQuestion("A private question", catalog: [show()])
            answers.ask(privateQuestion, sources: sources, cacheSummary: true) { _ in true }
            try await waitUntil { answers.state != .working }
            XCTAssertEqual(answers.state, .excerpt(sources[0]))
            answers.suggestFilters(for: draft, topics: [], catalog: [])
            try await waitUntil { answers.state != .working }
            XCTAssertEqual(answers.state, .filters(draft))
        }
        XCTAssertEqual(probe.calls, 2)
        XCTAssertEqual(probe.filterCalls, 2)
        probe.generate = { _ in AnswerClaim(key: "unknown", quote: "Fake", claim: "Fake") }
        answers.ask(.recommendation(show()), sources: sources, cacheSummary: true) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .noMatch)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.file.path))

        probe.generate = { input in
            .init(key: input[0].key, quote: input[0].text, claim: input[0].text)
        }
        try await ask(answers, sources, show: show())
        let index = try String(contentsOf: cache.file, encoding: .utf8)
        for secret in ["Local excerpt.", "Why do people", "Show 1", "A private question", "ferry trips"] {
            XCTAssertFalse(index.contains(secret))
        }
    }

    func testBudgetAndSingleSmallerRetry() async throws {
        try GenerationBudget.check(input: 680, context: 1024, output: 280)
        XCTAssertThrowsError(try GenerationBudget.check(input: 681, context: 1024, output: 280))
        XCTAssertThrowsError(try GenerationBudget.check(input: 811, context: 1024, output: 150))
        try GenerationBudget.checkLegacy(prompt: String(repeating: "a", count: 2728), output: 280)
        XCTAssertThrowsError(try GenerationBudget.checkLegacy(prompt: String(repeating: "é", count: 1365), output: 280))
        let answers = LocalAnswers(preferences: offlineServices().preferences, model: probe)
        answers.setEnabled(true)
        var sizes: [Int] = []
        probe.generate = { input in
            sizes.append(input.count)
            if sizes.count == 2 { return .init(key: input[0].key, quote: input[0].text, claim: input[0].text) }
            throw ModelFailure.contextOverflow
        }
        let sources = (1...9).map { post($0) }
        answers.ask(.search("Question"), sources: sources) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .excerpt(sources[0]))
        answers.ask(.search("Question"), sources: sources) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .interrupted)
        XCTAssertEqual(sizes, [8, 4, 8, 4])
        answers.ask(.search("Question"), sources: [post(10, text: String(repeating: "a", count: 257))]) { _ in true }
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .noMatch)
        answers.ask(.search(String(repeating: "a", count: 257)), sources: sources) { _ in true }
        XCTAssertEqual(answers.state, .idle)
        XCTAssertEqual(probe.calls, 4)
        probe.filters = { _ in throw ModelFailure.contextOverflow }
        let draft = SearchIntent("ferry", controls: .init(), topics: [], catalog: [])
        answers.suggestFilters(for: draft, topics: [], catalog: [])
        try await waitUntil { answers.state != .working }
        XCTAssertEqual(answers.state, .interrupted)
        XCTAssertEqual(probe.filterCalls, 1)
    }

    func testDeadlineMemoryWarningOptOutClearAndLateCompletion() async throws {
        let services = offlineServices()
        let cache = SummaryCache(services: services)
        let clock = PlayerControlTests.Clock(expected: .seconds(15))
        let answers = LocalAnswers(preferences: services.preferences, model: probe, summaries: cache, sleep: clock.sleep)
        let draft = SearchIntent("ferry", controls: .init(), topics: [], catalog: [])
        enum Stop: CaseIterable { case timeout, warning, cancel, optOut, clear, superseded }
        for filters in [false, true] {
            for stop in Stop.allCases {
                answers.setEnabled(true)
                var release: CheckedContinuation<Void, Never>?
                var canceled = false
                probe.generate = { input in
                    await withCheckedContinuation { release = $0 }
                    canceled = Task.isCancelled
                    return .init(key: input[0].key, quote: input[0].text, claim: input[0].text)
                }
                probe.filters = { phrase in
                    await withCheckedContinuation { release = $0 }
                    canceled = Task.isCancelled
                    return .init(phrase: phrase)
                }
                if filters {
                    answers.suggestFilters(for: draft, topics: [], catalog: [])
                } else {
                    answers.ask(.recommendation(show()), sources: [post(1)], cacheSummary: true) { _ in true }
                }
                let timer = try await clock.nextAlarm()
                try await waitUntil { release != nil }
                var expected = LocalAnswers.State.idle
                switch stop {
                case .timeout:
                    timer.resume()
                    try await waitUntil { answers.state == .interrupted }
                    expected = .interrupted
                case .warning: answers.interrupt(); expected = .interrupted
                case .cancel: answers.cancel()
                case .optOut: answers.setEnabled(false); answers.setEnabled(true)
                case .clear: await answers.clearSummaries()
                case .superseded:
                    probe.generate = { input in .init(key: input[0].key, quote: input[0].text, claim: input[0].text) }
                    answers.ask(.search("New request"), sources: [post(2)]) { _ in true }
                    let next = try await clock.nextAlarm()
                    try await waitUntil { answers.state != .working }
                    next.resume()
                    expected = .excerpt(post(2))
                }
                if stop != .timeout { timer.resume() }
                release?.resume()
                try await waitUntil { canceled }
                XCTAssertEqual(answers.state, expected)
                XCTAssertFalse(FileManager.default.fileExists(atPath: cache.file.path))
            }
        }
    }
}
#endif
