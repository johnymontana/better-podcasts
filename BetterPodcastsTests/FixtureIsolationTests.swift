#if DEBUG
import AVFoundation
import Relate
import UIKit
import XCTest
@testable import RelatedPodcasts

@MainActor
final class FixtureIsolationTests: EpisodeSeedFixtures {
    private func testServices(mode: String = "fixtures", discussion: String? = nil,
                              feed: String? = nil, failRead: Bool = false) -> AppServices {
        var environment = ["BP_TEST_MODE": mode, "BP_TEST_LIBRARY": UUID().uuidString]
        environment["BP_TEST_DISCUSSION"] = discussion
        environment["BP_TEST_FEED"] = feed
        if failRead { environment["BP_TEST_DISCUSSION_READ"] = "fail-once" }
        let services = AppServices(environment: environment)
        addTeardownBlock {
            if let root = services.databaseURL?.deletingLastPathComponent() {
                try? FileManager.default.removeItem(at: root)
            }
            services.preferences.removePersistentDomain(forName: services.sessionID)
        }
        return services
    }

    private func catalog() throws -> [Podcast] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "FixtureCatalog", withExtension: "json"))
        return try JSONDecoder().decode([Podcast].self, from: Data(contentsOf: url))
    }

    func testLaunchFixturesAreRestrictedToIsolatedBaselines() {
        var environment = ["BP_TEST_RETURNING_LISTENER": "legacy", "BP_TEST_TRIP_QUEUE": "3"]
        for mode in ["fixtures", "live"] {
            environment["BP_TEST_MODE"] = mode
            let services = AppServices(environment: environment)
            XCTAssertNil(services.returningListener)
            XCTAssertTrue(services.tripQueue.isEmpty)
        }
        environment["BP_TEST_MODE"] = "baseline"
        let baseline = AppServices(environment: environment)
        XCTAssertEqual(baseline.returningListener, .legacy)
        XCTAssertEqual(baseline.tripQueue.count, 3)
        environment["BP_TEST_TRIP_QUEUE"] = "21"
        XCTAssertTrue(AppServices(environment: environment).tripQueue.isEmpty)
    }

    func testPostcardResourceRegistration() {
        for name in ["PublicSans-Regular", "PublicSans-Bold", "FiraCode-Regular"] {
            XCTAssertEqual(UIFont(name: name, size: 17)?.fontName, name)
        }
        for notice in ["PublicSans-OFL", "FiraCode-OFL"] {
            XCTAssertNotNil(Bundle.main.url(forResource: notice, withExtension: "txt"))
        }
        for image in ["archie-mascot", "archie-mascot-flair"] {
            XCTAssertNotNil(UIImage(named: image))
        }
    }

    func testUnitHostAndLibraryIdentities() throws {
        let host = AppServices.current
        XCTAssertNotNil(host.databaseURL)
        XCTAssertEqual(host.resources.catalog, "FixtureCatalog")
        XCTAssertEqual(try XCTUnwrap(host.fixtures).blocked, [:])

        let first = testServices()
        let second = testServices()
        let live = testServices(mode: "live")
        XCTAssertNil(live.fixtures)
        XCTAssertEqual(live.resources.catalog, "Catalog")
        let all = [first, second, live, host]
        XCTAssertTrue(all.allSatisfy { $0.localModel is FixtureModel })
        XCTAssertEqual(Set(all.compactMap(\.databaseURL)).count, all.count)
        XCTAssertEqual(Set(all.map(\.downloadsDirectory)).count, all.count)
        XCTAssertEqual(Set(all.map(\.artworkDirectory)).count, all.count)
        XCTAssertEqual(Set(all.map(\.pinnedArtworkDirectory)).count, all.count)
        XCTAssertEqual(Set(all.map(\.sessionID)).count, all.count)
        first.preferences.set("dark", forKey: PostcardAppearance.key)
        let id = try XCTUnwrap(first.databaseURL?.deletingLastPathComponent().lastPathComponent)
        let relaunch = AppServices(environment: ["BP_TEST_LIBRARY": id])
        XCTAssertEqual(first.databaseURL, relaunch.databaseURL)
        XCTAssertEqual(first.sessionID, relaunch.sessionID)
        XCTAssertEqual(relaunch.preferences.string(forKey: PostcardAppearance.key), "dark")
        XCTAssertNil(second.preferences.object(forKey: PostcardAppearance.key))
        XCTAssertNil(live.preferences.object(forKey: PostcardAppearance.key))
    }

    func testInjectedReviewResourcesAndRoutesStayIsolated() async throws {
        let episodes = testServices(discussion: "episodes")
        let withdrawal = testServices(discussion: "withdrawal")
        let pair = testServices(discussion: "pair")
        let ordinary = testServices()
        let baselines = ["episodes", "withdrawal"].map { testServices(mode: "baseline", discussion: $0) }
        let live = testServices(mode: "live", discussion: "withdrawal")

        XCTAssertEqual(episodes.resources, .init(catalog: "FixtureEpisodeCatalog", discussion: "FixtureEpisodeDiscussion",
                                                 starterCatalog: "FixtureEpisodeStarterCatalog",
                                                 starterManifest: "FixtureEpisodeStarterManifest"))
        XCTAssertEqual(withdrawal.resources, .init(catalog: "FixtureEpisodeCatalog", discussion: "FixtureWithdrawalDiscussion",
                                                   starterCatalog: "FixtureWithdrawalStarterCatalog",
                                                   starterManifest: "FixtureWithdrawalStarterManifest"))
        XCTAssertEqual(pair.resources, .init(catalog: "FixturePairCatalog", discussion: "FixturePairDiscussion",
                                             starterCatalog: "FixtureStarterCatalog", starterManifest: "FixtureStarterManifest"))
        for review in ["pair", "retracted"] {
            XCTAssertEqual(testServices(mode: "baseline", discussion: review).resources, pair.resources)
        }
        XCTAssertEqual(live.resources, AppServices(environment: [:]).resources)
        XCTAssertNil(live.fixtures)
        for baseline in baselines {
            XCTAssertEqual(baseline.resources, ordinary.resources)
            XCTAssertTrue(baseline.policy.allowsNetwork)
            let catalog = try await baseline.catalogData()
            XCTAssertEqual(try JSONDecoder().decode([Podcast].self, from: catalog).count, 324)
            let starter = try await EpisodeRepository.Seed.bundled(services: baseline)
            XCTAssertEqual(starter?.episodes.count, 972)
        }

        let feed = URL(string: "https://example.org/atlas.rss")!
        let art = URL(string: "https://example.org/art.jpg")!
        let audio = URL(string: "https://example.org/atlas/old.mp3")!
        for services in [episodes, withdrawal] {
            let fixtures = try XCTUnwrap(services.fixtures)
            XCTAssertFalse(services.policy.allowsNetwork)
            _ = try await fixtures.feed(from: feed)
            _ = try await fixtures.artwork(from: art, response: nil)
            XCTAssertTrue(try fixtures.audio(from: audio, for: .playerItem).isFileURL)
            XCTAssertEqual(fixtures.blocked, [:])
        }
        for services in [pair, ordinary] + baselines {
            let spy = FixtureServices(variant: try XCTUnwrap(services.fixtures).variant) { _ in }
            do {
                _ = try await spy.feed(from: feed)
                XCTFail("Unexpected episode feed")
            } catch FixtureServices.Service.feed {}
            do {
                _ = try await spy.artwork(from: art, response: nil)
                XCTFail("Unexpected episode artwork")
            } catch FixtureServices.Service.artwork {}
            XCTAssertThrowsError(try spy.audio(from: audio, for: .playerItem))
            XCTAssertEqual(spy.blocked, [.feed: 1, .artwork: 1, .playerItem: 1])
        }
    }

    func testDownloadFixtureOnlyDefaultsWhenSettingIsAbsent() throws {
        typealias Mode = FixtureServices.Variant.DownloadMode
        XCTAssertEqual(try Mode(setting: nil), .normal)
        XCTAssertEqual(try Mode(setting: "before-transfer"), .beforeTransfer)
        XCTAssertThrowsError(try Mode(setting: "before-tranfer")) { error in
            XCTAssertTrue(error is Mode.InvalidMode)
        }
    }

    func testMediaRouteSettingsBelongToEachFixture() throws {
        let ordinary = try XCTUnwrap(testServices().fixtures)
        let variant = FixtureServices.Variant(environment: [
            "BP_TEST_TRANSCRIPT": "fail-once", "BP_TEST_AUDIO": "ad", "BP_TEST_FORBID_STREAMING": "1"
        ])
        let restricted = FixtureServices(variant: variant) { _ in }
        let audio = URL(string: "https://fixtures.invalid/signals.m4a")!
        XCTAssertEqual(try ordinary.audio(from: audio, for: .playerItem).lastPathComponent, "FixtureSignals.m4a")
        XCTAssertThrowsError(try restricted.audio(from: audio, for: .playerItem))
        XCTAssertEqual(try restricted.audio(from: audio, for: .backgroundTransfer).lastPathComponent, "FixtureAd.m4a")
        let transcript = URL(string: "https://fixtures.invalid/signals.vtt")!
        XCTAssertThrowsError(try restricted.transcript(from: transcript))
        XCTAssertEqual(try ordinary.transcript(from: transcript), try restricted.transcript(from: transcript))
    }

    func testGuestActionUsesTheModelsOwnReview() async throws {
        let guests = AppModel(services: testServices(discussion: "episodes", feed: "guests"))
        let ordinary = AppModel(services: testServices(discussion: "episodes"))
        XCTAssertTrue(guests.canWithdrawGuestFixture)
        XCTAssertFalse(ordinary.canWithdrawGuestFixture)
        XCTAssertFalse(AppModel(services: testServices(discussion: "withdrawal", feed: "guests")).canWithdrawGuestFixture)
        XCTAssertFalse(AppModel(services: testServices(discussion: "pair", feed: "guests")).canWithdrawGuestFixture)
        await guests.load()
        await ordinary.load()
        let revision = try XCTUnwrap(ordinary.discussionRevision)
        XCTAssertEqual(guests.discussionRevision, revision)
        try await ordinary.withdrawGuestFixture()
        try await guests.withdrawGuestFixture()
        XCTAssertEqual(ordinary.discussionRevision, revision)
        XCTAssertEqual(guests.discussionRevision, revision + "-deleted")
    }

    func testGuestFixtureRejectsMissingSecondListingBeforeInstallingCredits() async throws {
        try await checkGuestRollback(fault: """
            MATCH (:Podcast {id: 'port'})-[r:PUBLISHED]->(:Episode {title: 'Lights at the harbor'}) DELETE r
            """, prior: [], repair: """
            MATCH (p:Podcast {id: 'port'}), (e:Episode {showID: 'port', title: 'Lights at the harbor'})
            MERGE (p)-[:PUBLISHED]->(e)
            """)
    }

    func testGuestFixtureRollsBackFirstCreditWhenSecondUpdateFails() async throws {
        try await checkGuestRollback(fault: """
            MATCH (e:Episode {showID: 'port', title: 'Lights at the harbor'})
            CREATE (e)-[:FEATURES {evidence: 'malformed'}]->(:Person {id: 'prior'})
            """, prior: ["malformed"], repair: "MATCH (n:Person {id: 'prior'}) DETACH DELETE n")
    }

    private func checkGuestRollback(fault: Statement, prior: [String], repair: Statement) async throws {
        let services = testServices(discussion: "episodes", feed: "guests")
        let path = try XCTUnwrap(services.databaseURL)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let catalog = try await services.catalogData()
        do {
            let store = try await LibraryStore.open(at: path)
            _ = try await store.load(catalog: catalog)
            let review = try await DiscussionRepository.Seed.bundled(services: services)
            let starter = try await EpisodeRepository.Seed.bundled(services: services)
            try await DiscussionRepository(store: store).importSeed(review, starter: starter)
            try await store.db.write(fault)
            try await store.checkpoint()
        }
        do {
            let app = AppModel(services: services)
            await app.load()
            XCTAssertNil(app.snapshotError)
            XCTAssertNotNil(app.startupError)
            XCTAssertTrue(app.library.following.isEmpty)
            await app.checkpoint()
        }
        do {
            let store = try await LibraryStore.open(at: path)
            let (_, library) = try await store.load(catalog: catalog)
            XCTAssertTrue(library.following.isEmpty)
            // A single leaked credit would be invisible in the shared guest directory.
            let rows = try await store.db.read("""
                MATCH (e:Episode)-[r:FEATURES]->(n:Person)
                RETURN e.showID AS id, n.id AS profile, r.evidence AS evidence
                """)
            XCTAssertEqual(try rows.map { try $0.get("evidence", as: String.self) }, prior)
            for row in rows {
                XCTAssertEqual(try row.get("id", as: String.self), "port")
                XCTAssertEqual(try row.get("profile", as: String.self), "prior")
            }
            try await store.db.write(repair)
            try await store.checkpoint()
        }
        // Retry after repair, then relaunch to verify installation is idempotent.
        for _ in 0..<2 {
            let app = AppModel(services: services)
            await app.load()
            XCTAssertNil(app.startupError)
            XCTAssertEqual(app.library.following, ["atlas", "port"])
            await app.checkpoint()
            let store = try XCTUnwrap(app.episodes).store
            let rows = try await store.db.read("""
                MATCH (e:Episode)-[r:FEATURES]->(n:Person)
                RETURN e.showID AS id, e.title AS title, n.id AS profile, r.role AS role,
                       r.verified AS verified, r.evidence AS evidence ORDER BY id
                """)
            XCTAssertEqual(try rows.map { try $0.get("id", as: String.self) }, ["atlas", "port"])
            XCTAssertEqual(try rows.map { try $0.get("title", as: String.self) }, ["Night crossing", "Lights at the harbor"])
            for row in rows {
                XCTAssertTrue(try row.get("verified"))
                XCTAssertEqual(try row.get("role", as: String.self), "guest")
                let profile = "https://fixtures.invalid/people/ari"
                XCTAssertEqual(try row.get("profile", as: String.self), profile)
                let json: String = try row.get("evidence")
                let credit = try JSONDecoder().decode(FeedCredits.Credit.self, from: Data(json.utf8))
                XCTAssertEqual(credit, .init(name: "Ari West", attributes: ["role": "guest", "href": profile]))
            }
        }
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testDiscussionReadFailsOncePerInjectedReview() async throws {
        let episodes = testServices(discussion: "episodes", failRead: true)
        let withdrawal = testServices(discussion: "withdrawal", failRead: true)
        let retracted = testServices(discussion: "retracted", failRead: true)
        let cases: [(AppServices, [Int]?)] = [(episodes, [2, 2, 3, 3, 4, 4]), (withdrawal, [4, 4]), (retracted, nil)]
        for (services, posts) in cases {
            let starter = try await EpisodeRepository.Seed.bundled(services: services)
            XCTAssertNotNil(starter)
            do {
                _ = try await DiscussionRepository.Seed.bundled(services: services)
                XCTFail("Expected a single failed review read")
            } catch let error as CocoaError {
                XCTAssertEqual(error.code, .fileReadCorruptFile)
            }
            let review = try await DiscussionRepository.Seed.bundled(services: services)
            if let posts {
                XCTAssertEqual(review.starterSHA256, starter?.revision)
                XCTAssertEqual(review.episodeMentions?.map(\.post), posts)
            } else {
                XCTAssertEqual(review.revision, "pair-1-retracted")
                XCTAssertFalse(review.mentions.contains { $0.post == 12 })
            }
            XCTAssertEqual(services.fixtures?.dispatched, [:])
        }

        let pair = testServices(discussion: "pair", failRead: true)
        let ordinary = testServices(failRead: true)
        let pairReview = try await DiscussionRepository.Seed.bundled(services: pair)
        let ordinaryReview = try await DiscussionRepository.Seed.bundled(services: ordinary)
        XCTAssertEqual(pairReview.revision, "pair-1")
        XCTAssertTrue(pairReview.mentions.contains { $0.post == 12 })
        XCTAssertEqual(ordinaryReview.revision, "test-1")
    }

    func testEpisodeReviewStartsOfflineAndRefreshesWithLocalResponses() async throws {
        let id = UUID().uuidString
        let environment = ["BP_TEST_MODE": "fixtures", "BP_TEST_LIBRARY": id, "BP_TEST_DISCUSSION": "episodes"]
        let services = AppServices(environment: environment)
        defer { services.preferences.removePersistentDomain(forName: services.sessionID) }
        XCTAssertFalse(services.policy.allowsNetwork)
        await services.policy.confirmOffline()
        let fixtures = try XCTUnwrap(services.fixtures)
        let catalog = try await services.catalogData()
        let shows = try JSONDecoder().decode([Podcast].self, from: catalog)
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        let review = try await DiscussionRepository.Seed.bundled(services: services)
        XCTAssertEqual(try XCTUnwrap(starter).revision, review.starterSHA256)
        XCTAssertEqual(shows.map(\.id), ["atlas", "port"])
        XCTAssertEqual(fixtures.dispatched, [:])
        services.policy.setOffline(false)
        for show in shows {
            let items = try await FeedClient(policy: services.policy, fixtures: fixtures).episodes(for: show)
            XCTAssertEqual(items.first?.title, "Same publisher title")
            for episode in items {
                XCTAssertTrue(try XCTUnwrap(starter).episodes.contains { $0.id == episode.id })
                XCTAssertTrue(try fixtures.audio(from: episode.audioURL, for: .playerItem).isFileURL)
            }
            _ = try await services.artworkData(from: show.artwork)
        }
        XCTAssertEqual(fixtures.blocked, [:])
        XCTAssertTrue(AppServices(environment: environment).policy.allowsNetwork)
        let live = AppServices(environment: ["BP_TEST_MODE": "live", "BP_TEST_DISCUSSION": "episodes"])
        XCTAssertNil(live.fixtures)
        XCTAssertEqual(live.resources.catalog, "Catalog")
    }

    func testPairedPublicationSurvivesFailedCheckpointAndRetries() async throws {
        let services = testServices(discussion: "episodes")
        let review = try await DiscussionRepository.Seed.bundled(services: services)
        var store = try await LibraryStore.open(at: temporaryStore())
        let (shows, library) = try await store.load(catalog: services.catalogData())
        var steps = [LibraryStore.LaunchStep]()
        store.onLaunchStep = { step in
            steps.append(step)
            if step == .checkpoint, steps.count == 1 { throw CocoaError(.fileWriteOutOfSpace) }
        }
        let app = AppModel(services: services)
        app.install(library, catalog: shows, store: store)
        await app.prepareSnapshot()
        XCTAssertEqual(steps, [.checkpoint])
        XCTAssertNotNil(app.snapshotError)
        XCTAssertEqual(app.snapshot?.id, review.starterSHA256)
        XCTAssertEqual(app.discussionRevision, review.revision)
        let first = try await app.readDiscussion { try await $0.mentionedEpisodes() }
        XCTAssertFalse(first.items.isEmpty)

        await app.prepareSnapshot()
        XCTAssertEqual(steps, [.checkpoint, .checkpoint, .checkpointed])
        XCTAssertNil(app.snapshotError)
        XCTAssertFalse(app.discussionFailed)
        let next = try await app.readDiscussion { try await $0.mentionedEpisodes() }
        XCTAssertEqual(next.revision, first.revision)
        XCTAssertEqual(next.items.map(\.id), first.items.map(\.id))
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testPairedRetryRequiresDiscussionEvenForPublishedStarter() async throws {
        let original = testServices(discussion: "episodes")
        let services = testServices(discussion: "episodes", failRead: true)
        let current = try await DiscussionRepository.Seed.bundled(services: original)
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        let trip = try XCTUnwrap(starter?.episodes.first { $0.title == "First trip of the day" })
        var previous = current
        previous.revision += "-previous"
        previous.episodeMentions?.append(reviewed(trip, post: 3))
        let path = try XCTUnwrap(services.databaseURL)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let catalog = try await services.catalogData()
        do {
            let store = try await LibraryStore.open(at: path)
            let (_, empty) = try await store.load(catalog: catalog)
            try await DiscussionRepository(store: store).importSeed(previous, starter: starter)
            var library = empty
            library.records[trip.id] = ListeningRecord(episode: trip, position: 19, saved: true)
            library.queue.episodeIDs = [trip.id]
            try await store.save(library, replacing: empty)
            try await store.checkpoint()
        }

        do {
            let app = AppModel(services: services)
            await app.load()
            XCTAssertNil(app.startupError)
            XCTAssertNotNil(app.snapshotError)
            XCTAssertTrue(app.discussionFailed)
            XCTAssertEqual(app.snapshot?.id, starter?.revision)
            XCTAssertEqual(app.discussionRevision, previous.revision)
            let atlas = try XCTUnwrap(app.shows[trip.showID])
            let before = try await app.readSources(show: atlas, episodeID: trip.id)
            XCTAssertEqual(before.revision.discussion, previous.revision)
            XCTAssertEqual(before.items.map(\.id), [2, 3])
            let prior = try await app.readDiscussion { try await $0.thread(id: 3) }
            XCTAssertTrue(try XCTUnwrap(prior).episodes.contains(trip))
            func lookup() -> ShowListing.Lookup {
                app.showLookup(atlas.id, title: "trip", oldestFirst: true, unplayed: false, localOnly: false)
            }
            let listing = ShowListing()
            await listing.load(lookup(), in: app)
            XCTAssertNotNil(listing.result(for: lookup()))

            await app.prepareDiscussion()
            XCTAssertNil(listing.result(for: lookup()), "A changed discussion invalidates the filtered show page")
            XCTAssertNil(app.snapshotError)
            XCTAssertFalse(app.discussionFailed)
            XCTAssertEqual(app.discussionRevision, current.revision)
            let after = try await app.readSources(show: atlas, episodeID: trip.id)
            XCTAssertEqual(after.revision.discussion, current.revision)
            XCTAssertEqual(after.items.map(\.id), [2])
            XCTAssertEqual(after.items.first?.certainty, .confirmed)
            let reply = try await app.readDiscussion { try await $0.thread(id: 3) }
            XCTAssertFalse(try XCTUnwrap(reply).episodes.contains(trip))
            await app.checkpoint()
        }

        let reopened = try await LibraryStore.open(at: path)
        let (_, saved) = try await reopened.load(catalog: catalog)
        XCTAssertEqual(saved.records[trip.id]?.saved, true)
        XCTAssertEqual(saved.records[trip.id]?.position, 19)
        XCTAssertEqual(saved.queue.episodeIDs, [trip.id])
        XCTAssertEqual(reopened.publication.current?.discussion, current.revision)
        XCTAssertEqual(reopened.publication.current?.starter, starter?.revision)
        let links = try await reopened.db.read("MATCH (:Post)-[:EPISODE_MENTION]->() RETURN 1")
        XCTAssertEqual(links.count, current.episodeMentions?.count)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testLegacyStarterFailureStillPublishesDiscussionAndRetries() async throws {
        let services = testServices()
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, library) = try await store.load(catalog: services.catalogData())
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        let episode = try XCTUnwrap(starter?.episodes.first)
        // An ID belonging to a different show blocks only the starter transaction.
        try await store.db.write("CREATE (:Episode {id: \(episode.id), showID: 'other'})")
        let app = AppModel(services: services)
        app.install(library, catalog: shows, store: store)
        await app.prepareSnapshot()
        XCTAssertNotNil(app.snapshotError)
        XCTAssertNil(app.snapshot)
        XCTAssertFalse(app.discussionFailed)
        XCTAssertEqual(app.discussionRevision, "test-1")
        let pending = try await app.readDiscussion { try await $0.thread(id: 50877348) }
        XCTAssertEqual(pending?.episodes, [])

        try await store.db.write("MATCH (e:Episode {id: \(episode.id)}) DELETE e")
        await app.prepareSnapshot()
        XCTAssertNil(app.snapshotError)
        XCTAssertFalse(app.discussionFailed)
        XCTAssertEqual(app.snapshot?.id, starter?.revision)
        let resolved = try await app.readDiscussion { try await $0.thread(id: 50877348) }
        XCTAssertEqual(resolved?.episodes, [episode])
    }

    func testLegacyDiscussionFailureStillPublishesStarterAndRetries() async throws {
        let services = testServices(discussion: "retracted", failRead: true)
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, library) = try await store.load(catalog: services.catalogData())
        let prior = try await DiscussionRepository.Seed.bundled(services: testServices(discussion: "pair"))
        try await DiscussionRepository(store: store).importSeed(prior)
        let app = AppModel(services: services)
        app.install(library, catalog: shows, store: store)
        await app.prepareSnapshot()
        let starter = try await EpisodeRepository.Seed.bundled(services: services)
        XCTAssertEqual(try XCTUnwrap(app.snapshot).id, starter?.revision)
        XCTAssertNil(app.snapshotError)
        XCTAssertTrue(app.discussionFailed)
        XCTAssertEqual(app.discussionRevision, prior.revision)
        let original = try await app.readDiscussion { try await $0.thread(id: 12) }
        XCTAssertEqual(original?.mentions.count, 1)
        let show = try XCTUnwrap(app.shows["173001861"])
        let sources = try await app.answerSources(page: .init(shows: [show]), passages: [], term: show.title)
        let cache = SummaryCache(services: services)
        let key = try SummaryCache.Key(show: show, sources: sources, version: .init(variant: "fixture"))
        await cache.store(0, for: key)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.file.path))

        await app.prepareDiscussion()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.file.path))
        XCTAssertFalse(app.discussionFailed)
        XCTAssertNil(app.snapshotError)
        XCTAssertEqual(app.discussionRevision, prior.revision + "-retracted")
        let withdrawn = try await app.readDiscussion { try await $0.thread(id: 12) }
        XCTAssertEqual(withdrawn?.mentions.count, 0)
        let links = try await store.db.read("MATCH (:Podcast)-[:PUBLISHED]->() RETURN 1")
        XCTAssertEqual(links.count, starter?.episodes.count)
    }

    func testOfflineStarterUpgradeReconcilesLibraryOnFirstLaunch() async throws {
        let original = testServices(discussion: "episodes")
        let upgrade = testServices(discussion: "withdrawal")
        let review = try await DiscussionRepository.Seed.bundled(services: original)
        let starter = try await EpisodeRepository.Seed.bundled(services: original)
        let trip = try XCTUnwrap(starter?.episodes.first { $0.title == "First trip of the day" })
        let port = try XCTUnwrap(starter?.episodes.first { $0.showID == "port" })
        let corrected = Episode(id: port.id, showID: port.showID, title: "Publisher correction", summary: "Notes",
                                audioURL: port.audioURL, published: port.published, duration: 123)
        let data = try await original.catalogData()
        let path = try XCTUnwrap(upgrade.databaseURL)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            let store = try await LibraryStore.open(at: path)
            let (shows, empty) = try await store.load(catalog: data)
            try await DiscussionRepository(store: store).importSeed(review, starter: starter)
            let show = try XCTUnwrap(shows.first { $0.id == port.showID })
            _ = try await EpisodeRepository(store: store).publish([corrected], for: show, status: FeedStatus())
            var library = empty
            library.records[trip.id] = ListeningRecord(episode: trip, position: 37, duration: 120, saved: true)
            library.remember(corrected)
            library.queue.episodeIDs = [corrected.id, trip.id]
            try await store.save(library, replacing: empty)
            try await store.checkpoint()
        }

        let app = AppModel(services: upgrade)
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertNil(app.snapshotError)
        XCTAssertNil(app.feedRevision)
        let record = try XCTUnwrap(app.library.records[trip.id])
        XCTAssertEqual(record.episode.title, "Episode from 2025-01-02 at 13:00 UTC")
        XCTAssertTrue(record.saved)
        XCTAssertEqual(record.resumeAt, 37)
        XCTAssertEqual(record.duration, 120)
        XCTAssertEqual(app.library.episodes(in: app.library.queue), [corrected, record.episode])
        XCTAssertEqual(app.library.queue.episodeIDs, [corrected.id, trip.id])
        XCTAssertEqual(upgrade.fixtures?.dispatched, [:])
        XCTAssertEqual(upgrade.fixtures?.blocked, [:])
    }

    func testRetryPendingEditKeepsPublishedStarterMetadata() async throws {
        let original = testServices(discussion: "episodes")
        let upgrade = testServices(discussion: "withdrawal")
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, empty) = try await store.load(catalog: original.catalogData())
        let review = try await DiscussionRepository.Seed.bundled(services: original)
        let starter = try await EpisodeRepository.Seed.bundled(services: original)
        try await DiscussionRepository(store: store).importSeed(review, starter: starter)
        let trip = try XCTUnwrap(starter?.episodes.first { $0.title == "First trip of the day" })
        let app = AppModel(services: upgrade)
        app.install(empty, catalog: shows, store: store)
        app.enqueue(trip, next: true)
        await app.checkpoint()

        // Hold the bookmark edit for retry while the starter changes.
        try await store.db.write("CREATE CONSTRAINT fail_name FOR (l:Playlist) REQUIRE l.name IS UNIQUE")
        app.bookmark(trip)
        app.createPlaylist(app.library.queue.name, episode: trip)
        await app.checkpoint()
        XCTAssertTrue(app.saveFailed)
        await app.prepareSnapshot()
        let updated = try XCTUnwrap(app.library.records[trip.id])
        XCTAssertEqual(updated.episode.title, "Episode from 2025-01-02 at 13:00 UTC")
        XCTAssertFalse(updated.saved)
        try await store.db.write("DROP CONSTRAINT fail_name")
        app.resolveSaveFailure(retry: true)
        await app.checkpoint()
        XCTAssertFalse(app.saveFailed)
        XCTAssertEqual(app.library.records[trip.id]?.episode, updated.episode)
        XCTAssertEqual(app.library.records[trip.id]?.saved, true)
        XCTAssertEqual(app.library.queue.episodeIDs, [trip.id])
        XCTAssertEqual(app.library.playlists.first?.episodeIDs, [trip.id])
    }

    func testOfflineEpisodeActionsStayLocal() async throws {
        let services = testServices(discussion: "episodes")
        let app = AppModel(services: services)
        await app.load()
        try await waitUntilOffline(app)
        let fixtures = try XCTUnwrap(services.fixtures)
        let reply = try await app.readDiscussion { try await $0.thread(id: 3) }
        let episode = try XCTUnwrap(reply?.associations.last?.episode)
        app.bookmark(episode)
        app.enqueue(episode, next: true)
        app.toggle(episode)
        XCTAssertEqual(app.missingDownload?.id, episode.id)
        XCTAssertEqual(app.library.queue.episodeIDs, [episode.id])
        XCTAssertTrue(app.library.history.isEmpty)
        XCTAssertNil(app.downloads.localURL(for: episode))
        XCTAssertNil(app.downloads.progress(for: episode))
        app.authorizedLinks(using: fixtures.openURL)(Podcast.discussionURL(3))
        XCTAssertTrue(app.error?.contains("Turn off Offline mode") == true)
        XCTAssertEqual(fixtures.dispatched, [:])
        XCTAssertEqual(fixtures.blocked, [:])
    }

    func testBaselineFeedsStayIsolated() async throws {
        let services = testServices(mode: "baseline")
        let fixtures = try XCTUnwrap(services.fixtures)
        let shows = try BaselineFixture.shows()
        XCTAssertEqual(Set(shows.map(\.feed)).count, 324)
        XCTAssertEqual(Set(shows.map(\.id)).count, 324)
        let standIns = shows.filter { $0.id.hasPrefix("baseline-only-") }
        XCTAssertEqual(standIns.count, 6)
        XCTAssertTrue(shows.allSatisfy { $0.feed.host == "fixtures.invalid" && $0.artwork.host == "fixtures.invalid" })
        let show = try XCTUnwrap(shows.first { $0.id != "1050462261" })
        let results = try await FeedClient(fixtures: fixtures).episodes(for: show)
        XCTAssertEqual(results.map(\.showID), [show.id])
        XCTAssertEqual(fixtures.blocked, [:])
        let spy = FixtureServices(variant: fixtures.variant) { _ in }
        do {
            _ = try await spy.feed(from: URL(string: "https://fixtures.invalid/unknown.xml")!, response: .normal)
            XCTFail("Unexpected feed accepted")
        } catch FixtureServices.Service.feed {}
        XCTAssertEqual(spy.blocked, [.feed: 1])
    }

    func testLocalFeedsArtworkTransferAndPlayerItem() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let shows = try catalog()
        let client = FeedClient(fixtures: fixtures)
        let episodes = try await client.episodes(for: shows[0])
        XCTAssertEqual(episodes.map(\.title), ["Morning ferry"])
        let atom = try await client.episodes(for: shows[1])
        XCTAssertEqual(atom.map(\.title), ["Crossing the bay"])
        let cover = await ArtworkCache(services: services).image(for: shows[0])
        XCTAssertNotNil(cover)
        let episode = try XCTUnwrap(episodes.first)
        let file: URL
        let catalogData = try JSONEncoder().encode(shows)
        do {
            let (_, downloads) = try await openDownloads(services, catalog: catalogData)
            downloads.setTransfersAllowed(true)
            downloads.onError = { XCTFail($0) }
            downloads.start(episode)
            await downloads.waitForIdle()
            file = try XCTUnwrap(downloads.localURL(for: episode))
            XCTAssertEqual(file.deletingLastPathComponent(), services.downloadsDirectory)
        }
        let (_, downloads) = try await openDownloads(services, catalog: catalogData)
        XCTAssertEqual(downloads.localURL(for: episode), file)
        let (_, independent) = try await openDownloads(testServices(), catalog: catalogData)
        XCTAssertNil(independent.localURL(for: episode))

        let player = AVPlayer()
        let playback = Playback(player: player, services: services)
        defer { playback.pause() }
        playback.start(episode, show: shows[0], localURL: file, from: 0)
        XCTAssertTrue(player.isMuted)
        XCTAssertEqual((player.currentItem?.asset as? AVURLAsset)?.url.standardizedFileURL, file.standardizedFileURL)
        XCTAssertEqual(fixtures.blocked, [:])
    }

    func testMalformedOfflineSlowAndCancelledFeeds() async throws {
        let fixtures = try XCTUnwrap(testServices().fixtures)
        let show = try XCTUnwrap(catalog().first)
        do {
            _ = try await FeedClient(fixtures: fixtures, response: .malformed).episodes(for: show)
            XCTFail("Malformed XML parsed")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The publisher's podcast feed couldn’t be read.")
        }
        do {
            let offline = testServices(feed: "offline")
            _ = try await FeedClient(policy: offline.policy, fixtures: offline.fixtures).episodes(for: show)
            XCTFail("Offline request succeeded")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        let start = ContinuousClock.now
        _ = try await FeedClient(fixtures: fixtures, response: .slow(.milliseconds(50))).episodes(for: show)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(50))
        let task = Task {
            try await FeedClient(fixtures: fixtures, response: .slow(.seconds(10))).episodes(for: show)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled feed completed")
        } catch is CancellationError {}
        XCTAssertEqual(fixtures.blocked, [:])
    }

    func testTripPreviewAndCachedArtworkNeverDispatchBeforeExplicitDownloads() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let app = AppModel(services: services)
        await app.load()
        let show = try XCTUnwrap(app.shows["1050462261"])
        let items = FixtureServices.tripEpisodes(count: 20, showID: show.id)
        for episode in items { app.enqueue(episode, next: false) }
        let cover = await app.artwork.cachedCover(show)
        XCTAssertNil(cover)
        XCTAssertEqual(app.tripSummary(items).missing, items)
        XCTAssertEqual(fixtures.dispatched, [:])
        XCTAssertTrue(fixtures.transfers.isEmpty)
        XCTAssertTrue(app.downloads.manifest.isEmpty)
        XCTAssertNil(app.pendingStart)
        XCTAssertTrue(app.policy.allowsNetwork)

        for (index, episode) in items.enumerated() {
            app.download(episode)
            await app.downloads.waitForIdle()
            let summary = app.tripSummary(items)
            XCTAssertEqual(summary.ready, Array(items.prefix(index + 1)))
            XCTAssertEqual(summary.missing, Array(items.dropFirst(index + 1)))
            XCTAssertEqual(fixtures.dispatched[.backgroundTransfer], index + 1)
        }
        await app.checkpoint()
    }

    func testListingRecoveryRequiresCurrentConfirmationAtDispatch() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let app = AppModel(services: services)
        await app.load()
        let seed = try await EpisodeRepository.Seed.bundled(services: services)
        let episode = try XCTUnwrap(seed?.episodes.first)
        app.setOffline(true)
        app.download(episode)
        app.confirmDownload(episode) // Still stopping.
        try await waitUntilOffline(app)
        app.dismissPlaybackFailure()
        app.confirmDownload(episode) // Dismissed.
        await app.downloads.waitForIdle()
        XCTAssertEqual(app.policy.state, .offline)
        XCTAssertTrue(app.downloads.manifest.isEmpty)
        XCTAssertEqual(fixtures.dispatched, [:])

        app.download(episode)
        app.confirmDownload(episode)
        app.setOffline(true) // Permission withdrawn before the transfer can run.
        try await waitUntilOffline(app)
        XCTAssertEqual(fixtures.dispatched, [:])
        XCTAssertNil(app.downloads.localURL(for: episode))
        XCTAssertTrue(app.library.history.isEmpty)
        XCTAssertTrue(app.library.queue.episodeIDs.isEmpty)
    }

    func testQueuedRecoveryVerifiesOnlyRequestedFileBeforeExplicitPlay() async throws {
        let services = testServices()
        let fixtures = try XCTUnwrap(services.fixtures)
        let app = AppModel(services: services)
        await app.load()
        let items = try await preparePlayback(app)
        let episode = items[1]
        app.downloads.remove(episode)
        await app.downloads.waitForIdle()
        let prior = app.library
        let transfers = fixtures.dispatched[.backgroundTransfer, default: 0]
        app.download(episode)
        app.confirmDownload(items[2])
        XCTAssertEqual(app.policy.state, .offline)
        XCTAssertEqual(app.missingDownload, episode)
        app.confirmDownload(episode)
        app.confirmDownload(episode)
        await app.checkpoint()
        XCTAssertNotNil(app.downloads.verifiedMedia(for: episode))
        XCTAssertEqual(fixtures.dispatched[.backgroundTransfer], transfers + 1)
        XCTAssertNil(fixtures.dispatched[.playerItem])
        XCTAssertNil(app.pendingStart)
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(app.player.position, 9)
        XCTAssertEqual(app.player.episode, items[0])
        XCTAssertEqual(app.library.queue, prior.queue)
        XCTAssertEqual(app.library.history, prior.history)

        app.toggle(episode, localOnly: true)
        XCTAssertEqual(app.library.queue, prior.queue)
        XCTAssertEqual(app.library.history, prior.history)
        try await waitForPlayback(app.player)
        app.player.pause()
        XCTAssertEqual(app.library.queue.episodeIDs, [items[2].id])
        XCTAssertEqual(app.library.history, [episode, items[0]])
        XCTAssertNil(fixtures.dispatched[.playerItem])
    }

    func testFlightGuardRejectsFixtureRequest() throws {
        // Let this one denial return instead of terminating the app under test.
        let spy = FixtureServices(forbidRequests: true) { _ in }
        let url = URL(string: "https://fixtures.invalid/clip.m4a")!
        XCTAssertThrowsError(try spy.audio(from: url, for: .backgroundTransfer)) {
            XCTAssertEqual($0 as? FixtureServices.Service, .backgroundTransfer)
        }
        XCTAssertEqual(spy.blocked, [.backgroundTransfer: 1])
    }

    func testEveryOutboundPathIsBlockedBeforeDispatch() async throws {
        var services = testServices()
        let spy = FixtureServices { _ in }
        services.fixtures = spy
        let url = URL(string: "https://forbidden.invalid/never-send")!
        let show = Podcast(id: "blocked", title: "", author: "", artwork: url, feed: url,
                           category: "", commentID: 50876124)
        let episode = Episode(id: "blocked", showID: show.id, title: "", summary: "",
                              audioURL: url, published: nil, duration: 0)
        do {
            _ = try await FeedClient(fixtures: spy).episodes(for: show)
            XCTFail("Unexpected feed")
        } catch let service as FixtureServices.Service {
            XCTAssertEqual(service, .feed)
        }
        XCTAssertThrowsError(try spy.transcript(from: url)) { error in
            XCTAssertEqual(error as? FixtureServices.Service, .transcript)
        }
        let image = await ArtworkCache(services: services).image(for: show)
        XCTAssertNil(image)
        let (_, transfers) = try await openDownloads(services, catalog: JSONEncoder().encode([show]))
        transfers.setTransfersAllowed(true)
        var errorMessage: String?
        transfers.onError = { errorMessage = $0 }
        transfers.start(episode)
        await transfers.waitForIdle()
        XCTAssertEqual(errorMessage, FixtureServices.Service.backgroundTransfer.localizedDescription)
        XCTAssertNil(transfers.progress(for: episode))
        XCTAssertNil(transfers.localURL(for: episode))

        let avPlayer = AVPlayer()
        let playback = Playback(player: avPlayer, services: services)
        playback.onError = { errorMessage = $0 }
        playback.start(episode, show: show, localURL: nil, from: 0)
        XCTAssertEqual(errorMessage, FixtureServices.Service.playerItem.localizedDescription)
        XCTAssertNil(avPlayer.currentItem)
        XCTAssertFalse(playback.isPlaying)
        spy.openURL(url) { accepted in XCTAssertFalse(accepted) }
        XCTAssertEqual(spy.blocked, Dictionary(uniqueKeysWithValues: FixtureServices.Service.allCases.map { ($0, 1) }))
    }
}
#endif
