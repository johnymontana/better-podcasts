import Observation
import os
import Relate
import XCTest
@testable import RelatedPodcasts

private actor Publisher {
    struct Reply: Sendable {
        var code = 200
        var headers: [String: String] = [:]
        var xml = ""
    }

    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []
    private var paused: [Int: CheckedContinuation<Void, Never>] = [:]
    private var hold: Set<Int>

    init(_ replies: [Reply], hold: Set<Int> = []) {
        self.replies = replies
        self.hold = hold
    }

    func load(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let index = requests.count
        requests.append(request)
        guard replies.indices.contains(index) else {
            XCTFail("Unexpected feed request")
            throw URLError(.badServerResponse)
        }
        let reply = replies[index]
        if hold.contains(index) {
            await withCheckedContinuation { paused[index] = $0 }
        }
        if reply.code == 0 { throw URLError(.timedOut) }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.code,
                                       httpVersion: nil, headerFields: reply.headers)!
        return (Data(reply.xml.utf8), response)
    }

    func waitForRequests(_ count: Int) async throws {
        for _ in 0..<500 {
            if requests.count >= count { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw URLError(.timedOut)
    }

    func release(_ index: Int) {
        hold.remove(index)
        paused.removeValue(forKey: index)?.resume()
    }
}

final class FeedRefreshTests: EpisodeSeedFixtures {
    private let show = Podcast(id: "1050462261", title: "Acquired", author: "Fixture",
                               artwork: URL(string: "https://fixtures.invalid/cover.png")!,
                               feed: URL(string: "https://fixtures.invalid/rss.xml")!,
                               category: "Business", commentID: 50876509)
    private let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))

    private func feeds(_ server: Publisher) -> FeedRefresh {
        FeedRefresh(client: FeedClient(transport: server.load), now: { [clock] in clock.withLock { $0 } })
    }

    private func location() throws -> AppServices {
        let services = AppServices(environment: ["BP_TEST_LIBRARY": UUID().uuidString])
        let folder = try XCTUnwrap(services.databaseURL?.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return services
    }

    private func repository(_ services: AppServices) async throws -> EpisodeRepository {
        let store = try await LibraryStore.open(at: services.databaseURL)
        _ = try await store.load(catalog: JSONEncoder().encode([show]))
        return EpisodeRepository(store: store)
    }

    private func item(_ id: String, _ title: String, _ url: String = "clip.m4a", day: Int = 1) -> String {
        """
        <item><guid>\(id)</guid><title>\(title)</title><description>\(title) summary</description>
        <pubDate>\(day) Jan 2026 00:00:00 GMT</pubDate>
        <enclosure url="https://fixtures.invalid/\(url)"/></item>
        """
    }

    private func rss(_ items: String) -> String { "<rss><channel>\(items)</channel></rss>" }

    func testFreshnessValidatorsRetryAndLastGoodRevision() async throws {
        let services = try location()
        let lastModified = "Sun, 13 Dec 2026 12:00:00 GMT"
        let first = rss(item("a", "A") + item("b", "B"))
        let server = Publisher([
            .init(headers: ["ETag": "\"1\"", "Last-Modified": lastModified], xml: first),
            .init(code: 304),
            .init(code: 429, headers: ["Retry-After": "120"]),
            .init(code: 0),
            .init(xml: "<rss><item></bad>"),
            .init(headers: ["ETag": "\"2\""], xml: first),
            .init(xml: rss(item("a", "Revised") + item("b", "B")))
        ])
        let feeds = feeds(server)
        let page: EpisodeRepository.Page
        do {
            let repo = try await repository(services)
            let idle = await server.requests
            XCTAssertTrue(idle.isEmpty)
            let update = try await feeds.refresh(show, in: repo)
            XCTAssertEqual(update.changed.count, 2)
            page = try await repo.page(showID: show.id, limit: 1)
            XCTAssertNotNil(page.next)
            clock.withLock { $0 += 3599 }
            let fresh = try await feeds.refresh(show, in: repo)
            XCTAssertEqual(fresh.status.generation, update.status.generation)
            clock.withLock { $0 += 1 }
            let unchanged = try await feeds.refresh(show, in: repo)
            XCTAssertEqual(unchanged.status.checked, clock.withLock { $0 })
            XCTAssertTrue(unchanged.changed.isEmpty)
            XCTAssertNil(unchanged.revision)
            let next = try await repo.page(showID: show.id, after: page.next)
            XCTAssertEqual(next.episodes.count, 1)
            let limited = try await feeds.refresh(show, in: repo, manual: true)
            XCTAssertEqual(limited.status.retry, clock.withLock { $0 + 120 })
            XCTAssertTrue(limited.status.lastError?.contains("429") == true)
            try await repo.store.checkpoint()
        }
        let repo = try await repository(services)
        clock.withLock { $0 += 119 }
        let blocked = try await feeds.refresh(show, in: repo, manual: true)
        XCTAssertTrue(blocked.status.serverDeadline)
        clock.withLock { $0 += 1 }
        let timeout = try await feeds.refresh(show, in: repo)
        XCTAssertEqual(timeout.status.retry, clock.withLock { $0 + 300 })
        clock.withLock { $0 += 299 }
        let blockedAgain = try await feeds.refresh(show, in: repo)
        XCTAssertEqual(blockedAgain.status.generation, timeout.status.generation)
        let invalid = try await feeds.refresh(show, in: repo, manual: true)
        XCTAssertTrue(invalid.status.lastError?.contains("read") == true)
        XCTAssertEqual(invalid.status.checked, page.revision?.checked?.addingTimeInterval(3600))
        let discover = try await repo.discover(limit: 1)
        XCTAssertEqual(discover.episodes, page.episodes)
        let cursor = try XCTUnwrap(discover.next)
        let preserved = try await repo.page(showID: show.id, limit: 1)
        XCTAssertEqual(preserved.revision?.id, page.revision?.id)
        XCTAssertEqual(preserved.episodes, page.episodes)
        let same = try await feeds.refresh(show, in: repo, manual: true)
        XCTAssertNil(same.status.lastError)
        XCTAssertNil(same.revision)
        let next = try await repo.discover(after: cursor)
        XCTAssertEqual(next.episodes.count, 1)
        let changed = try await feeds.refresh(show, in: repo, manual: true)
        XCTAssertEqual(changed.changed.map(\.title), ["Revised"])
        do {
            _ = try await repo.page(showID: show.id, after: page.next)
            XCTFail("A changed list must expire its earlier cursor")
        } catch is EpisodeRepository.ExpiredCursor {}
        do {
            _ = try await repo.discover(after: cursor)
            XCTFail("A publisher correction must also restart Discover")
        } catch is EpisodeRepository.ExpiredCursor {}
        let requests = await server.requests
        XCTAssertEqual(requests.count, 7)
        XCTAssertNil(requests.first?.value(forHTTPHeaderField: "If-None-Match"))
        for request in requests.dropFirst().dropLast() {
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"1\"")
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-Modified-Since"), lastModified)
        }
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "If-None-Match"), "\"2\"")
        XCTAssertNil(requests.last?.value(forHTTPHeaderField: "If-Modified-Since"))
        XCTAssertEqual(FeedError.http(429, lastModified).retryDate(from: .now),
                       ISO8601DateFormatter().date(from: "2026-12-13T12:00:00Z"))
    }

    func testNewPublisherURLNeverInheritsValidatorsAndKeepsLastPageOnTimeout() async throws {
        let repo = try await repository(location())
        let server = Publisher([.init(headers: ["ETag": "old"], xml: rss(item("a", "First"))), .init(code: 0)])
        let feeds = feeds(server)
        let prior = try await feeds.refresh(show, in: repo)
        let replacement = Podcast(id: show.id, title: show.title, author: show.author, artwork: show.artwork,
                                  feed: URL(string: "https://fixtures.invalid/replacement.xml")!,
                                  category: show.category, commentID: show.commentID)
        _ = try await repo.store.load(catalog: JSONEncoder().encode([replacement]))
        let timedOut = try await feeds.refresh(replacement, in: repo)
        XCTAssertNotNil(timedOut.status.lastError)
        let requests = await server.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertNil(requests.last?.value(forHTTPHeaderField: "If-None-Match"))
        let page = try await repo.page(showID: show.id)
        XCTAssertEqual(page.revision?.id, prior.revision)
        XCTAssertEqual(page.episodes.map(\.title), ["First"])
    }

    func testOlderResponseCannotReplaceNewerListing() async throws {
        let repo = try await repository(location())
        let server = Publisher([.init(xml: rss(item("a", "Old"))), .init(xml: rss(item("a", "New")))], hold: [0])
        let older = feeds(server), newer = feeds(server)
        let slow = Task { [show] in try await older.refresh(show, in: repo) }
        try await server.waitForRequests(1)
        let good = try await newer.refresh(show, in: repo)
        await server.release(0)
        do {
            _ = try await slow.value
            XCTFail("Replaced a newer response")
        } catch is CancellationError {}
        let page = try await repo.page(showID: show.id)
        XCTAssertEqual(page.revision?.id, good.revision)
        XCTAssertEqual(page.episodes.map(\.title), ["New"])
    }

    func testConcurrentPullsShareOneLoadAndClientBoundsOtherLoads() async throws {
        let repo = try await repository(location())
        let xml = rss(item("a", "Morning"))
        let server = Publisher(Array(repeating: .init(xml: xml), count: 4), hold: [0, 1, 2, 3])
        let feeds = feeds(server), client = FeedClient(transport: server.load)
        let first = Task { [show] in try await feeds.refresh(show, in: repo, manual: true) }
        try await server.waitForRequests(1)
        let second = Task { [show] in try await feeds.refresh(show, in: repo, manual: true) }
        let more = (1...3).map { _ in Task { [show] in try await client.episodes(for: show) } }
        try await server.waitForRequests(3)
        try await Task.sleep(for: .milliseconds(50))
        let active = await server.requests
        XCTAssertEqual(active.count, 3)
        for index in 0..<4 { await server.release(index) }
        let a = try await first.value, b = try await second.value
        XCTAssertEqual(a.revision, b.revision)
        for task in more { _ = try await task.value }
        let final = await server.requests
        XCTAssertEqual(final.count, 4)
    }

    func testCancelledRequestDoesNotPublishOrRecordAnError() async throws {
        let repo = try await repository(location())
        let server = Publisher([.init(xml: rss(item("a", "Cancelled")))], hold: [0])
        let feeds = feeds(server)
        let request = Task { [show] in try await feeds.refresh(show, in: repo) }
        try await server.waitForRequests(1)
        request.cancel()
        await server.release(0)
        do {
            _ = try await request.value
            XCTFail("Cancelled request completed")
        } catch is CancellationError {}
        let status = try await repo.feedStatus(show)
        XCTAssertNil(status.generation)
        XCTAssertNil(status.lastError)
        let latest = try await repo.latest(showID: show.id)
        XCTAssertNil(latest)
    }

    func testReviewedListingsSurviveShortFeedThenLoseOnlyReviewRetention() async throws {
        let services = try location()
        let catalog = try JSONEncoder().encode([show])
        let store = try await LibraryStore.open(at: services.databaseURL)
        _ = try await store.load(catalog: catalog)
        let repo = EpisodeRepository(store: store)
        let discussion = DiscussionRepository(store: store)
        let older = rss(item("one", "Topic") + item("", "Another", "old.mp3") + item("early", "Early"))
        let items = try FeedClient.parse(XMLParser(data: Data(older.utf8)), for: show)
        let target = items[0], possible = items[1], early = items[2]
        let starter = try seed(items, addedListings: 3)
        let pair = try reviewSeed("all", catalog: catalog, starter: starter,
            entries: [reviewed(target), reviewed(possible, possible: true), reviewed(early)])
        let many = (0..<105).map { item("new\($0)", "New \($0)", day: 10) }.joined()
        let corrected = item("one", "Publisher correction", "corrected.mp3")
        let short = rss(item("", "Another", "new.mp3", day: 11))
        let server = Publisher([
            .init(xml: rss(item("cold", "Ordinary"))),
            .init(xml: rss(item("early", "Early", day: 2))),
            .init(xml: rss(many + corrected)), .init(xml: short),
            .init(xml: older), .init(xml: rss(corrected + item("newest", "Check", day: 12)))
        ], hold: [4])
        let feeds = feeds(server)
        let initial = try await feeds.refresh(show, in: repo)
        XCTAssertNotNil(initial.revision)
        try await discussion.importSeed(pair, starter: starter, batchSize: 1)
        let upgraded = try await repo.page(showID: show.id)
        XCTAssertEqual(upgraded.episodes.count, 4)
        var narrowed = pair
        narrowed.revision = "two"
        narrowed.episodeMentions?.removeAll { $0.episodeID == early.id }
        try await discussion.importSeed(narrowed, starter: starter)
        _ = try await feeds.refresh(show, in: repo, manual: true)
        let before = try await discussion.source(show: show, episodeID: early.id)
        XCTAssertFalse(before.isEpisode)
        let trimmed = try await feeds.refresh(show, in: repo, manual: true)
        XCTAssertEqual(Set(trimmed.removed), [early.id, try XCTUnwrap(initial.changed.first?.id)])
        _ = try await feeds.refresh(show, in: repo, manual: true)
        let first = try await repo.page(showID: show.id, limit: 100)
        let last = try await repo.page(showID: show.id, after: XCTUnwrap(first.next))
        XCTAssertEqual(Set(last.episodes.map(\.id)), [target.id, possible.id])
        XCTAssertEqual(first.episodes.first?.title, possible.title)
        XCTAssertNotEqual(first.episodes.first?.id, possible.id)
        let thread = try await discussion.thread(id: 12)
        XCTAssertEqual(thread?.episodes.map(\.id), [target.id])
        XCTAssertEqual(thread?.episodes.first?.audioURL.lastPathComponent, "corrected.mp3")
        XCTAssertEqual(thread?.episodes.first?.title, "Publisher correction")

        let slow = Task { [show] in try await feeds.refresh(show, in: repo, manual: true) }
        try await server.waitForRequests(5)
        let replacement = try seed([], day: "2026-12-11")
        let withdrawn = try reviewSeed("none", catalog: catalog, starter: replacement, entries: [])
        try await discussion.importSeed(withdrawn, starter: replacement, batchSize: 1)
        let removed = try await repo.episode(id: target.id)
        XCTAssertNil(removed)
        let remaining = try await repo.page(showID: show.id, limit: 100)
        XCTAssertEqual(remaining.episodes.count, 100)
        XCTAssertNil(remaining.next)
        _ = try await self.feeds(server).refresh(show, in: repo, manual: true)
        await server.release(4)
        do {
            _ = try await slow.value
            XCTFail("A stale response must not restore evidence")
        } catch is CancellationError {}
        let after = try await discussion.thread(id: 12)
        XCTAssertEqual(after?.episodes, [])
        let links = try await store.db.read("MATCH (:Post)-[:REFERS_TO|VERIFIED_FOR|EPISODE_MENTION]->() RETURN 1")
        XCTAssertTrue(links.isEmpty)
        let (_, library) = try await store.load(catalog: catalog)
        XCTAssertEqual(library, Library())
    }

    func testTrimKeepsInteractionsAndSeparateURLIdentitiesAcrossRelaunch() async throws {
        let services = try location()
        let original = rss(item("", "Repeat", "old.mp3") + item("b", "Other") + item("c", "Drop"))
        let recent = (0..<100).map { item("new\($0)", "New \($0)", day: 10) }.joined()
        let server = Publisher([.init(xml: original), .init(xml: rss(recent)), .init(xml: rss(
            item("", "Repeat", "new.mp3", day: 11)
        ))])
        let feeds = feeds(server)
        let old: Episode, other: Episode, cold: Episode
        do {
            let repo = try await repository(services)
            let change = try await feeds.refresh(show, in: repo)
            old = try XCTUnwrap(change.changed.first { $0.title == "Repeat" })
            other = try XCTUnwrap(change.changed.first { $0.title == "Other" })
            cold = try XCTUnwrap(change.changed.first { $0.title == "Drop" })
            var library = Library()
            library.records[old.id] = ListeningRecord(episode: old, position: 10, saved: true, downloaded: true)
            try await repo.store.save(library, replacing: Library())
            // A playlist also protects a cold listing without an interaction flag.
            try await repo.store.db.write("""
                MATCH (e:Episode {id: \(other.id)}) CREATE (:Playlist {id:'q',name:'Trip'})-[:CONTAINS {ordinal:0}]->(e)
                """)
            let trimmed = try await feeds.refresh(show, in: repo, manual: true)
            XCTAssertEqual(trimmed.removed, [cold.id])
            let first = try await repo.page(showID: show.id)
            XCTAssertEqual(first.episodes.count, 30)
            let short = try await feeds.refresh(show, in: repo, manual: true)
            XCTAssertEqual(short.removed.count, 1)
            XCTAssertEqual(short.changed.count, 1)
            try await repo.store.checkpoint()
        }
        let repo = try await repository(services)
        let first = try await repo.page(showID: show.id, limit: 999)
        let last = try await repo.page(showID: show.id, after: first.next)
        XCTAssertEqual(first.episodes.count, 100)
        XCTAssertEqual(Set(last.episodes.map(\.id)), [old.id, other.id])
        let latest = try await repo.latest(showID: show.id)
        XCTAssertEqual(latest?.title, old.title)
        XCTAssertNotEqual(latest?.id, old.id)
        let dropped = try await repo.episode(id: cold.id)
        XCTAssertNil(dropped)
        let (_, library) = try await repo.store.load(catalog: JSONEncoder().encode([show]))
        XCTAssertEqual(library.records[old.id]?.position, 10)
        XCTAssertTrue(library.records[old.id]?.downloaded == true)
        XCTAssertNil(library.records[try XCTUnwrap(latest?.id)])
        XCTAssertEqual(library.playlists.first?.episodeIDs, [other.id])
    }

    @MainActor
    func testPublicationReadFailureRollsBackCorrectionBeforeRetryAnd304() async throws {
        let services = try location()
        let store = try await LibraryStore.open(at: services.databaseURL)
        let (shows, library) = try await store.load(catalog: JSONEncoder().encode([show]))
        let repo = EpisodeRepository(store: store)
        let edited = Publisher.Reply(headers: ["ETag": "new"], xml: rss(item("a", "Corrected", "new.mp3")))
        let server = Publisher([
            .init(headers: ["ETag": "old"], xml: rss(item("a", "Before"))),
            edited, edited, .init(code: 304)
        ])
        let app = AppModel(services: services, feeds: feeds(server))
        app.install(library, catalog: shows, store: store)
        let first = try await app.refresh(show, manual: true)
        let original = try XCTUnwrap(first.changed.first)
        app.bookmark(original)
        await app.checkpoint()

        func check(_ episode: Episode, revision: String?, etag: String) async throws {
            let page = try await repo.page(showID: show.id)
            let status = try await repo.feedStatus(show)
            XCTAssertEqual(page.episodes, [episode])
            XCTAssertEqual(app.library.records[episode.id]?.episode, episode)
            XCTAssertEqual(app.library.records[episode.id]?.saved, true)
            XCTAssertEqual(status.validators.etag, etag)
            XCTAssertEqual(page.revision?.id, revision)
            XCTAssertEqual(app.listingVersion?.feed, revision)
            XCTAssertEqual(app.feedRevision, revision)
        }

        // Break only the coupling check in the publication read, after merging the body.
        try await repo.store.db.write("MATCH (s:Player) SET s.discussionStarter = 'mismatch'")
        do {
            _ = try await app.refresh(show, manual: true)
            XCTFail("An incompatible publication must roll back the feed transaction")
        } catch CocoaError.fileReadCorruptFile {}
        try await check(original, revision: first.revision, etag: "old")
        let failed = try await repo.feedStatus(show)
        XCTAssertEqual(failed.generation, first.status.generation)

        try await repo.store.db.write("MATCH (s:Player) REMOVE s.discussionStarter")
        // A view can disappear when the new publication invalidates its rows.
        // Cancel exactly then, after the commit but before the refresh returns.
        let request = Task { [show] in try await app.refresh(show, manual: true) }
        withObservationTracking { _ = app.listingVersion } onChange: { request.cancel() }
        let retry = try await request.value
        XCTAssertTrue(request.isCancelled)
        let corrected = try XCTUnwrap(retry.changed.first)
        XCTAssertEqual(corrected.title, "Corrected")
        XCTAssertNotEqual(first.revision, retry.revision)
        try await check(corrected, revision: retry.revision, etag: "new")
        let unchanged = try await app.refresh(show, manual: true)
        XCTAssertNil(unchanged.revision)
        XCTAssertTrue(unchanged.changed.isEmpty)
        try await check(corrected, revision: retry.revision, etag: "new")
        let requests = await server.requests
        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "If-None-Match") }, [nil, "old", "old", "new"])
    }

    func testFailedCommitRollsBackAndCanRetry() async throws {
        let services = try location()
        let edited = Publisher.Reply(headers: ["ETag": "new"], xml: rss(item("a", "Same") + item("b", "Same")))
        let server = Publisher([.init(headers: ["ETag": "old"], xml: rss(item("a", "Before"))), edited, edited])
        let feeds = feeds(server)
        let repo = try await repository(services)
        let prior = try await feeds.refresh(show, in: repo)
        try await repo.store.db.write("CREATE CONSTRAINT fail_title FOR (e:Episode) REQUIRE e.title IS UNIQUE")
        do {
            _ = try await feeds.refresh(show, in: repo, manual: true)
            XCTFail("A uniqueness violation should roll back publication")
        } catch is RelateError {}
        let page = try await repo.page(showID: show.id)
        XCTAssertEqual(page.revision?.id, prior.revision)
        XCTAssertEqual(page.episodes.map(\.title), ["Before"])
        let failed = try await repo.feedStatus(show)
        XCTAssertEqual(failed.validators.etag, "old")
        try await repo.store.db.write("DROP CONSTRAINT fail_title")
        let retried = try await feeds.refresh(show, in: repo, manual: true)
        XCTAssertEqual(retried.changed.count, 2)
        XCTAssertEqual(retried.status.validators.etag, "new")
        let requests = await server.requests
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "If-None-Match"), "old")
    }

    func testLateDownloadAndProgressRaceCorrectionAndSurviveReopen() async throws {
        let services = try location()
        let server = Publisher([
            .init(xml: rss(item("a", "First") + item("b", "Second"))),
            .init(xml: rss(item("a", "Corrected", "new.mp3", day: 2)))
        ], hold: [1])
        let feeds = feeds(server)
        let old: Episode, other: Episode, file: URL, revision: String
        let catalog = try JSONEncoder().encode([show])
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "FixtureClip", withExtension: "m4a"))
        do {
            let (store, downloads) = try await openDownloads(services, catalog: catalog)
            let repo = EpisodeRepository(store: store)
            let first = try await feeds.refresh(show, in: repo)
            old = try XCTUnwrap(first.changed.first { $0.title == "First" })
            other = try XCTUnwrap(first.changed.first { $0.title == "Second" })
            let discussion = DiscussionRepository(store: store)
            let starter = try seed([old, other], addedListings: 2)
            let review = try reviewSeed("first", catalog: catalog, starter: starter,
                                        entries: [reviewed(old), reviewed(other, possible: true)])
            try await discussion.importSeed(review, starter: starter)
            var edits = Library()
            edits.currentID = old.id
            edits.following = [show.id]
            edits.remember(old)
            edits.remember(other)
            edits.playlists = [Playlist(id: "road", name: "Road", episodeIDs: [other.id, old.id])]
            edits.queue.episodeIDs = [old.id, other.id]
            try await repo.store.save(edits, replacing: Library())
            let base = edits
            let pull = Task { [show] in try await feeds.refresh(show, in: repo, manual: true) }
            try await server.waitForRequests(2)
            let cached = try await repo.latest(showID: show.id)
            XCTAssertNotNil(cached)
            let files = AudioFiles(directory: services.downloadsDirectory)
            let stage = try await files.stageFixture(clip, episode: old, taskID: 1)
            var playback = base
            playback.records[old.id]?.position = 26.75
            playback.records[old.id]?.lastPlayed = 42
            playback.records[old.id]?.saved = true
            let progress = playback
            await server.release(1)
            async let save: Void = repo.store.save(progress, replacing: base)
            await downloads.received(old, taskID: 1, result: .success(stage))
            let update = try await pull.value
            try await save
            await downloads.waitForIdle()
            let ready = await downloads.verifiedMedia(for: old)
            (file, revision) = try XCTUnwrap(ready)
            XCTAssertEqual(update.changed.map(\.id), [old.id])
            let pins = try await store.downloadManifest()
            XCTAssertEqual(pins[old.id]?.pins, [.manual])
            let empty = try seed([], day: "2026-12-12")
            let withdrawn = try reviewSeed("removed", catalog: catalog, starter: empty, entries: [])
            try await discussion.importSeed(withdrawn, starter: empty, batchSize: 1)
            try await repo.store.checkpoint()
        }
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        let (_, library) = try await store.load(catalog: catalog)
        let record = try XCTUnwrap(library.records[old.id])
        XCTAssertEqual(record.episode.title, "Corrected")
        XCTAssertEqual(record.episode.summary, "Corrected summary")
        XCTAssertEqual(record.episode.audioURL.lastPathComponent, "new.mp3")
        XCTAssertEqual(record.position, 26.75)
        XCTAssertTrue(record.downloaded && record.saved)
        XCTAssertEqual(library.currentID, old.id)
        XCTAssertEqual(library.following, [show.id])
        let pins = try await store.downloadManifest()
        XCTAssertEqual(pins[old.id]?.pins, [.manual])
        XCTAssertEqual(library.history.first?.id, old.id)
        XCTAssertEqual(library.playlists.first?.episodeIDs, [other.id, old.id])
        XCTAssertEqual(library.queue.episodeIDs, [old.id, other.id])
        let local = await downloads.verifiedMedia(for: record.episode)
        XCTAssertEqual(local?.url, file)
        XCTAssertEqual(local?.revision, revision)
        XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: clip))
    }
}
