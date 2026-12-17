import AVFoundation
import Relate
import XCTest
@testable import RelatedPodcasts

final class IndexJobTests: EpisodeFixtureTests {
    private func note(_ id: String, _ text: String = "Snowy harbor with ships") -> Episode {
        Episode(id: id, showID: show, title: "Local radio", summary: text,
                audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!, published: nil, duration: 30)
    }

    private func fill(_ url: URL) async throws -> LibraryStore {
        let store = try await LibraryStore.open(at: url)
        _ = try await store.load(catalog: catalog())
        let episodes = ["a", "b", "c", "d", "e"].map { note($0) }
        try await EpisodeRepository(store: store).importSeed(seed(episodes))
        var library = Library()
        library.remember(episodes[4])
        library.records["e"]?.saved = true
        try await store.save(library, replacing: Library())
        try await SearchRepository(store: store).prepare()
        return store
    }

    private func finish(_ job: IndexJob, _ start: IndexProgress) async throws -> IndexProgress {
        var current = start
        for _ in 0..<30 where !current.complete {
            current = try await job.advance(current)
            let used = try await job.store.db.read { try IndexJob.usage(in: $0) }
            XCTAssertLessThanOrEqual(used.passages, job.cap)
        }
        XCTAssertTrue(current.complete)
        return current
    }

    private func search(_ store: LibraryStore, _ term: String = "harbor") async throws -> [String] {
        try await SearchRepository(store: store).search(term).episodes.map(\.id)
    }

    func testInterruptedDuplicateDeliveryAndTwoReopensMatchCleanRun() async throws {
        let url = try temporaryStore()
        let clean = try await fill(temporaryStore())
        func start(_ job: IndexJob) async throws -> IndexProgress {
            try await job.start(selected: ["d"], manual: ["c"], pinned: ["b"])
        }
        let reference = IndexJob(store: clean, cap: 4)
        _ = try await finish(reference, start(reference))
        let expected = try await search(clean)
        XCTAssertEqual(Set(expected), ["a", "b", "c", "d", "e"])
        do {
            let store = try await fill(url)
            let job = IndexJob(store: store, cap: 4, batchSize: 1)
            let first = try await job.advance(start(job))
            let staged = try await job.advance(first)
            XCTAssertEqual(staged.cursor, 1)
            let duplicate = try await job.advance(first)
            XCTAssertEqual(staged, duplicate)
            let row = try await store.db.read("""
                MATCH (s:Player), (d:Passage) RETURN d.sourceID AS source, s.notesRevision AS active
                """).single()
            XCTAssertEqual(try row.get("source", as: String.self), "d")
            XCTAssertNil(try row.get("active", as: String?.self))
            let available = try await search(store)
            XCTAssertEqual(Set(available), Set(expected))
            try await store.checkpoint()
        }
        for reopen in 1...2 {
            let store = try await LibraryStore.open(at: url)
            try await SearchRepository(store: store).prepare()
            let job = IndexJob(store: store, cap: 4, batchSize: 1)
            if reopen == 1 {
                let resumed = try await job.resume()
                XCTAssertEqual(resumed.cursor, 1)
                XCTAssertEqual(resumed.attempts, 2)
                _ = try await finish(job, resumed)
            }
            let actual = try await search(store)
            XCTAssertEqual(actual, expected)
            let rows = try await store.db.read("""
                MATCH (s:Player), (e:Episode)-[:HAS_PASSAGE]->(d:Passage)
                WHERE s.notesRevision = d.revision AND e.searchNotesV1 = ''
                RETURN d.sourceID AS source, d.id AS id, d.ordinal AS ordinal, d.sourceHash AS hash, d.language AS language
                ORDER BY source
                """)
            XCTAssertEqual(try rows.map { try $0.get("source", as: String.self) }, ["b", "c", "d", "e"])
            for row in rows {
                XCTAssertEqual(try row.get("ordinal", as: Int.self), 0)
                XCTAssertEqual(try row.get("hash", as: String.self), Data(note("e").summary.utf8).sha256Hex)
                XCTAssertFalse(try row.get("language", as: String.self).isEmpty)
                XCTAssertEqual(try row.get("id", as: String.self), "notes:\(try row.get("source", as: String.self)):0")
            }
            try await store.checkpoint()
        }
    }

