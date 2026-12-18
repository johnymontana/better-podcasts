#if DEBUG
import XCTest
@testable import RelatedPodcasts

@MainActor
final class TripDraftTests: TripTestCase {
    private func preview(_ items: [Episode], limit: Int, in app: AppModel) throws -> TripSelection {
        let window = TripWindow(showID: first.showID, limit: limit, publication: try XCTUnwrap(app.listingVersion))
        return TripSelection(source: .preview(window), episodes: items)
    }

    func testRecordingCorrectionInvalidatesReviewAndPendingTransfer() async throws {
        let services = offlineServices()
        let capacity = HeldCapacity()
        let app = AppModel(services: services, capacity: { await capacity.check() })
        await app.load()
        app.enqueue(first, next: false)
        guard case .ready(let selection) = app.tripDraft.state(in: app) else { return XCTFail("Missing queue") }
        let confirm = app.tripDraft.preparation(for: selection, in: app)
        let correction = Episode(id: first.id, showID: first.showID, title: first.title, summary: "",
                                 audioURL: URL(string: "https://fixtures.invalid/revised.m4a")!,
                                 published: first.published, duration: first.duration)
        app.library.records[first.id]?.episode = correction
        await confirm()
        XCTAssertNotNil(app.error)
        XCTAssertNil(app.library.trip(queue))
        app.error = nil
        app.library.records[first.id]?.episode = first
        capacity.armed = true
        let operation = Task { await confirm() }
        defer { capacity.release() }
        guard try await waitUntil("Missing capacity check", { capacity.calls == 1 }) else { return }
        app.library.records[first.id]?.episode = correction
        capacity.release()
        await operation.value
        XCTAssertNil(services.fixtures?.dispatched[.backgroundTransfer])
        XCTAssertFalse(app.isPreparingTrip(queue))
        await app.checkpoint()
    }

    func testWindowSizeChangeBeforeReviewRejectsPreviousPreview() async throws {
        let app = await open(offlineServices())
        let draft = TripDraft(choice: .show(first.showID))
        draft.window = 1
        let request = draft.request(in: app)
        await draft.load(request, in: app, policy: .cachedOnly)
        guard case .ready(let single) = draft.state(in: app) else { return XCTFail("Missing preview") }
        XCTAssertEqual(single.episodes.count, 1)
        draft.window = 2
        guard case .loading = draft.state(in: app) else { return XCTFail("Stale preview visible") }
        await draft.preparation(for: single, in: app)()
        XCTAssertNotNil(app.error)
        XCTAssertNil(app.library.trip(.show(first.showID)))
        await draft.load(request, in: app, policy: .cachedOnly)
        guard case .loading = draft.state(in: app) else { return XCTFail("Old request became current") }
        await draft.load(draft.request(in: app), in: app, policy: .cachedOnly)
        XCTAssertFalse(try XCTUnwrap(draft.state(in: app).selection).episodes.isEmpty)
    }

    func testShowPreviewExpiresBeforeOpeningTheConfirmation() async throws {
        let services = offlineServices()
        let app = await open(services)
        let repository = try XCTUnwrap(app.episodes)
        let show = try XCTUnwrap(app.shows[first.showID])
        let old = try await app.tripWindow(for: show, limit: 1, policy: .cachedOnly)
        let prior = try XCTUnwrap(old.episodes.first)
        let newest = Episode(id: second.id, showID: show.id, title: second.title, summary: "",
                             audioURL: second.audioURL, published: (prior.published ?? .now).addingTimeInterval(60),
                             duration: 60)
        _ = try await repository.publish([newest], for: show, status: FeedStatus(checked: .now))
        let draft = TripDraft(choice: .show(show.id))
        draft.window = 1
        let stale = draft.preparation(for: old, in: app)
        await stale()
        XCTAssertNotNil(app.error)
        XCTAssertTrue(app.library.trips.isEmpty)
        XCTAssertEqual(draft.window, 1)
        XCTAssertNil(services.fixtures?.dispatched[.backgroundTransfer])
        let fresh = try await app.tripWindow(for: show, limit: 1, policy: .cachedOnly)
        XCTAssertEqual(fresh.episodes.map(\.id), [second.id])
    }

    func testFailedShowReplacementRetainsTheDraftAndPriorPin() async throws {
        let services = offlineServices()
        let app = await open(services)
        let pin = DownloadManifest.Pin.show(first.showID)
        app.createPlaylist("Existing")
        await app.prepareTrip(pin, episodes: [first], window: 1)
        await app.checkpoint()
        let previous = try XCTUnwrap(app.library.trip(pin))
        let draft = TripDraft(choice: pin)
        draft.window = 2
        let selection = try preview([first, second], limit: 2, in: app)
        let confirm = draft.preparation(for: selection, in: app)
        let store = try XCTUnwrap(app.episodes?.store)
        try await store.db.write("CREATE CONSTRAINT fail_name FOR (l:Playlist) REQUIRE l.name IS UNIQUE")
        // Coalesce the duplicate name with the pin replacement so the transaction rolls back.
        app.createPlaylist("Existing")
        await confirm()
        await app.checkpoint()
        XCTAssertTrue(app.saveFailed)
        XCTAssertEqual(app.library.trip(pin), previous)
        XCTAssertEqual(draft.window, 2)
        XCTAssertFalse(app.isPreparingTrip(pin))
        XCTAssertNil(app.downloads.localURL(for: second))
        try await store.db.write("DROP CONSTRAINT fail_name")
        app.resolveSaveFailure(retry: false)
        await confirm()
        XCTAssertNil(draft.window)
        XCTAssertEqual(app.library.trip(pin)?.window, 2)
    }

