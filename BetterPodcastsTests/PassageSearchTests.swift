#if DEBUG
import AVFoundation
import Relate
import XCTest
@testable import RelatedPodcasts

@MainActor
extension XCTestCase {
    func openPassageLibrary(_ services: AppServices, player: AVPlayer = AVPlayer()) async throws -> (AppModel, Episode) {
        let app = AppModel(services: services, playback: Playback(player: player, services: services))
        await app.load()
        let show = try XCTUnwrap(app.shows["394775318"])
        let repository = try XCTUnwrap(app.episodes)
        let client = FeedClient(policy: services.policy, fixtures: services.fixtures, response: .transcripts)
        _ = try await FeedRefresh(client: client).refresh(show, in: repository)
        let episode = try await repository.latest(showID: show.id)
        return try (app, XCTUnwrap(episode))
    }

    @discardableResult
    func replaceAudioWithAd(at url: URL) throws -> Data {
        let ad = try XCTUnwrap(Bundle.main.url(forResource: "FixtureAd", withExtension: "m4a"))
        XCTAssertEqual(try AVAudioFile(forReading: ad).length, try AVAudioFile(forReading: url).length)
        // The original has a free M4A box so even the byte count is unchanged.
        let original = try Data(contentsOf: url)
        let replacement = try Data(contentsOf: ad)
        XCTAssertEqual(replacement.count, original.count)
        try replacement.write(to: url, options: .atomic)
        return original
    }

    func installTranscriptFixture(_ body: Data, file: PublisherFile, episode: Episode,
                                  repo: TranscriptRepository, search: SearchRepository) async throws -> Transcript.Source {
        let source = Transcript.Source(revision: UUID(), publisher: file, hash: body.sha256Hex)
        let folder = await repo.directory
        try AppServices.prepareBackupExcludedDirectory(folder)
        try body.write(to: folder.appending(component: source.revision.uuidString))
        let json = String(decoding: try JSONEncoder().encode(source), as: UTF8.self)
        try await search.store.db.write("""
            MATCH (e:Episode {id:\(episode.id)}) SET e.interacted = true, e.transcript = \(json)
            """)
        return source
    }
}

@MainActor
final class PassageSearchTests: XCTestCase {
    private func hits(_ term: String, in app: AppModel, local: Bool = false,
                      using provider: (any EmbeddingProvider)? = nil) async throws -> [SearchRepository.PassageHit] {
        let search = try XCTUnwrap(app.search)
        return try await search.passages(.init(term: term, localOnly: local), library: app.library,
                                         downloads: app.downloads, using: provider)
    }

    func testRelatedPhraseExcludesOriginAndUnrelatedBeforeDeduplicationAndRefillsStaleAudio() async throws {
        let (app, ocean) = try await openPassageLibrary(offlineServices())
        let feeds = try XCTUnwrap(app.episodes)
        let search = try XCTUnwrap(app.search)
        let show = try XCTUnwrap(app.shows[ocean.showID])
        let ferry = try await feeds.latest(showID: "1050462261")
        let origin = try XCTUnwrap(ferry)
        let phrase = "high harbor tone"
        try await app.saveTranscript(ocean, language: "en")
        var query = SearchRepository.Query(term: phrase, seedShowID: origin.showID, seedEpisodeID: origin.id)
        func first() async throws -> SearchRepository.PassageHit? {
            try await search.passages(query, library: app.library, downloads: app.downloads, limit: 1).first
        }
        let unrelated = try await first()
        XCTAssertNil(unrelated)
        query.seedEpisodeID = ocean.id
        let ownText = try await first()
        XCTAssertNil(ownText)

        // Identical lines in unqualified and stale hits must not hide the next match.
        func tagged(_ id: String) -> Episode {
            Episode(id: id, showID: show.id, title: id, summary: "", audioURL: ocean.audioURL,
                    published: nil, duration: 90, publisherTags: ["Business", "Science"], publisherFiles: ocean.publisherFiles)
        }
        let stale = tagged("y-stale")
        let eligible = tagged("z-match")
        let status = try await feeds.feedStatus(show)
        _ = try await feeds.publish([ocean, stale, eligible], for: show, status: status)
        for episode in [stale, eligible] {
            try await app.saveTranscript(episode, language: "en")
            app.download(episode)
        }
        await app.downloads.waitForIdle()
        let global = try await hits(phrase, in: app)
        XCTAssertEqual(global.map(\.episode.id), [ocean.id])
        query.seedEpisodeID = origin.id
        let related = try await first()
        XCTAssertEqual(related?.episode.id, stale.id)
        try FileManager.default.removeItem(at: XCTUnwrap(app.downloads.localURL(for: stale)))
        query.localOnly = true
        query.topicIDs = ["science"]
        let local = try await first()
        XCTAssertEqual(local?.episode.id, eligible.id)
        XCTAssertEqual(local?.match.cue, 1)
        XCTAssertEqual(local?.parent.sharedTopic?.origin.topic.label, "Business")
        XCTAssertEqual(local?.parent.sharedTopic?.origin.inherited, true)
        XCTAssertEqual(local?.parent.sharedTopic?.inherited, false)
        XCTAssertEqual(local?.parent.supporters, [])
        let cached = [try XCTUnwrap(related), try XCTUnwrap(local)]
        let episodes = cached.map(\.parent)
        let rows = VisibleSearchRows(episodes: episodes, passages: cached, localOnly: true, localIDs: [eligible.id])
        XCTAssertEqual(rows.episodes.map(\.id), [eligible.id])
        XCTAssertEqual(rows.passages.map(\.episode.id), [eligible.id])
        let empty = VisibleSearchRows(episodes: episodes, passages: cached, localOnly: true, localIDs: [])
        XCTAssertTrue(empty.episodes.isEmpty)
        XCTAssertTrue(empty.passages.isEmpty)
        query.requireShared = true
        let neutral = try await first()
        XCTAssertNil(neutral)
        await app.checkpoint()
    }

