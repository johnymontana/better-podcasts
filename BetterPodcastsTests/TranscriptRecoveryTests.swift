#if DEBUG
import AVFoundation
import Relate
import XCTest
@testable import BetterPodcasts

@MainActor
final class TranscriptRecoveryTests: XCTestCase {
    func testPlaybackPreemptsSpeechAndRecoversOnceOffline() async throws {
        var services = offlineServices()
        let speech = FixtureSpeech()
        services.speech = speech
        let episode: Episode
        let position: Double
        do {
            let transport = AVPlayer()
            let (app, item) = try await openPassageLibrary(services, player: transport)
            episode = item
            app.download(item)
            await app.downloads.waitForIdle()
            app.setOffline(true)
            try await waitUntilOffline(app)
            await speech.configure(.hold)
            let task = try XCTUnwrap(app.transcribe(item))
            defer { task.cancel() }
            try await waitUntil { app.speechProgress?.cursor == 6000 }
            XCTAssertTrue(app.play(item))
            try await waitForPlayback(app.player)
            defer { app.player.pause() }
            // A recognizer may have no more results for a long stretch of silence.
            guard try await waitUntil("Speech kept running during playback", { !app.transcribing }) else { return }
            XCTAssertEqual(app.speechProgress?.cursor, 6000)
            let playback = try await measurePlayback(transport) { _ in
                await app.transcribe(item)?.value
                try await Task.sleep(for: .milliseconds(250))
            }
            recordBaseline("speech_stalls", value: playback.stalls)
            recordBaseline("speech_lag_ms", value: playback.lagMS)
            app.player.seek(to: 9.25)
            app.player.pause()
            position = app.player.position
            XCTAssertEqual(position, 9.25, accuracy: 0.1)
            await app.checkpoint()
        }

        let spy = FixtureServices(forbidRequests: true) { _ in XCTFail("Unexpected offline request") }
        services.fixtures = spy
        do {
            let app = AppModel(services: services, capacity: { 0 })
            await app.load()
            XCTAssertFalse(app.policy.allowsNetwork)
            await app.transcribe(episode)?.value
            XCTAssertTrue(app.speechMessage?.contains("storage") == true)
            let saved = try await app.transcripts?.source(for: episode.id)
            XCTAssertNil(saved)
            await app.checkpoint()
        }

        let app = AppModel(services: services)
        await app.load()
        XCTAssertEqual(app.library.currentID, episode.id)
        XCTAssertEqual(app.player.position, position, accuracy: 0.01)
        let repo = try XCTUnwrap(app.transcripts)
        let path = await repo.draftPath(episode.id)
        let draftBytes = try Data(contentsOf: path).count
        XCTAssertGreaterThan(draftBytes, 0)
        recordBaseline("speech_draft_bytes", value: draftBytes)
        await speech.configure(.complete, status: .missing("en_US"))
        await app.transcribe(episode)?.value
        let blocked = await speech.starts
        XCTAssertEqual(blocked, [0])
        await speech.configure(.complete)
        await app.transcribe(episode)?.value
        let resumed = await speech.starts
        XCTAssertEqual(resumed, [0, 6000])
        let document = try await repo.read(episode.id)
        let text = try XCTUnwrap(document)
        XCTAssertEqual(text.cues.map(\.range), [4000..<6000, 13000..<15000])
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        let final = await repo.directory.appending(component: text.source.revision.uuidString)
        recordBaseline("speech_final_bytes", value: try Data(contentsOf: final).count)
        await app.preparePassages(selected: [episode.id])
        let search = try XCTUnwrap(app.search)
        let usage = try await search.store.db.read { try IndexJob.usage(in: $0) }
        XCTAssertEqual(usage.passages, try text.windows().count)
        let hits = try await search.passages(.init(term: "Second beacon"), library: app.library, downloads: app.downloads)
        XCTAssertEqual(hits.map(\.match.cue), [1])
        XCTAssertEqual(app.player.position, position, accuracy: 0.01)
        app.player.play()
        try await waitForPlayback(app.player)
        XCTAssertEqual(app.player.position, position, accuracy: 1)
        app.player.pause()
        XCTAssertEqual(spy.dispatched, [:])
        XCTAssertEqual(spy.blocked, [:])
    }