    func testOfflineSwitchKeepsTheLoadedPreviewVisible() async throws {
        let app = await open(offlineServices())
        let draft = TripDraft(choice: .show(first.showID))
        await draft.load(draft.request(in: app), in: app, policy: .cachedOnly)
        let selection = try XCTUnwrap(draft.state(in: app).selection)
        XCTAssertFalse(selection.episodes.isEmpty)
        app.setOffline(true)
        try await waitUntilOffline(app)
        XCTAssertEqual(draft.state(in: app).selection, selection)
        app.setOffline(false)
        XCTAssertEqual(draft.state(in: app).selection, selection)
    }

    func testCancelledRetryDoesNotAuthorizeAnotherPublisherRequestOnReturn() async throws {
        var services = offlineServices()
        services.fixtures = FixtureServices(variant: .init(environment: ["BP_TEST_FEED": "hanging"]))
        let app = await open(services)
        let draft = app.tripDraft
        draft.choice = .show("394775318")
        await draft.load(draft.request(in: app), in: app, policy: .cachedOnly)
        XCTAssertTrue(try XCTUnwrap(draft.state(in: app).selection).episodes.isEmpty)
        draft.retry()
        let refresh = Task { await draft.load(draft.request(in: app), in: app, policy: .cachedOnly) }
        defer { refresh.cancel() }
        guard try await waitUntil("Expected one feed request", { services.fixtures?.dispatched[.feed] == 1 }) else { return }
        refresh.cancel()
        await refresh.value
        guard case .loading = draft.state(in: app) else { return XCTFail("Cancelled read installed a result") }
        await draft.load(draft.request(in: app), in: app, policy: .cachedOnly)
        XCTAssertTrue(try XCTUnwrap(draft.state(in: app).selection).episodes.isEmpty)
        XCTAssertEqual(services.fixtures?.dispatched[.feed], 1)
    }

    func testFailedPreviewRetryDoesNotExposeStaleEpisodesOrRepeatRequests() async throws {
        var services = offlineServices()
        services.fixtures = FixtureServices(variant: .init(environment: ["BP_TEST_FEED": "offline"]))
        let app = await open(services)
        let draft = TripDraft(choice: .show(first.showID))
        await draft.load(draft.request(in: app), in: app, policy: .cachedOnly)
        XCTAssertFalse(try XCTUnwrap(draft.state(in: app).selection).episodes.isEmpty)
        draft.choice = .show("394775318")
        await draft.load(draft.request(in: app), in: app, policy: .cachedOnly)
        XCTAssertTrue(try XCTUnwrap(draft.state(in: app).selection).episodes.isEmpty)
        XCTAssertNil(services.fixtures?.dispatched[.feed])
        draft.retry()
        let request = draft.request(in: app)
        await draft.load(request, in: app, policy: .cachedOnly)
        guard case .failed(let message) = draft.state(in: app) else { return XCTFail("Missing failure") }
        XCTAssertFalse(message.isEmpty)
        XCTAssertNil(draft.state(in: app).selection)
        await draft.load(request, in: app, policy: .cachedOnly)
        XCTAssertEqual(services.fixtures?.dispatched[.feed], 1)
    }

    func testFailedRefreshDoesNotReportAnEmptyWindow() async throws {
        var services = offlineServices()
        services.fixtures = FixtureServices(variant: .init(environment: ["BP_TEST_FEED": "offline"]))
        let app = await open(services)
        let show = try XCTUnwrap(app.shows["394775318"])
        let local = try await app.tripWindow(for: show, limit: 2, policy: .cachedOnly)
        XCTAssertTrue(local.episodes.isEmpty)
        do {
            _ = try await app.tripWindow(for: show, limit: 2, policy: .refreshIfEmpty)
            XCTFail("A failed publisher refresh cannot confirm an empty show")
        } catch let failure as AppModel.TripRefreshFailure {
            XCTAssertFalse(failure.message.isEmpty)
        }
        XCTAssertEqual(services.fixtures?.dispatched[.feed], 1)
    }