    func testOverlappingSubtitlesKeepUnicodeOffsetsAndCollapseAds() async throws {
        let (app, episode) = try await openPassageLibrary(offlineServices())
        let repo = try XCTUnwrap(app.transcripts)
        let search = try XCTUnwrap(app.search)
        let body = Data("""
            WEBVTT

            00:00.000 --> 00:17.000
            👩🏾‍🔬 Un café

            00:16.000 --> 00:32.000
            東京, a cafe\u{301} near the river.

            00:31.000 --> 00:49.000
            A word from our sponsor.

            00:48.000 --> 01:03.000
            We return to the water.

            01:01.000 --> 01:20.000
            A word from our sponsor.

            01:19.000 --> 01:35.000
            This is the end.
            """.utf8)
        let file = try XCTUnwrap(episode.transcripts?.first { $0.mime == "text/vtt" })
        let source = try await installTranscriptFixture(body, file: file, episode: episode, repo: repo, search: search)
        let document = try await repo.read(episode.id)
        let text = try XCTUnwrap(document)
        let windows = try text.windows()
        XCTAssertGreaterThan(windows.count, 2)
        XCTAssertEqual(windows[0].endMS, 32000)
        XCTAssertEqual(windows[1].startMS, 16000)
        for window in windows {
            XCTAssertLessThanOrEqual(try XCTUnwrap(window.endMS) - XCTUnwrap(window.startMS), 60000)
        }
        let job = IndexJob(store: search.store, batchSize: 1)
        for _ in 0..<2 { try await job.indexTranscripts(repo, selected: [episode.id]) }
        let usage = try await search.store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(usage.passages, windows.count)
        let repeated = try await hits("sponsor", in: app)
        XCTAssertEqual(repeated.count, 1)
        let river = try await hits("café near", in: app)
        XCTAssertEqual(river.count, 1)
        let match = try XCTUnwrap(river.first?.match)
        XCTAssertEqual(match.cue, 1)
        XCTAssertEqual(match.revision, source.revision)
        XCTAssertEqual(match.span.lowerBound, "👩🏾‍🔬 Un café\n東京, a ".utf16.count)
        let span = try XCTUnwrap(text.highlight(match, in: 1))
        XCTAssertEqual(String(text.cues[1].text[span]), "cafe\u{301} near")
        XCTAssertNil(text.highlight(match, in: 0))
        let tokyo = try await hits("東京", in: app)
        XCTAssertEqual(tokyo.count, 1)
        let long = String(repeating: "蕉🍌", count: 1600)
        let parts = try Transcript(source: source, cues: [.init(text: long, range: nil)]).windows()
        XCTAssertEqual(parts.map(\.text).joined(), long)
        XCTAssertTrue(parts.allSatisfy { $0.textBytes <= 2048 && $0.startMS == nil && $0.endMS == nil })
    }

