#if DEBUG
import AVFoundation
import Speech
import XCTest
@testable import BetterPodcasts

@MainActor
final class SpeechJobTests: XCTestCase {
    private func setup(_ services: AppServices) async throws -> (AppModel, Episode) {
        let app = AppModel(services: services)
        await app.load()
        let show = try XCTUnwrap(app.shows["394775318"])
        let repository = try XCTUnwrap(app.episodes)
        let client = FeedClient(policy: services.policy, fixtures: services.fixtures, response: .transcripts)
        _ = try await FeedRefresh(client: client).refresh(show, in: repository)
        let latest = try await repository.latest(showID: show.id)
        let episode = try XCTUnwrap(latest)
        XCTAssertNil(app.transcribe(episode))
        app.download(episode)
        await app.downloads.waitForIdle()
        app.enqueue(episode, next: false)
        app.setOffline(true)
        try await waitUntilOffline(app)
        await app.checkpoint()
        return (app, episode)
    }

    func testAutomaticSpeechIsOffUnlessExplicitlyEvaluatingOnSupportedOS() {
        let defaults = AppServices(environment: [:])
        XCTAssertNil(defaults.speech)
        let evaluation = AppServices(environment: ["BP_EVALUATE_SPEECH": "1"])
        if #available(iOS 26, *) { XCTAssertTrue(evaluation.speech is DeviceSpeech) }
        else { XCTAssertNil(evaluation.speech) }
        let isolated = AppServices(environment: ["BP_TEST_LIBRARY": UUID().uuidString, "BP_EVALUATE_SPEECH": "1"])
        XCTAssertNil(isolated.speech)
    }