    func testSharedCapIncludesOtherStagesEvenWithoutReadyAudio() async throws {
        let store = try await fill(temporaryStore())
        XCTAssertEqual(IndexJob(store: store, cap: 12_000).cap, 10_000)
        try await store.db.write("CREATE (:Passage {kind:'transcript', textBytes:101, revision:'staging'})")
        let job = IndexJob(store: store, cap: 2, batchSize: 1)
        let planned = try await job.start(selected: [], manual: [], pinned: [])
        XCTAssertEqual(planned.total, 1)
        _ = try await finish(job, planned)
        let usage = try await store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(usage.passages, 2)
        XCTAssertEqual(usage.textBytes, 101 + note("e").summary.utf8.count)
        let saved = try await store.db.read("""
            MATCH (s:Player), (e:Episode)-[:HAS_PASSAGE]->(d:Passage)
            WHERE d.revision = s.notesRevision RETURN e.id AS id, coalesce(e.downloaded, false) AS audio
            """).single()
        XCTAssertEqual(try saved.get("id", as: String.self), "e")
        XCTAssertFalse(try saved.get("audio", as: Bool.self))
        // Correcting only the title must not repopulate the retired note field.
        let corrected = try await store.db.write("""
            MATCH (e:Episode {id:'e'}) SET e.title = 'Changed title'
            \(SearchRepository.indexEpisode) RETURN e.searchNotesV1 AS fallback
            """).single()
        XCTAssertEqual(try corrected.get("fallback", as: String.self), "")
        let none = IndexJob(store: store, cap: 1)
        let empty = try await none.start(selected: [], manual: [], pinned: [])
        XCTAssertEqual(empty.total, 0)
        _ = try await finish(none, empty)
        let fallback = try await search(store)
        XCTAssertEqual(Set(fallback), ["a", "b", "c", "d", "e"])
    }

    func testOtherPassageKindCannotSuppressNotesBackfill() async throws {
        let store = try await fill(temporaryStore())
        let job = IndexJob(store: store, cap: 1)
        _ = try await finish(job, job.start(selected: ["e"], manual: [], pinned: []))
        // A transcript can match both the text and revision without supplying a notes hit.
        try await store.db.write("MATCH (d:Passage {sourceID:'e'}) SET d.kind = 'transcript'")
        try await SearchRepository(store: store).prepare()
        let matches = try await search(store)
        XCTAssertTrue(matches.contains("e"))
    }

    func testRebuildCorrectionDeletionAndMissingDerivedData() async throws {
        let store = try await fill(temporaryStore())
        let job = IndexJob(store: store, cap: 2, batchSize: 1)
        func plan() async throws -> IndexProgress {
            try await job.start(selected: ["a"], manual: [], pinned: [])
        }
        let first = try await finish(job, plan())
        let searcher = SearchRepository(store: store)
        let firstPage = try await searcher.search("harbor", limit: 1)
        let oldCursor = try XCTUnwrap(firstPage.next)
        let replacement = try await plan()
        let reclaim = try await job.advance(replacement)
        let during = try await search(store)
        XCTAssertEqual(Set(during), ["a", "b", "c", "d", "e"])
        let second = try await finish(job, reclaim)
        XCTAssertNotEqual(first.revision, second.revision)
        do {
            _ = try await searcher.search("harbor", after: oldCursor)
            XCTFail("A change in rank must expire the old window.")
        } catch is EpisodeRepository.ExpiredCursor {}

        try await store.db.write("MATCH (d:Passage {sourceID:'e'}) DETACH DELETE d")
        try await searcher.prepare()
        let repaired = try await search(store)
        XCTAssertEqual(Set(repaired), Set(during))
        let (shows, _) = try await store.load(catalog: catalog())
        let publisher = try XCTUnwrap(shows.first { $0.id == show })
        let repo = EpisodeRepository(store: store)
        let changed = try await repo.publish([note("a", "Coastal lantern")], for: publisher, status: .init())
        let oldHits = try await search(store)
        XCTAssertFalse(oldHits.contains("a"))
        let newHits = try await search(store, "lantern")
        XCTAssertEqual(newHits, ["a"])

        let reclaimed = try await job.advance(plan())
        XCTAssertEqual(reclaimed.stage, .reclaim)
        let draft = try await job.advance(reclaimed)
        XCTAssertEqual(draft.stage, .notes)
        let staging = try await job.advance(draft)
        XCTAssertEqual(staging.cursor, 1)
        let corrected = try await repo.publish([note("a", "Orchard")], for: publisher, status: changed.status)
        do {
            _ = try await job.advance(staging)
            XCTFail("A corrected source cannot publish an old draft.")
        } catch is IndexJob.ChangedSource {}
        let stale = try await search(store, "lantern")
        XCTAssertTrue(stale.isEmpty)
        _ = try await finish(job, plan())
        let updated = try await search(store, "orchard")
        XCTAssertEqual(updated, ["a"])
        let trimmed = try await repo.publish((0..<100).map { episode("new\($0)") }, for: publisher,
                                              status: corrected.status)
        XCTAssertTrue(trimmed.removed.contains("a"))
        let afterTrim = try await search(store, "orchard")
        XCTAssertTrue(afterTrim.isEmpty)
        _ = try await finish(job, plan())
        let counts = try await store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(counts, IndexJob.Usage(passages: 1, textBytes: note("e").summary.utf8.count))
    }

