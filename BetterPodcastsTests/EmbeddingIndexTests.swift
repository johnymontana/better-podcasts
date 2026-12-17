#if DEBUG
import NaturalLanguage
import Relate
import XCTest
@testable import RelatedPodcasts

actor KnownEmbeddings: EmbeddingProvider {
    enum Fault { case missing, wrongWidth, zero, invalid, failure }
    let revision: Int
    let fault: Fault?
    private(set) var inputs: [String] = []

    init(revision: Int = 1, fault: Fault? = nil) {
        self.revision = revision
        self.fault = fault
    }

    func space(for language: String) -> EmbeddingSpace? {
        guard fault != .missing, language == "en" else { return nil }
        return EmbeddingSpace(encoder: "test", revision: revision, language: language, width: 512,
                              tokenizer: "fixture", pooling: "fixture", preprocessing: "NFC-v1")
    }

    func vector(for text: String, in space: EmbeddingSpace) throws -> [Float]? {
        inputs.append(text)
        var coordinates = [Float](repeating: 0, count: space.width)
        switch fault {
        case .wrongWidth: return [1]
        case .zero: break
        case .invalid: coordinates[0] = .nan
        case .failure: throw CocoaError(.fileReadUnknown)
        case .missing: XCTFail("Missing locale must bypass inference")
        case nil:
            if text.contains("debit") || text == "payment networks" {
                coordinates[0] = 1
            } else {
                coordinates[1] = 1
            }
        }
        return coordinates
    }
}

final class EmbeddingIndexTests: EpisodeFixtureTests {
    private func note(_ id: String, _ text: String = "The banks are processing debit card transactions.") -> Episode {
        Episode(id: id, showID: show, title: "A report", summary: text,
                audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!, published: nil, duration: 30)
    }

    private let crossing = "The ferry is sailing from one island to another."

    private func stage(_ job: IndexJob, from progress: IndexProgress, until stage: IndexProgress.Stage = .ready) async throws -> IndexProgress {
        var current = progress
        for _ in 0..<50 where current.stage != stage {
            current = try await job.advance(current)
            let count = try await job.store.db.read("MATCH (v:EnglishVector) RETURN count(v) AS n").single().get("n", as: Int.self)
            XCTAssertLessThanOrEqual(count, job.cap)
        }
        XCTAssertEqual(current.stage, stage)
        return current
    }

