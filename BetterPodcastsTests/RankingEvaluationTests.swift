#if DEBUG
import AVFoundation
import Relate
import XCTest
@testable import RelatedPodcasts

final class RankingEvaluationTests: EpisodeFixtureTests {
    private struct Sample: Encodable {
        let library: String
        let passages: Int
        var openMS = 0.0
        var prepareMS = 0.0
        var encoder: String?
        var vectors = 0
        var checkpointMS = 0.0
        var reopenMS = 0.0
        var coldMS = 0.0
        var warmupMS = 0.0
        var warmMS: [Double] = []
        var playback: PlaybackSample?
        var duringRebuildMS = 0.0
        var rebuildMS = 0.0
        var peakRSSBytes = 0
    }

    // The starter remains fixed at 324 x 3. Each extra cached feed listing
    // supplies one independent input to the real notes and vector jobs.
    private static func fill(_ store: LibraryStore, seed: EpisodeRepository.Seed, count: Int) async throws {
        guard count > 0 else { return }
        XCTAssertEqual(seed.episodes.count, 972)
        try await EpisodeRepository(store: store).importSeed(seed)
        let extra = count - seed.episodes.count
        for offset in stride(from: 0, to: extra, by: 128) {
            let archive = (offset..<min(offset + 128, extra)).map { index in
                let source = seed.episodes[index % seed.episodes.count]
                return Episode(id: "archive-\(index)", showID: source.showID, title: "Archive \(index)",
                               summary: "The morning report on local issues for week \(index).",
                               audioURL: source.audioURL, published: nil, duration: 30)
            }
            try await store.db.write("""
                UNWIND \(try CypherValue(encoding: archive)) AS item
                MATCH (p:Podcast {id:item.showID}) CREATE (p)-[:PUBLISHED]->(e:Episode)
                SET e += item, e.inFeed = true
                \(SearchRepository.indexEpisode)
                """)
        }
    }