    func testTextWithoutAudioOrEncoderThenReplaceAndDeleteAcrossReopen() async throws {
        let services = offlineServices()
        do {
            let (app, episode) = try await openPassageLibrary(services)
            let repo = try XCTUnwrap(app.transcripts)
            var plain = episode
            plain.publisherFiles?.contents.transcripts = episode.transcripts?.filter { $0.mime == "text/plain" } ?? []
            try await repo.save(plain, language: "en")
            await app.preparePassages(selected: [episode.id])
            let plainHits = try await hits("low and high", in: app)
            let original = try XCTUnwrap(plainHits.first)
            let saved = try await repo.read(episode.id)
            XCTAssertNil(saved?.cues[0].range)
            let missing = try await hits("low and high", in: app, local: true)
            XCTAssertTrue(missing.isEmpty)
            let fallback = try await hits("low and high", in: app, using: KnownEmbeddings(fault: .missing))
            XCTAssertEqual(fallback.map(\.id), [original.id])
            try await app.saveTranscript(episode, language: "fr")
            let replaced = try await hits("low and high", in: app)
            XCTAssertTrue(replaced.isEmpty)
            let french = try await hits("grave", in: app)
            XCTAssertEqual(french.first?.language, "fr")
            let replacement = try await repo.read(episode.id)
            XCTAssertNil(replacement?.highlight(original.match, in: 0))
            await app.removeTranscript(episode.id)
            await app.checkpoint()
        }
        let reopened = AppModel(services: services)
        await reopened.load()
        let deleted = try await hits("grave", in: reopened)
        XCTAssertTrue(deleted.isEmpty)
        let usage = try await reopened.search?.store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(usage?.passages, 0)
    }

    func testSelectedDownloadWinsTheSharedBudgetAndNotesRemainSearchable() async throws {
        let (app, episode) = try await openPassageLibrary(offlineServices())
        let search = try XCTUnwrap(app.search)
        let text = try XCTUnwrap(app.transcripts)
        let job = IndexJob(store: search.store, cap: 1, batchSize: 1)
        var stage = try await job.start(selected: [episode.id], manual: [], pinned: [])
        for _ in 0..<12 where !stage.complete { stage = try await job.advance(stage) }
        XCTAssertTrue(stage.complete)
        let other = Episode(id: "earlier", showID: episode.showID, title: "Other", summary: "",
                            audioURL: episode.audioURL, published: nil, duration: 30, publisherFiles: episode.publisherFiles)
        let feeds = try XCTUnwrap(app.episodes)
        let show = try XCTUnwrap(app.shows[episode.showID])
        let status = try await feeds.feedStatus(show)
        _ = try await feeds.publish([episode, other], for: show, status: status)
        try await text.save(other, language: "fr")
        try await text.save(episode, language: "en")
        app.download(episode)
        await app.downloads.waitForIdle()
        try await job.indexTranscripts(text, selected: [episode.id], paused: { true })
        let paused = try await hits("high harbor", in: app)
        XCTAssertTrue(paused.isEmpty)
        try await job.indexTranscripts(text, selected: [episode.id])
        let usage = try await search.store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(usage.passages, 1)
        let first = try await hits("high harbor", in: app)
        XCTAssertEqual(first.map(\.episode.id), [episode.id])
        let deferred = try await hits("grave", in: app)
        XCTAssertTrue(deferred.isEmpty)
        let notes = try await search.search("navigation tones")
        XCTAssertTrue(notes.episodes.contains { $0.id == episode.id })
        await app.checkpoint()
    }

    func testOnlyCompatibleEmbeddingsReturnPassages() async throws {
        let provider = KnownEmbeddings()
        var services = offlineServices()
        services.embeddings = provider
        let (app, episode) = try await openPassageLibrary(services)
        try await app.saveTranscript(episode, language: "en")
        let search = try XCTUnwrap(app.search)
        let job = IndexJob(store: search.store, cap: 5, batchSize: 1, embeddings: provider)
        var stage = try await job.start(selected: [episode.id], manual: [], pinned: [])
        for _ in 0..<20 where !stage.complete { stage = try await job.advance(stage) }
        XCTAssertTrue(stage.complete)
        let related = try await hits("fog horn", in: app, using: provider)
        XCTAssertEqual(related.map(\.episode.id), [episode.id])
        let ferry = try await app.episodes?.latest(showID: "1050462261")
        let origin = try XCTUnwrap(ferry)
        let query = SearchRepository.Query(term: "fog horn", seedShowID: origin.showID, seedEpisodeID: origin.id)
        let unrelated = try await search.passages(query, library: app.library, downloads: app.downloads, using: provider)
        XCTAssertTrue(unrelated.isEmpty)
        let mismatch = try await hits("fog horn", in: app, using: KnownEmbeddings(revision: 5))
        XCTAssertTrue(mismatch.isEmpty)
        let exact = try await hits("high harbor", in: app, using: KnownEmbeddings(revision: 5))
        XCTAssertEqual(exact.first?.match.cue, 1)
        await app.removeTranscript(episode.id)
        let deleted = try await hits("fog horn", in: app, using: provider)
        XCTAssertTrue(deleted.isEmpty)
        let count = try await search.store.db.read("MATCH (v:EnglishVector {kind:'transcript'}) RETURN count(v) AS count")
        XCTAssertEqual(try count.single().get("count", as: Int.self), 0)
    }