    func testRebuildAfterTwoReopensPreservesStateAndIndex() async throws {
        let url = try temporaryStore()
        let provider = KnownEmbeddings()
        let old = KnownEmbeddings(revision: 0)
        let bank = note("bank"), ferry = note("ferry", crossing)
        var saved = Library()
        saved.remember(bank)
        saved.remember(ferry)
        saved.queue.episodeIDs = [ferry.id, bank.id]
        saved.records[bank.id]?.position = 8.25
        saved.records[bank.id]?.saved = true
        saved.currentID = bank.id
        saved.rate = 1.5
        let pin = DownloadManifest(state: .pending, pins: [.manual], taskID: 42)
        do {
            let store = try await LibraryStore.open(at: url, embeddings: true)
            _ = try await store.load(catalog: catalog())
            try await store.save(saved, replacing: Library())
            try await store.saveDownload(pin, for: bank)
            try await SearchRepository(store: store).prepare()
            let previous = IndexJob(store: store, cap: 4, embeddings: old)
            _ = try await stage(previous, from: previous.start(selected: [], manual: [], pinned: []))
            let incompatible = try await store.embeddingScores("payment networks", language: "en", using: provider)
            XCTAssertTrue(incompatible.isEmpty)
            let job = IndexJob(store: store, cap: 3, batchSize: 1, embeddings: provider)
            let initial = try await job.start(selected: [ferry.id], manual: [bank.id], pinned: [])
            let first = try await stage(job, from: initial, until: .embeddings)
            let interrupted = try await job.advance(first)
            XCTAssertEqual(interrupted.vectorCursor, 1)
            let again = try await job.advance(first)
            XCTAssertEqual(again, interrupted)
            let inputs = await provider.inputs
            XCTAssertEqual(inputs, ["payment networks", crossing])
            for reader in [old, provider] {
                let hidden = try await store.embeddingScores("payment networks", language: "en", using: reader)
                XCTAssertTrue(hidden.isEmpty)
            }
            try await store.checkpoint()
        }
        for reopen in 1...2 {
            let store = try await LibraryStore.open(at: url, embeddings: true)
            let (_, library) = try await store.load(catalog: catalog())
            XCTAssertEqual(library, saved)
            let manifest = try await store.downloadManifest()
            XCTAssertEqual(manifest[bank.id], pin)
            let job = IndexJob(store: store, cap: 3, batchSize: 1, embeddings: provider)
            if reopen == 1 {
                let resumed = try await job.resume()
                XCTAssertEqual(resumed.vectorCursor, 1)
                _ = try await stage(job, from: resumed)
            }
            let scored = try await store.embeddingScores("payment networks", language: "en", using: provider)
            XCTAssertEqual(scored.map(\.sourceID), [bank.id, ferry.id, "arts"])
            XCTAssertEqual(scored.map(\.score), [1, 0.5, 0.5])
            let incompatible = try await store.embeddingScores("payment networks", language: "en", using: old)
            XCTAssertTrue(incompatible.isEmpty)
            let vector = try CypherValue(vector: [Float(1)] + Array(repeating: 0, count: 511))
            let index = try await store.db.read("""
                MATCH (v:EnglishVector)
                SEARCH v IN (VECTOR INDEX english_v1 FOR \(vector) LIMIT 10) SCORE AS score
                RETURN v.id AS id, score ORDER BY score DESC, id
                """)
            XCTAssertEqual(try index.map { try $0.get("id", as: String.self) }, ["notes:bank:0", "notes:ferry:0", "topic:arts"])
            try await store.checkpoint()
        }
        let texts = await provider.inputs
        XCTAssertEqual(texts.filter { $0 != "payment networks" }, [crossing, bank.summary, "Arts"])
    }

    func testBaseLibraryRejectsVectorWorkEvenWithProvider() async throws {
        let store = try await LibraryStore.open(at: temporaryStore())
        let (shows, _) = try await store.load(catalog: catalog())
        let publisher = try XCTUnwrap(shows.first { $0.id == show })
        _ = try await EpisodeRepository(store: store).publish([note("a")], for: publisher, status: .init())
        try await SearchRepository(store: store).prepare()
        let provider = KnownEmbeddings()
        let job = IndexJob(store: store, cap: 2, embeddings: provider)
        let start = try await job.start(selected: [], manual: [], pinned: [])
        XCTAssertNil(start.vectorTotal)
        _ = try await stage(job, from: start)
        let inputs = await provider.inputs
        XCTAssertTrue(inputs.isEmpty)
        let indexes = try await store.db.read("SHOW INDEXES")
        XCTAssertFalse(indexes.contains { $0["name"] == "english_v1" })
        let vectors = try await store.db.read("MATCH (v:EnglishVector) RETURN v.id")
        XCTAssertTrue(vectors.isEmpty)
        let published = try await store.db.read("MATCH (s:Player) WHERE s.embeddingRevision IS NOT NULL RETURN s.embeddingRevision")
        XCTAssertTrue(published.isEmpty)
    }