    private func peakRSS() -> Int {
        var stats = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &stats), 0)
        return stats.ru_maxrss
    }

    private static func build(_ job: IndexJob, count: Int,
                              until stage: IndexProgress.Stage = .ready) async throws -> IndexProgress {
        var progress = try await job.start(selected: [], manual: [], pinned: [])
        XCTAssertEqual(progress.total, count)
        while progress.stage != stage && !progress.complete { progress = try await job.advance(progress) }
        XCTAssertEqual(progress.stage, stage)
        return progress
    }

    // Force two different fingerprints even on hosts with no installed
    // language assets. Observe actual stored Float32 rows before publication.
    @MainActor
    func testOverlappingVectorRevisions() async throws {
        let store = try await LibraryStore.open(at: temporaryStore(), embeddings: true)
        _ = try await store.load(catalog: BaselineFixture.catalog())
        try await Self.fill(store, seed: BaselineFixture.seed(), count: 1_000)
        try await SearchRepository(store: store).prepare()
        let old = KnownEmbeddings(revision: 1)
        let new = KnownEmbeddings(revision: 2)
        let initial = IndexJob(store: store, cap: 1_000, batchSize: 128, embeddings: old)
        _ = try await Self.build(initial, count: 1_000)
        let replacement = IndexJob(store: store, cap: 1_000, batchSize: 128, embeddings: new)
        let start = try await Self.build(replacement, count: 1_000, until: .embeddings)
        var progress = try await replacement.advance(start)
        let rows = try await store.db.read("MATCH (v:EnglishVector) RETURN v.revision, count(v) AS n")
        let counts = try rows.map { try $0.get("n", as: Int.self) }
        XCTAssertEqual(counts.count, 2)
        let total = counts.reduce(0, +)
        XCTAssertLessThanOrEqual(total, replacement.cap)
        recordBaseline("overlap_vectors", value: total)
        recordBaseline("overlap_peak_rss_bytes", value: peakRSS())
        for provider in [old, new] {
            let hidden = try await store.embeddingScores("Acquired", language: "en", using: provider)
            XCTAssertTrue(hidden.isEmpty)
        }
        while !progress.complete { progress = try await replacement.advance(progress) }
        let ready = try await store.db.read("""
            MATCH (s:Player), (v:EnglishVector) WHERE s.embeddingRevision = v.revision
            AND s.embeddingSpace = v.space RETURN count(v) AS n
            """).single().get("n", as: Int.self)
        XCTAssertEqual(ready, total)
    }

    // No production model dependency. The deterministic 512-wide provider
    // exercises the keyword + vector path without claiming relevance or inference time.
    @MainActor
    func testTranscriptPassagesAtCapacity() async throws {
        let full = ProcessInfo.processInfo.environment["BP_RANKING_MATRIX"] == "1"
        for count in full ? [1_000, 5_000, 10_000] : [100] {
            let services = offlineServices()
            services.policy.setOffline(true)
            await services.policy.confirmOffline()
            let store = try await LibraryStore.open(at: temporaryStore(), embeddings: true)
            let (_, library) = try await store.load(catalog: BaselineFixture.catalog())
            let seed = try BaselineFixture.seed()
            try await EpisodeRepository(store: store).importSeed(seed)
            let search = SearchRepository(store: store)
            try await search.prepare()
            let repo = TranscriptRepository(store: store, services: services)
            let file = PublisherFile(url: URL(string: "https://fixtures.invalid/test.vtt")!,
                                     mime: "text/vtt", language: "en")
            func stamp(_ tick: Int) -> String {
                String(format: "%02d:%02d.000", tick / 2, tick % 2 * 30)
            }
            var bytes = 0
            for (index, episode) in seed.episodes.prefix(count / 100).enumerated() {
                var vtt = "WEBVTT\n\n"
                for cue in 0..<100 {
                    let term = cue.isMultiple(of: 10) ? "harbor" : "beacon"
                    vtt += "\(stamp(cue)) --> \(stamp(cue + 1))\nA \(term) report from \(index) at \(cue).\n\n"
                }
                bytes += vtt.utf8.count
                _ = try await installTranscriptFixture(Data(vtt.utf8), file: file, episode: episode,
                                                       repo: repo, search: search)
            }
            recordBaseline("vtt_\(count)_bytes", value: bytes)
            let provider = KnownEmbeddings()
            let job = IndexJob(store: store, cap: count, batchSize: 128, embeddings: provider)
            try await job.indexTranscripts(repo, selected: [])
            let usage = try await store.db.read { try IndexJob.usage(in: $0) }
            XCTAssertEqual(usage.passages, count)
            let downloads = Downloads(services: services)
            for mode in ["keyword", "hybrid"] {
                if mode == "hybrid" {
                    let ready = try await Self.build(job, count: 0)
                    XCTAssertEqual(ready.transcriptCount, count)
                    XCTAssertEqual(ready.vectorCursor, count)
                    let semantic = try await search.passages(.init(term: "fog horn"), library: library,
                                                             downloads: downloads, using: provider, limit: 1)
                    XCTAssertEqual(semantic.count, 1)
                }
                for index in -2..<20 {
                    let query = SearchRepository.Query(term: index.isMultiple(of: 2) ? "beacon" : "harbor")
                    let start = DispatchTime.now()
                    let hits = try await search.passages(query, library: library, downloads: downloads,
                                                         using: mode == "hybrid" ? provider : nil, limit: 10)
                    let elapsed = milliseconds(start)
                    XCTAssertEqual(hits.count, 10)
                    if index >= 0 { recordBaseline("vtt_\(count)_\(mode)_us", value: Int(elapsed * 1000)) }
                }
            }
            recordBaseline("vtt_\(count)_peak_rss_bytes", value: peakRSS())
            XCTAssertEqual(services.fixtures?.dispatched, [:])
            XCTAssertEqual(services.fixtures?.blocked, [:])
        }
    }

    @MainActor
    func testOfflineRankingAndRebuild() async throws {
        XCTAssertNil(AppServices(environment: [:]).embeddings)
        let full = ProcessInfo.processInfo.environment["BP_RANKING_MATRIX"] == "1"
        var samples: [Sample] = []
        for count in full ? [0, 1_000, 5_000, IndexJob.maximum] : [1_000] {
            for kind in count == 0 ? ["empty"] : (full ? ["fresh", "upgrade"] : ["fresh"]) {
                for semantic in full && count > 0 ? [false, true] : [false] {
                    let sample = try await measureLibrary(kind, count: count, semantic: semantic)
                    samples.append(sample)
                }
            }
        }
        let attachment = try XCTAttachment(data: JSONEncoder().encode(samples), uniformTypeIdentifier: "public.json")
        attachment.name = "ranking-matrix"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func checkVectorSchema(_ store: LibraryStore, expected: Bool) async throws {
        let indexes = try await store.db.read("SHOW INDEXES")
        XCTAssertEqual(indexes.contains { $0["name"] == "english_v1" }, expected)
    }

    @MainActor
    private func measureLibrary(_ kind: String, count: Int, semantic: Bool) async throws -> Sample {
        let url = try temporaryStore()
        let catalog = try BaselineFixture.catalog()
        let starter = try BaselineFixture.seed()
        var expected = Library()
        if kind == "upgrade" {
            let legacy = try await LegacyLibraryFixture.write(to: url)
            expected = legacy.library
            expected.retainedShows = [legacy.show]
        }
        let services = offlineServices()
        services.policy.setOffline(true)
        await services.policy.confirmOffline()
        let downloads = Downloads(services: services)
        let provider = semantic ? SentenceEmbeddings() : nil
        var sample = Sample(library: kind, passages: count)
        do {
            let start = DispatchTime.now()
            let store = try await LibraryStore.open(at: url, embeddings: semantic)
            let (shows, state) = try await store.load(catalog: catalog)
            sample.openMS = milliseconds(start)
            try await Self.checkVectorSchema(store, expected: semantic)
            XCTAssertEqual(shows.count, 324)
            XCTAssertEqual(state, expected)
            try await Self.fill(store, seed: starter, count: count)
            try await SearchRepository(store: store).prepare()
            let job = IndexJob(store: store, cap: count, batchSize: 128, embeddings: provider)
            let prepare = DispatchTime.now()
            let progress = try await Self.build(job, count: count)
            sample.prepareMS = milliseconds(prepare)
            sample.encoder = semantic ? progress.space ?? "baseline fallback" : nil
            let usage = try await store.db.read { try IndexJob.usage(in: $0) }
            XCTAssertEqual(usage.passages, count)
            sample.vectors = try await store.db.read("MATCH (v:EnglishVector) RETURN count(v) AS n")
                .single().get("n")
            XCTAssertLessThanOrEqual(sample.vectors, count)
            if !semantic { XCTAssertEqual(sample.vectors, 0) }
            let checkpoint = DispatchTime.now()
            try await store.checkpoint()
            sample.checkpointMS = milliseconds(checkpoint)
        }

        let reopen = DispatchTime.now()
        let store = try await LibraryStore.open(at: url, embeddings: semantic)
        let (shows, library) = try await store.load(catalog: catalog)
        sample.reopenMS = milliseconds(reopen)
        try await Self.checkVectorSchema(store, expected: semantic)
        XCTAssertEqual(library, expected)
        let search = SearchRepository(store: store)
        func request(_ i: Int, rebuilding: Bool = false) async throws -> Double {
            let query = SearchRepository.Query(term: i.isMultiple(of: 2) ? "Acquired" : "Local episode 1")
            let start = DispatchTime.now()
            let hits: [SearchRepository.EpisodeHit]
            if let provider {
                hits = try await search.evaluate(query, mode: .hybrid, using: provider, library: library,
                                                 downloads: downloads, limit: 10)
            } else {
                hits = try await search.ranked(query, mode: .keyword, library: library, downloads: downloads, limit: 10)
            }
            let elapsed = milliseconds(start)
            XCTAssertEqual(hits.isEmpty, count == 0)
            XCTAssertEqual(hits.contains { $0.fusionScore != nil },
                           semantic && !rebuilding && sample.encoder != "baseline fallback")
            return elapsed
        }
        sample.coldMS = try await request(0)
        sample.warmupMS = try await request(1)
        for index in 0..<20 {
            let elapsed = try await request(index)
            sample.warmMS.append(elapsed)
        }

        // Rebuild without a provider as the shipping path does. Stress the
        // first batches directly under playback. AppModel normally yields.
        let transport = AVPlayer()
        let player = Playback(player: transport, services: services)
        defer { player.pause() }
        let clip = try XCTUnwrap(starter.episodes.first)
        let podcast = try XCTUnwrap(shows.first { $0.id == clip.showID })
        let local = try XCTUnwrap(Bundle.main.url(forResource: "FixtureClip", withExtension: "m4a"))
        player.start(clip, show: podcast, localURL: local, from: 0, localOnly: true)
        try await waitForPlayback(player)
        try await waitUntil { transport.currentTime().seconds > 0.2 }
        let job = IndexJob(store: store, cap: count, batchSize: 128)
        let rebuild = DispatchTime.now()
        var progress = try await job.start(selected: [], manual: [], pinned: [])
        let playback = try await measurePlayback(transport) { start in
            progress = try await job.advance(progress)
            sample.duringRebuildMS = try await request(0, rebuilding: true)
            while !progress.complete, milliseconds(start) < 1_000 {
                progress = try await job.advance(progress)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        sample.playback = playback
        player.pause()
        while !progress.complete { progress = try await job.advance(progress) }
        sample.rebuildMS = milliseconds(rebuild)
        let usage = try await store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(usage.passages, count)
        let stale = try await store.db.read("MATCH (v:EnglishVector) RETURN v.id LIMIT 1")
        XCTAssertTrue(stale.isEmpty)
        sample.peakRSSBytes = peakRSS()
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        XCTAssertEqual(services.fixtures?.blocked, [:])
        return sample
    }
}
#endif