    func testReviewRejectsEditsIncludingReturningToSameSelectionAndWindow() async throws {
        let services = offlineServices()
        let app = await open(services)
        let draft = app.tripDraft
        let show = DownloadManifest.Pin.show(first.showID)
        app.enqueue(first, next: false)
        XCTAssertEqual(draft.pin(in: app.library), queue)
        let original = draft.preparation(for: .init(source: .playlist(app.library.queue), episodes: [first]), in: app)
        app.tripDraft.choice = show
        app.tripDraft.choice = nil
        await original()
        XCTAssertNotNil(app.error)
        XCTAssertTrue(app.library.trips.isEmpty)

        app.error = nil
        app.tripDraft.choice = queue
        XCTAssertEqual(draft.pin(in: app.library), queue)
        let explicit = draft.preparation(for: .init(source: .playlist(app.library.queue), episodes: [first]), in: app)
        app.enqueue(second, next: false)
        await explicit()
        XCTAssertNotNil(app.error)
        XCTAssertTrue(app.library.trips.isEmpty)

        app.error = nil
        app.tripDraft.choice = show
        draft.window = 2
        let pendingPreview = draft.preparation(
            for: try preview([first, second], limit: 2, in: app), in: app
        )
        draft.window = 1
        draft.window = 2
        await pendingPreview()
        XCTAssertNotNil(app.error)
        XCTAssertEqual(draft.window, 2)
        XCTAssertTrue(app.library.trips.isEmpty)

        app.error = nil
        let beforeRefresh = draft.preparation(
            for: try preview([first], limit: 2, in: app), in: app
        )
        _ = try await app.refresh(XCTUnwrap(app.shows[first.showID]), manual: true)
        await beforeRefresh()
        XCTAssertNotNil(app.error)
        XCTAssertTrue(app.library.trips.isEmpty)

        app.error = nil
        let beforeOtherConfirmation = draft.preparation(
            for: try preview([first, second], limit: 2, in: app), in: app
        )
        app.setOffline(true)
        try await waitUntilOffline(app)
        await app.prepareTrip(show, episodes: [second], window: 1)
        await beforeOtherConfirmation()
        XCTAssertNotNil(app.error)
        XCTAssertEqual(app.library.trip(show)?.episodeIDs, [second.id])
        XCTAssertEqual(draft.window, 2)
        XCTAssertNil(services.fixtures?.dispatched[.backgroundTransfer])
        await app.checkpoint()
    }

    func testConfirmedJobKeepsNewerDraftAndIndependentSheetWindow() async throws {
        for changeSelection in [false, true] {
            let services = offlineServices()
            let capacity = HeldCapacity()
            let app = AppModel(services: services, capacity: { await capacity.check() })
            await app.load()
            capacity.armed = true
            let show = DownloadManifest.Pin.show(first.showID)
            let sheet = TripDraft(choice: show)
            sheet.window = 2
            let shared = app.tripDraft
            app.tripDraft.choice = show
            shared.window = 1
            let start = shared.preparation(
                for: try preview([first], limit: 1, in: app), in: app
            )
            let operation = Task { await start() }
            defer { capacity.release() }
            guard try await waitUntil("Capacity check never started", { capacity.calls == 1 }) else { return }
            if changeSelection {
                app.tripDraft.choice = queue
                XCTAssertNil(shared.window)
                app.tripDraft.choice = show
            } else {
                shared.window = 3
            }
            shared.window = 1
            XCTAssertTrue(app.isPreparingTrip(show))
            capacity.release()
            await operation.value
            XCTAssertEqual(shared.window, 1)
            XCTAssertEqual(sheet.window, 2)
            XCTAssertEqual(app.library.trip(show)?.window, 1)
            XCTAssertNotNil(app.downloads.localURL(for: first))

            let confirmSheet = sheet.preparation(
                for: try preview([first, second], limit: 2, in: app), in: app
            )
            app.tripDraft.choice = queue
            await confirmSheet()
            XCTAssertNil(app.error)
            XCTAssertNil(sheet.window)
            XCTAssertEqual(app.library.trip(show)?.window, 2)
            XCTAssertEqual(app.tripDraft.choice, queue)
            XCTAssertNotNil(app.downloads.localURL(for: second))
        }
    }

    func testEmptyWindowPoliciesRespectOfflineAndExplicitRetry() async throws {
        let services = offlineServices()
        let app = await open(services)
        let show = try XCTUnwrap(app.shows["394775318"])
        app.setOffline(true)
        try await waitUntilOffline(app)
        for policy in [AppModel.EmptyWindowPolicy.cachedOnly, .refreshIfEmpty] {
            let page = try await app.tripWindow(for: show, limit: 1, policy: policy).episodes
            XCTAssertTrue(page.isEmpty)
        }
        app.setOffline(false)
        let shortcut = try await app.tripWindow(for: show, limit: 1, policy: .cachedOnly).episodes
        XCTAssertTrue(shortcut.isEmpty)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        let retry = try await app.tripWindow(for: show, limit: 1, policy: .refreshIfEmpty).episodes
        XCTAssertEqual(retry.count, 1)
        let cached = try await app.tripWindow(for: show, limit: 1, policy: .cachedOnly).episodes
        XCTAssertEqual(cached, retry)
        XCTAssertEqual(services.fixtures?.dispatched[.feed], 1)
    }
}
#endif