    func testHashReuseFeedCorrectionAndStaleGeneration() async throws {
        let store = try await LibraryStore.open(at: temporaryStore(), embeddings: true)
        let (shows, _) = try await store.load(catalog: catalog())
        let publisher = try XCTUnwrap(shows.first { $0.id == show })
        let repo = EpisodeRepository(store: store)
        let initial = try await repo.publish([note("a")], for: publisher, status: .init())
        try await SearchRepository(store: store).prepare()
        let provider = KnownEmbeddings()
        let job = IndexJob(store: store, cap: 2, batchSize: 1, embeddings: provider)
        for _ in 0..<2 {
            _ = try await stage(job, from: job.start(selected: [], manual: [], pinned: []))
        }
        let calls = await provider.inputs
        XCTAssertEqual(calls, [note("a").summary, "Arts"])
        let corrected = try await repo.publish([note("a", crossing)], for: publisher, status: initial.status)
        let stale = try await store.embeddingScores("payment networks", language: "en", using: provider)
        XCTAssertFalse(stale.contains { $0.sourceID == "a" })
        _ = try await stage(job, from: job.start(selected: [], manual: [], pinned: []))
        let unique = try await store.db.read("MATCH (d:Passage) RETURN d.text AS text").single()
        XCTAssertEqual(try unique.get("text", as: String.self), crossing)
        let scored = try await store.embeddingScores("payment networks", language: "en", using: provider)
        XCTAssertEqual(scored.first { $0.sourceID == "a" }?.score, 0.5)
        let inputs = await provider.inputs
        XCTAssertEqual(inputs.filter { $0 != "payment networks" }, [note("a").summary, "Arts", crossing])
        let rebuilding = try await stage(job, from: job.start(selected: [], manual: [], pinned: []), until: .embeddings)
        let partial = try await job.advance(rebuilding)
        _ = try await repo.publish([note("a")], for: publisher, status: corrected.status)
        do {
            _ = try await job.advance(partial)
            XCTFail("A stale job published after the feed changed.")
        } catch is IndexJob.ChangedSource {}
        let text = try await SearchRepository(store: store).search("debit card")
        XCTAssertEqual(text.episodes.map(\.id), ["a"])
    }

    @MainActor
    func testMissingLocaleAndInvalidVectorsKeepOfflineKeywordAndGraph() async throws {
        for fault in [KnownEmbeddings.Fault.missing, .wrongWidth, .zero, .invalid, .failure] {
            let provider = KnownEmbeddings(fault: fault)
            var services = offlineServices()
            services.embeddings = provider
            services.policy.setOffline(true)
            let app = AppModel(services: services)
            await app.load()
            let search = try XCTUnwrap(app.search)
            let episode = note("bank")
            app.enqueue(episode, next: false)
            await app.checkpoint()
            await app.prepareNotes(for: [episode])?.value
            XCTAssertEqual(app.indexProgress?.complete, true)
            XCTAssertNil(app.indexProgress?.space)
            let scored = try await search.store.embeddingScores("payment networks", language: "en", using: provider)
            XCTAssertTrue(scored.isEmpty)
            for mode in [SearchRepository.Ranking.keyword, .graph] {
                let hits = try await search.ranked(.init(term: "debit card"), mode: mode,
                                                   library: app.library, downloads: app.downloads)
                XCTAssertEqual(hits.map(\.id), [episode.id])
            }
            XCTAssertTrue(services.fixtures?.dispatched.isEmpty == true)
        }
    }

    func testNonEnglishCorrectionAndReservedPassageLeaveTextUsable() async throws {
        let store = try await LibraryStore.open(at: temporaryStore(), embeddings: true)
        let (shows, _) = try await store.load(catalog: catalog())
        let publisher = try XCTUnwrap(shows.first { $0.id == show })
        let repo = EpisodeRepository(store: store)
        let update = try await repo.publish([note("a")], for: publisher, status: .init())
        try await SearchRepository(store: store).prepare()
        try await store.db.write("CREATE (:Passage {kind:'transcript', textBytes:20})")
        let provider = KnownEmbeddings()
        let job = IndexJob(store: store, cap: 2, embeddings: provider)
        let prepared = try await stage(job, from: job.start(selected: [], manual: [], pinned: []))
        XCTAssertEqual(prepared.vectorTotal, 1)
        let french = note("a", "Les voyageurs prennent le bateau pour se rendre sur cette île.")
        _ = try await repo.publish([french], for: publisher, status: update.status)
        _ = try await stage(job, from: job.start(selected: [], manual: [], pinned: []))
        let vectors = try await store.db.read("MATCH (v:EnglishVector) RETURN v.id")
        XCTAssertTrue(vectors.isEmpty)
        let notes = try await SearchRepository(store: store).search("bateau")
        XCTAssertEqual(notes.episodes.map(\.id), ["a"])
        let results = try await store.embeddingScores("bateau", language: "fr", using: provider)
        XCTAssertTrue(results.isEmpty)
        let inputs = await provider.inputs
        XCTAssertEqual(inputs, [note("a").summary])
    }