    func testResumeReadsPCMFromAbsoluteBoundary() async throws {
        guard #available(iOS 26, *) else { return }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "FixtureSignals", withExtension: "m4a"))
        let file = try AVAudioFile(forReading: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1))
        let input = try DeviceSpeech.Input(file: file, format: format, fromMS: 6000)
        var expected = 6.0
        while let sample = try await input.next() {
            let start = try XCTUnwrap(sample.bufferStartTime)
            XCTAssertEqual(start.seconds, expected, accuracy: 0.001)
            expected += Double(sample.buffer.frameLength) / format.sampleRate
        }
        XCTAssertEqual(expected, 30, accuracy: 0.02)
    }

    func testExpireReopenAndResumeOfflinePublishesFinalSpansOnce() async throws {
        var services = offlineServices()
        let fake = FixtureSpeech()
        services.speech = fake
        let episode: Episode
        do {
            let (app, item) = try await setup(services)
            episode = item
            await fake.configure(.expire)
            await app.transcribe(item)?.value
            let audio = try XCTUnwrap(app.downloads.verifiedMedia(for: item))
            let draft = try await app.transcripts?.speechDraft(item.id, audio: audio.revision, locale: "en_US")
            XCTAssertEqual(draft?.boundary, 6000)
            XCTAssertEqual(draft?.cues.count, 1)
            XCTAssertEqual(draft?.audio, audio.revision)
            let saved = try await app.transcripts?.read(item.id)
            XCTAssertNil(saved)
            XCTAssertEqual(app.library.queue.episodeIDs, [item.id])
            await app.checkpoint()
        }
        let spy = FixtureServices(forbidRequests: true) { _ in XCTFail("Unexpected request") }
        services.fixtures = spy
        let app = AppModel(services: services)
        await app.load()
        XCTAssertFalse(app.policy.allowsNetwork)
        await fake.configure(.complete, status: .unsupported)
        await app.transcribe(episode)?.value
        await fake.configure(.complete, status: .missing("en_US"))
        await app.transcribe(episode)?.value
        let before = await fake.starts
        XCTAssertEqual(before, [0])
        await fake.configure(.complete)
        await app.transcribe(episode)?.value
        let starts = await fake.starts
        let checks = await fake.checks
        XCTAssertEqual(starts, [0, 6000])
        XCTAssertEqual(checks, 4)
        let current = try await app.transcripts?.read(episode.id)
        let document = try XCTUnwrap(current)
        XCTAssertNil(document.source.publisher)
        XCTAssertEqual(document.source.speechLocale, "en_US")
        XCTAssertEqual(document.cues.map(\.range), [4000..<6000, 13000..<15000])
        let search = try XCTUnwrap(app.search)
        let hits = try await search.passages(.init(term: "Second beacon", localOnly: true), library: app.library,
                                             downloads: app.downloads)
        XCTAssertEqual(hits.count, 1)
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.match.revision, document.source.revision)
        XCTAssertEqual(hit.match.cue, 1)
        XCTAssertEqual(hit.language, "en_US")
        XCTAssertTrue(hit.transcribedOnDevice)
        let accepted = await app.playPassage(episode, source: document.source, cue: hit.match.cue)
        XCTAssertTrue(accepted)
        try await waitForPlayback(app.player)
        app.player.pause()
        XCTAssertEqual(spy.dispatched, [:])
        XCTAssertEqual(spy.blocked, [:])
    }

    func testPublishedSpeechReopensAndPublisherReplacementRetiresLocalHits() async throws {
        var services = offlineServices()
        services.speech = FixtureSpeech()
        let episode: Episode
        do {
            let (app, item) = try await setup(services)
            episode = item
            await app.transcribe(item)?.value
            await app.checkpoint()
        }
        let app = AppModel(services: services)
        await app.load()
        let search = try XCTUnwrap(app.search)
        let query = SearchRepository.Query(term: "Second beacon", localOnly: true)
        let hits = try await search.passages(query, library: app.library, downloads: app.downloads)
        let document = try await app.transcripts?.read(episode.id)
        XCTAssertEqual(document?.cues.count, 2)
        XCTAssertTrue(try XCTUnwrap(hits.first).transcribedOnDevice)
        app.setOffline(false)
        try await app.saveTranscript(episode, language: "en")
        let replacement = try await app.transcripts?.read(episode.id)
        XCTAssertNotNil(replacement?.source.publisher)
        let retired = try await search.passages(query, library: app.library, downloads: app.downloads)
        XCTAssertTrue(retired.isEmpty)
    }

    func testCancelSharedWorkerKeepsQueueAndConcurrentPublisherSave() async throws {
        var services = offlineServices()
        let fake = FixtureSpeech()
        services.speech = fake
        let (app, episode) = try await setup(services)
        await fake.configure(.hold)
        let work = try XCTUnwrap(app.transcribe(episode))
        try await waitUntil { app.speechProgress?.cursor == 6000 }
        XCTAssertNil(app.transcribe(episode))
        XCTAssertNil(app.prepareNotes(for: [episode]))
        app.setOffline(false)
        try await app.saveTranscript(episode, language: "en")
        let prior = try await app.transcripts?.source(for: episode.id)
        XCTAssertNotNil(prior?.publisher)
        app.cancelSpeech()
        await work.value
        XCTAssertNil(app.indexWork)
        await app.transcribe(episode)?.value
        let current = try await app.transcripts?.read(episode.id)
        XCTAssertEqual(current?.source, prior)
        XCTAssertEqual(app.library.queue.episodeIDs, [episode.id])
        XCTAssertNotNil(app.downloads.verifiedMedia(for: episode))
        let starts = await fake.starts
        XCTAssertEqual(starts, [0])
    }

    func testReplacedRecordingInvalidatesDraftAndOldJumps() async throws {
        var services = offlineServices()
        let fake = FixtureSpeech()
        services.speech = fake
        let (app, episode) = try await setup(services)
        await fake.configure(.expire)
        await app.transcribe(episode)?.value
        let audio = try XCTUnwrap(app.downloads.verifiedMedia(for: episode))
        let bytes = try Data(contentsOf: audio.url)
        let other = try XCTUnwrap(Bundle.main.url(forResource: "FixtureAd", withExtension: "m4a"))
        try Data(contentsOf: other).write(to: audio.url, options: .atomic)
        XCTAssertNil(app.transcribe(episode))
        await app.downloads.waitForIdle()
        let replacement = try XCTUnwrap(app.downloads.verifiedMedia(for: episode))
        XCTAssertNotEqual(replacement.revision, audio.revision)
        await fake.configure(.complete)
        await app.transcribe(episode)?.value
        let starts = await fake.starts
        XCTAssertEqual(starts, [0, 0])
        let current = try await app.transcripts?.read(episode.id)
        let source = try XCTUnwrap(current?.source)
        XCTAssertTrue(source.isAligned(with: replacement.revision))
        try bytes.write(to: audio.url, options: .atomic)
        XCTAssertNil(app.downloads.verifiedMedia(for: episode))
        await app.downloads.waitForIdle()
        let accepted = await app.playPassage(episode, source: source, cue: 0)
        XCTAssertFalse(accepted)
        XCTAssertEqual(app.library.queue.episodeIDs, [episode.id])
        let readable = try await app.transcripts?.read(episode.id)
        XCTAssertEqual(readable?.source, source)
    }

    func testMissingAssetsAndIOS17FallbackLeavePlaybackAvailable() async throws {
        for supported in [false, true] {
            var services = offlineServices()
            let fake = FixtureSpeech()
            await fake.configure(.complete, status: .missing("en_US"))
            services.speech = supported ? fake : nil
            let (app, episode) = try await setup(services)
            let work = app.transcribe(episode)
            XCTAssertEqual(work != nil, supported)
            await work?.value
            if supported {
                do {
                    try await app.installSpeech("en_US")
                    XCTFail("Offline language request")
                } catch is CancellationError {}
            }
            let installations = await fake.installations
            XCTAssertEqual(installations, 0)
            XCTAssertTrue(app.play(episode))
            try await waitForPlayback(app.player)
            app.player.pause()
            if supported {
                app.setOffline(false)
                try await app.installSpeech("en_US")
                let count = await fake.installations
                XCTAssertEqual(count, 1)
            }
        }
    }

    func testOversizedFinalCannotPublishOrDisplaceLastCheckpoint() async throws {
        var services = offlineServices()
        let fake = FixtureSpeech()
        services.speech = fake
        let (app, episode) = try await setup(services)
        await fake.configure(.oversized)
        await app.transcribe(episode)?.value
        XCTAssertNotNil(app.speechMessage)
        let current = try await app.transcripts?.read(episode.id)
        XCTAssertNil(current)
        let audio = try XCTUnwrap(app.downloads.verifiedMedia(for: episode))
        let draft = try await app.transcripts?.speechDraft(episode.id, audio: audio.revision, locale: "en_US")
        XCTAssertEqual(draft?.boundary, 6000)
        let changed = try await app.transcripts?.speechDraft(episode.id, audio: audio.revision, locale: "fr_FR")
        XCTAssertEqual(changed?.boundary, 0)
    }
}
#endif