    func testPublisherAndGuestEvidenceOutliveMediaReplacementWithoutSpeech() async throws {
        var services = offlineServices()
        let timed: Episode
        let plain: Episode
        do {
            let (app, item) = try await openPassageLibrary(services)
            timed = item
            try await app.saveTranscript(item, language: "en")
            app.download(item)
            await app.downloads.waitForIdle()
            let feeds = try XCTUnwrap(app.episodes)
            let client = FeedClient(policy: services.policy, fixtures: services.fixtures, response: .guests)
            for show in app.catalog {
                app.follow(show)
                _ = try await FeedRefresh(client: client).refresh(show, in: feeds, manual: true)
            }
            let credits = try await app.guestDirectory(topicID: nil)
            var guest = try XCTUnwrap(credits.guests.first?.appearances.first?.episode)
            guest.publisherFiles = item.publisherFiles
            guest.publisherFiles?.contents.transcripts.removeAll { $0.mime != "text/plain" }
            plain = guest
            try await app.transcripts?.save(plain, language: "en")
            app.enqueue(plain, next: false)
            app.setOffline(true)
            try await waitUntilOffline(app)
            await app.checkpoint()
        }

        let spy = FixtureServices(forbidRequests: true) { _ in XCTFail("Unexpected offline request") }
        services.fixtures = spy
        let app = AppModel(services: services)
        await app.load()
        XCTAssertNil(app.speech)
        XCTAssertFalse(app.policy.allowsNetwork)
        let repo = try XCTUnwrap(app.transcripts)
        let saved = try await repo.read(timed.id)
        let source = try XCTUnwrap(saved?.source)
        let started = await app.playPassage(timed, source: source, cue: 0)
        XCTAssertTrue(started)
        try await waitForPlayback(app.player)
        defer { app.player.pause() }
        XCTAssertEqual(app.player.position, 4, accuracy: 1)
        let untimed = try await repo.read(plain.id)
        let document = try XCTUnwrap(untimed)
        XCTAssertFalse(document.cues.isEmpty)
        XCTAssertTrue(document.cues.allSatisfy { $0.range == nil })
        let unsupported = await app.playPassage(plain, source: document.source, cue: 0)
        XCTAssertFalse(unsupported)
        let credits = try await app.guestDirectory(topicID: nil)
        XCTAssertEqual(credits.guests.map(\.shows), [app.catalog.map(\.id).sorted()])
        XCTAssertEqual(credits.guests.first?.appearances.count, 2)
        XCTAssertTrue(app.player.isPlaying)
        app.player.pause()

        let position = app.player.position
        let media = try XCTUnwrap(app.downloads.verifiedMedia(for: timed))
        let ad = try XCTUnwrap(Bundle.main.url(forResource: "FixtureAd", withExtension: "m4a"))
        try Data(contentsOf: ad).write(to: media.url, options: .atomic)
        XCTAssertNil(app.downloads.verifiedMedia(for: timed))
        await app.downloads.waitForIdle()
        let changed = try XCTUnwrap(app.downloads.verifiedMedia(for: timed))
        XCTAssertNotEqual(changed.revision, media.revision)
        let stale = await app.playPassage(timed, source: source, cue: 1)
        XCTAssertFalse(stale)
        XCTAssertEqual(app.player.position, position)
        XCTAssertEqual(app.library.queue.episodeIDs, [plain.id])
        let readable = try await repo.read(timed.id)
        XCTAssertEqual(readable?.source.revision, source.revision)
        XCTAssertEqual(spy.dispatched, [:])
        XCTAssertEqual(spy.blocked, [:])
    }
}
#endif