    @MainActor
    func testExpirationDuringPreparationAndLowPowerDuringPlayback() async throws {
        var services = offlineServices()
        let provider = KnownEmbeddings()
        services.embeddings = provider
        let app = AppModel(services: services)
        await app.load()
        let store = try XCTUnwrap(app.search?.store)
        let manual = note("manual"), selected = note("trip", crossing)
        app.download(manual)
        await app.downloads.waitForIdle()
        app.enqueue(selected, next: false)
        app.enqueue(note("firstByID"), next: false)
        app.setOffline(true)
        try await waitUntilOffline(app)
        await app.checkpoint()
        let manifest = app.downloads.manifest
        XCTAssertEqual(manifest[manual.id]?.pins, [.manual])
        let job = IndexJob(store: store, cap: 2, batchSize: 1, embeddings: provider)
        app.indexProgress = try await job.start(selected: [selected.id], manual: [manual.id], pinned: [])
        let task = Task { try await app.runIndex(IndexJobTests.Expiring(job: job, stage: .embeddings)) }
        do {
            try await task.value
            XCTFail("Expiration should cancel the worker")
        } catch is CancellationError {}
        XCTAssertEqual(app.indexProgress?.vectorCursor, 1)
        app.stopNotes()
        await app.indexWork?.value
        XCTAssertEqual(app.indexProgress?.stopped, true)
        XCTAssertTrue(app.play(manual))
        try await waitForPlayback(app.player)
        XCTAssertNotNil(AppModel.indexPause(playing: app.player.isPlaying, lowPower: true, thermal: .nominal))
        await app.prepareNotes()?.value
        XCTAssertEqual(app.indexMessage, "Paused during playback.")
        XCTAssertEqual(app.indexProgress?.vectorCursor, 1)
        XCTAssertTrue(app.player.isPlaying)
        app.player.pause()
        let state = app.library
        await app.prepareNotes()?.value
        XCTAssertEqual(app.indexProgress?.complete, true)
        XCTAssertEqual(app.library, state)
        XCTAssertEqual(app.downloads.manifest, manifest)
        XCTAssertNotNil(app.downloads.verifiedMedia(for: manual))
        let calls = await provider.inputs
        XCTAssertEqual(calls, [crossing, manual.summary])
    }

    @MainActor
    func testOfflineSystemEncoderOrTextFallback() async throws {
        let id = UUID().uuidString
        let services = AppServices(environment: ["BP_TEST_LIBRARY": id, "BP_EVALUATE_EMBEDDINGS": "1"])
        addTeardownBlock {
            if let url = services.databaseURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            services.preferences.removePersistentDomain(forName: services.sessionID)
        }
        let app = AppModel(services: services)
        await app.load()
        let store = try XCTUnwrap(app.search?.store)
        let episode = note("bank")
        app.enqueue(episode, next: false)
        app.setOffline(true)
        try await waitUntilOffline(app)
        await app.checkpoint()
        let start = ContinuousClock.now
        await app.prepareNotes(for: [episode])?.value
        XCTAssertEqual(app.indexProgress?.complete, true)
        let hits = try await app.search?.search("debit card")
        XCTAssertEqual(hits?.episodes.map(\.id), [episode.id])
        let rows = try await store.db.read("""
            MATCH (s:Player), (v:EnglishVector) WHERE s.embeddingRevision = s.notesRevision
                AND v.revision = s.embeddingRevision RETURN v.id AS id
            """)
        if let model = NLEmbedding.sentenceEmbedding(for: .english), model.dimension == 512 {
            XCTAssertEqual(rows.count, 1 + store.taxonomy.topics.count)
            let provider = try XCTUnwrap(app.embeddings)
            let hits = try await store.embeddingScores("payment networks", language: "en", using: provider)
            let bank = try XCTUnwrap(hits.first { $0.sourceID == episode.id })
            XCTAssertTrue(bank.score.isFinite)
            let sample = "English sentence revision \(model.revision), width \(model.dimension), " +
                "\(rows.count) vectors, cosine \(bank.score), elapsed \(start.duration(to: .now))"
            XCTContext.runActivity(named: sample) { _ in }
        } else {
            XCTAssertTrue(rows.isEmpty)
            XCTContext.runActivity(named: "No registered English sentence model. Text fallback passed.") { _ in }
        }
    }
}
#endif