    func testOfflineSearchAndPlayerJumpToExactSubtitle() async throws {
        let services = offlineServices()
        let player = AVPlayer()
        let (app, episode) = try await openPassageLibrary(services, player: player)
        try await app.saveTranscript(episode, language: "en")
        app.download(episode)
        await app.downloads.waitForIdle()
        app.enqueue(episode, next: true)
        app.setOffline(true)
        try await waitUntilOffline(app)
        let found = try await hits("high harbor tone", in: app, local: true)
        let hit = try XCTUnwrap(found.first)
        let current = try await app.transcripts?.read(episode.id)
        let document = try XCTUnwrap(current)
        XCTAssertEqual(hit.match.revision, document.source.revision)
        for index in [hit.match.cue, 0] {
            let accepted = await app.playPassage(hit.episode, source: document.source, cue: index)
            XCTAssertTrue(accepted)
            try await waitForPlayback(app.player)
            XCTAssertEqual(try XCTUnwrap(player.currentItem?.currentTime().seconds), index == 0 ? 4 : 13, accuracy: 1)
            XCTAssertEqual(app.library.currentID, episode.id)
            XCTAssertTrue(app.library.queue.episodeIDs.isEmpty)
        }
        app.player.pause()
        XCTAssertNil(services.fixtures?.dispatched[.playerItem])
    }

    func testStaleRevisionAndInvalidCueStayReadOnlyWithMatchingAudio() async throws {
        let (app, episode) = try await openPassageLibrary(offlineServices())
        try await app.saveTranscript(episode, language: "en")
        app.download(episode)
        await app.downloads.waitForIdle()
        let original = try await app.transcripts?.read(episode.id)
        let source = try XCTUnwrap(original?.source)
        let missing = await app.playPassage(episode, source: source, cue: 22)
        XCTAssertFalse(missing)
        try await app.saveTranscript(episode, language: "en")
        let fresh = try await app.transcripts?.read(episode.id)
        XCTAssertEqual(fresh?.source.hash, source.hash)
        XCTAssertNotEqual(fresh?.source.revision, source.revision)
        let stale = await app.playPassage(episode, source: source, cue: 1)
        XCTAssertFalse(stale)
        XCTAssertNil(app.player.episode)
        XCTAssertFalse(Playback.LocalCue.fits(29000..<31000, in: 30))
        XCTAssertFalse(Playback.LocalCue.fits(0..<0, in: 30))
        await app.checkpoint()
    }

    func testCachedResultCannotPlayReplacementOrMissingFileEvenOnline() async throws {
        let services = offlineServices()
        let (app, episode) = try await openPassageLibrary(services)
        try await app.saveTranscript(episode, language: "en")
        app.download(episode)
        await app.downloads.waitForIdle()
        app.enqueue(episode, next: true)
        let found = try await hits("high harbor", in: app, local: true)
        let hit = try XCTUnwrap(found.first)
        let current = try await app.transcripts?.read(episode.id)
        let original = try XCTUnwrap(current)
        let file = try XCTUnwrap(app.downloads.verifiedMedia(for: episode))
        try replaceAudioWithAd(at: file.url)
        func reject() async {
            let started = await app.playPassage(hit.episode, source: original.source, cue: hit.match.cue)
            XCTAssertFalse(started)
            XCTAssertNil(app.pendingStart)
            XCTAssertNil(app.player.episode)
            XCTAssertNil(services.fixtures?.dispatched[.playerItem])
            XCTAssertEqual(app.library.queue.episodeIDs, [episode.id])
        }
        await reject()
        await app.downloads.waitForIdle()
        let replacement = try XCTUnwrap(app.downloads.verifiedMedia(for: episode))
        XCTAssertNotEqual(replacement.revision, file.revision)
        await reject()
        try FileManager.default.removeItem(at: file.url)
        await reject()
        let local = try await hits("high harbor", in: app, local: true)
        XCTAssertTrue(local.isEmpty)
        let available = try await hits("high harbor", in: app)
        XCTAssertEqual(available.map(\.id), [hit.id])
        await app.checkpoint()
    }
}
#endif