    #if DEBUG
    // Trigger the same cooperative task cancellation as background expiration
    // just after a real write commits, before the next unit of work.
    struct Expiring: IndexStage {
        let job: IndexJob
        var stage: IndexProgress.Stage = .notes
        func advance(_ progress: IndexProgress) async throws -> IndexProgress {
            let next = try await job.advance(progress)
            let count = stage == .embeddings ? next.vectorCursor : next.cursor
            if progress.stage == stage && count == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            return next
        }
    }

    @MainActor
    func testExpirationAndPressureKeepVerifiedAudioAndListenerState() async throws {
        XCTAssertNotNil(AppModel.indexPause(playing: false, lowPower: true, thermal: .nominal))
        XCTAssertNotNil(AppModel.indexPause(playing: false, lowPower: false, thermal: .serious))
        XCTAssertNotNil(AppModel.indexPause(playing: false, lowPower: false, thermal: .critical))
        let services = offlineServices()
        let transport = AVPlayer()
        let app = AppModel(services: services, playback: Playback(player: transport, services: services))
        await app.load()
        let store = try XCTUnwrap(app.search?.store)
        let first = note("one"), second = note("two")
        app.createPlaylist("Test", episode: first)
        app.add([second], to: try XCTUnwrap(app.library.playlists.first?.id))
        app.enqueue(second, next: false)
        app.enqueue(first, next: false)
        app.library.records[first.id]?.position = 5
        await app.prepareTrip(.playlist("queue"), episodes: [second, first])
        app.setOffline(true)
        try await waitUntilOffline(app)
        await app.checkpoint()
        let before = app.library
        let manifest = app.downloads.manifest
        XCTAssertEqual(app.tripSummary([first, second]).ready.count, 2)
        let job = IndexJob(store: store, batchSize: 1)
        app.indexProgress = try await job.start(selected: [second.id], manual: [], pinned: [first.id])
        let start = ContinuousClock.now
        let task = Task { try await app.runIndex(Expiring(job: job)) }
        do {
            try await task.value
            XCTFail("Expiration must stop the runner.")
        } catch is CancellationError {}
        let duration = start.duration(to: .now)
        let interrupted = try await job.progress()
        XCTAssertEqual(interrupted?.cursor, 1)
        app.stopNotes()
        await app.indexWork?.value
        let stopped = try await job.progress()
        XCTAssertEqual(stopped?.stopped, true)
        XCTAssertEqual(before, app.library)
        XCTAssertEqual(app.downloads.manifest, manifest)
        XCTAssertNotNil(app.downloads.localURL(for: first))
        XCTAssertTrue(app.play(first))
        try await waitForPlayback(app.player)
        let position = transport.currentTime().seconds
        let baseline = ContinuousClock.now
        try await Task.sleep(for: .seconds(1))
        let from = transport.currentTime().seconds
        let paused = ContinuousClock.now
        await app.prepareNotes()?.value
        XCTAssertEqual(app.indexMessage, "Paused during playback.")
        XCTAssertEqual(app.indexProgress?.cursor, 1)
        try await Task.sleep(for: .seconds(1))
        let to = transport.currentTime().seconds
        let end = ContinuousClock.now
        XCTAssertGreaterThan(to, from)
        XCTAssertTrue(app.player.isPlaying)
        app.player.pause()
        await app.prepareNotes()?.value
        XCTAssertEqual(app.indexProgress?.complete, true)
        let usage = try await store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(usage.passages, 2)
        XCTAssertEqual(services.fixtures?.dispatched[.playerItem], nil)
        var stats = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &stats), 0)
        print("Index sample: first commit through expiration \(duration), \(usage.passages) passages, " +
              "\(usage.textBytes) text bytes, process peak RSS \(stats.ru_maxrss) bytes, " +
              "local advance \(from - position) s in \(baseline.duration(to: paused)), " +
              "during preparation request \(to - from) s in \(paused.duration(to: end))")
    }
    #endif
}
