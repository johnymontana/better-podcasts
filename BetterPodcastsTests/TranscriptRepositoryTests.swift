#if DEBUG
import AVFoundation
import XCTest
@testable import BetterPodcasts

@MainActor
final class TranscriptRepositoryTests: XCTestCase {
    private let show = Podcast(id: "394775318", title: "Test", author: "Fixture",
                               artwork: URL(string: "https://fixtures.invalid/cover.png")!,
                               feed: URL(string: "https://fixtures.invalid/atom.xml")!,
                               category: "Arts", commentID: 50876597)

    private func open(_ services: AppServices) async throws -> (LibraryStore, TranscriptRepository, Episode) {
        let (store, _) = try await openDownloads(services, catalog: JSONEncoder().encode([show]))
        let feeds = EpisodeRepository(store: store)
        let client = FeedClient(policy: services.policy, fixtures: services.fixtures, response: .transcripts)
        _ = try await FeedRefresh(client: client).refresh(show, in: feeds)
        let listing = try await feeds.latest(showID: show.id)
        return try (store, TranscriptRepository(store: store, services: services), XCTUnwrap(listing))
    }

    func testRSSAlternativesAreScopedAndKeepStableIDs() throws {
        func parse(_ tags: String) throws -> [Episode] {
            let xml = """
                <rss xmlns:p="https://podcastindex.org/namespace/1.0"><channel>
                <item><title>One</title><guid>1</guid><enclosure url="/one.mp3"/>\(tags)</item>
                <item><title>Two</title><enclosure url="/two.mp3"/>
                <p:transcript url="file:///bad" type="text/vtt"/><p:transcript url="/bad"/></item>
                </channel></rss>
                """
            return try FeedClient.parse(XMLParser(data: Data(xml.utf8)), for: show)
        }
        let items = try parse("""
            <p:transcript url="/one.txt" type="text/plain" language="EN"/>
            <p:transcript url="/one.vtt" type="text/vtt; charset=UTF-8" language="en"/>
            <p:transcript url="/one.srt" type="application/x-subrip" language="fr"/>
            <p:transcript url="/one.html" type="text/html"/>
            <p:chapters url="/one.json" type="application/json+chapters"/>
            """)
        XCTAssertEqual(items.map(\.id), try parse("").map(\.id))
        XCTAssertEqual(items[0].chapters?.url.absoluteString, "https://fixtures.invalid/one.json")
        XCTAssertEqual(items[0].transcripts?.count, 4)
        XCTAssertNil(items[1].transcripts)
        XCTAssertNil(items[1].chapters)
        let choices = TranscriptRepository.choices(for: items[0])
        XCTAssertEqual(choices.map(\.language), ["en", "fr"])
        XCTAssertEqual(choices.map(\.mime), ["text/vtt", "application/x-subrip"])
    }

    func testTimingAndUntimedFormats() throws {
        let vtt = "\u{feff}WEBVTT\r\n\r\nNOTE example\r\n\r\nA\r\n00:01.125 --> 00:03.000 align:start\r\nOlá"
        let cues = try Transcript.parse(Data(vtt.utf8), format: .webVTT)
        XCTAssertEqual(cues, [.init(text: "Olá", range: 1125..<3000)])
        let srt = "1\n00:00:04,500 --> 00:00:07,000\nBonjour"
        let subtitle = try Transcript.parse(Data(srt.utf8), format: .subRip)
        XCTAssertEqual(subtitle.first?.range, 4500..<7000)
        let plain = try Transcript.parse(Data("Host: Hello.\n\nGuest: Hi!".utf8), format: .plain)
        XCTAssertEqual(plain.count, 2)
        XCTAssertTrue(plain.allSatisfy { $0.range == nil })
        for stamp in ["-1:03.000", "00:61.000", "00:04", "bad", "00:01.125", "00:01.124", "00:NaN.000"] {
            let invalid = vtt.replacingOccurrences(of: "00:03.000", with: stamp)
            XCTAssertThrowsError(try Transcript.parse(Data(invalid.utf8), format: .webVTT))
        }
        for bytes in [Data(), Data([0xff]), Data([0]), Data(" \n ".utf8)] {
            XCTAssertThrowsError(try Transcript.parse(bytes, format: .plain))
        }
    }

    func testInterruptedWritesAndStrictOfflineReopenWithoutAudio() async throws {
        let services = offlineServices()
        let prior: Transcript.Source
        let id: String
        do {
            let (store, text, episode) = try await open(services)
            id = episode.id
            XCTAssertEqual(episode.audioURL.lastPathComponent, "signals.m4a")
            XCTAssertEqual(episode.chapters?.mime, "application/json+chapters")
            XCTAssertEqual(episode.transcripts?.count, 3)
            try await text.save(episode, language: "en")
            let source = try await text.source(for: id)
            prior = try XCTUnwrap(source)
            XCTAssertEqual(prior.publisher?.mime, "text/vtt")
            let folder = await text.directory
            let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values.isExcludedFromBackup, true)
            // Interrupt once during staging and once after installation, before the pointer changes.
            try Data("partial".utf8).write(to: folder.appending(component: ".stage"))
            let orphan = try XCTUnwrap(services.fixtures).transcript(from: XCTUnwrap(prior.publisher).url)
            try orphan.write(to: folder.appending(component: UUID().uuidString))
            try await store.checkpoint()
        }
        services.policy.setOffline(true)
        let uuid = try XCTUnwrap(services.databaseURL?.deletingLastPathComponent().lastPathComponent)
        let restored = AppServices(environment: ["BP_TEST_LIBRARY": uuid])
        let app = AppModel(services: restored)
        await app.load()
        XCTAssertNil(app.startupError)
        let text = try XCTUnwrap(app.transcripts)
        let episode = try XCTUnwrap(app.library.records[id]?.episode)
        XCTAssertNil(app.downloads.verifiedMedia(for: episode))
        let folder = await text.directory
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [prior.revision.uuidString])
        let document = try await text.read(id)
        XCTAssertEqual(document?.source, prior)
        XCTAssertEqual(document?.source.publisher?.language, "en")
        XCTAssertEqual(document?.source.publisher?.url.lastPathComponent, "signals.vtt")
        XCTAssertEqual(document?.cues.first?.range, 4000..<6000)
        do {
            try await text.save(episode, language: "fr")
            XCTFail("Offline save succeeded")
        } catch is CancellationError {}
        XCTAssertEqual(restored.fixtures?.dispatched, [:])
        XCTAssertEqual(restored.fixtures?.blocked, [:])
    }

    func testWithdrawnFeedReferencesDoNotDeleteSavedText() async throws {
        let services = offlineServices()
        let (store, text, episode) = try await open(services)
        try await text.save(episode, language: "en")
        let episodes = EpisodeRepository(store: store)
        var item = episode
        item.publisherFiles = nil
        let status = try await episodes.feedStatus(show)
        let update = try await episodes.publish([item], for: show, status: status)
        XCTAssertEqual(update.changed.map(\.id), [episode.id])
        let current = try await episodes.episode(id: item.id)
        XCTAssertNil(current?.transcripts)
        XCTAssertNil(current?.chapters)
        let document = try await text.read(episode.id)
        XCTAssertEqual(document?.source.publisher?.language, "en")
        XCTAssertEqual(document?.cues.count, 2)
    }

    func testInvalidReplacementsKeepOldFileAndRetrySwitchesLanguage() async throws {
        let services = offlineServices()
        let (_, text, episode) = try await open(services)
        var plain = episode
        plain.publisherFiles?.contents.transcripts = try XCTUnwrap(episode.transcripts).filter { $0.mime == "text/plain" }
        try await text.save(plain, language: "en")
        let original = try await text.read(episode.id)
        XCTAssertEqual(original?.source.publisher?.mime, "text/plain")
        XCTAssertNil(original?.cues.first?.range)
        for name in ["malformed", "oversize", "interrupted"] {
            var replacement = episode
            replacement.publisherFiles?.contents.transcripts = [
                PublisherFile(url: show.feed.deletingLastPathComponent().appending(component: name),
                              mime: "text/vtt", language: "en")
            ]
            do {
                try await text.save(replacement, language: "en")
                XCTFail("Invalid replacement committed")
            } catch is URLError {}
            let kept = try await text.read(episode.id)
            XCTAssertEqual(kept?.source, original?.source)
            XCTAssertEqual(kept?.cues, original?.cues)
        }
        try await text.save(episode, language: "fr")
        let updated = try await text.read(episode.id)
        XCTAssertNotEqual(updated?.source.revision, original?.source.revision)
        XCTAssertEqual(updated?.source.publisher?.language, "fr")
        XCTAssertEqual(updated?.cues.first?.range, 4000..<6000)
        XCTAssertNil(updated?.source.alignedAudio)
        let folder = await text.directory
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names.count, 1)
        try Data("tampered".utf8).write(to: folder.appending(component: try XCTUnwrap(names.first)))
        do {
            _ = try await text.read(episode.id)
            XCTFail("Corrupted file readable")
        } catch CocoaError.fileReadCorruptFile {}
    }

    func testSameEnclosureAndDurationRequireExactMediaAndDocumentPair() async throws {
        let services = offlineServices()
        let (store, text, episode) = try await open(services)
        try await text.save(episode, language: "en")
        let saved = try await text.read(episode.id)
        let source = try XCTUnwrap(saved?.source)
        XCTAssertFalse(source.isAligned(with: nil))
        let catalog = try JSONEncoder().encode([show])
        let (_, loaded) = try await store.load(catalog: catalog)
        let downloads = Downloads(services: services)
        try await downloads.restore(store: store, library: loaded)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        let audio = try XCTUnwrap(downloads.verifiedMedia(for: episode))
        XCTAssertTrue(source.isAligned(with: audio.revision))
        let ad = try XCTUnwrap(Bundle.main.url(forResource: "FixtureAd", withExtension: "m4a"))
        XCTAssertEqual(try AVAudioFile(forReading: ad).length, try AVAudioFile(forReading: audio.url).length)
        // The original has a free M4A box so even the byte count is unchanged.
        let replacement = try Data(contentsOf: ad)
        XCTAssertEqual(replacement.count, try Data(contentsOf: audio.url).count)
        try replacement.write(to: audio.url, options: .atomic)
        XCTAssertNil(downloads.verifiedMedia(for: episode))
        await downloads.waitForIdle()
        let changed = try XCTUnwrap(downloads.verifiedMedia(for: episode))
        XCTAssertNotEqual(changed.revision, audio.revision)
        XCTAssertFalse(source.isAligned(with: changed.revision))
        let stillReadable = try await text.read(episode.id)
        XCTAssertEqual(stillReadable?.source, source)
        try await text.save(episode, language: "fr")
        let unverified = try await text.read(episode.id)
        XCTAssertFalse(try XCTUnwrap(unverified).source.isAligned(with: audio.revision))
    }

    func testRemovalPreservesMediaProgressAndOrderedMembership() async throws {
        let services = offlineServices()
        let catalog = try JSONEncoder().encode([show])
        let before: Library
        let episode: Episode
        let media: String
        do {
            let (store, text, item) = try await open(services)
            episode = item
            var state = Library()
            state.remember(item)
            state.records[item.id]?.position = 17.5
            state.playlists = [Playlist(id: "trip", name: "Trip", episodeIDs: [item.id])]
            state.queue.episodeIDs = [item.id]
            try await store.save(state, replacing: Library())
            let downloads = Downloads(services: services)
            try await downloads.restore(store: store, library: state)
            downloads.setTransfersAllowed(true)
            downloads.start(item)
            await downloads.waitForIdle()
            media = try XCTUnwrap(downloads.verifiedMedia(for: item)?.revision)
            before = try await store.load(catalog: catalog).1
            try await text.save(item, language: "en")
            try await text.remove(item.id)
            let folder = await text.directory
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
            try await store.checkpoint()
        }
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        let after = try await store.load(catalog: catalog).1
        XCTAssertEqual(before, after)
        XCTAssertEqual(downloads.verifiedMedia(for: episode)?.revision, media)
        let saved = try await TranscriptRepository(store: store, services: services).read(episode.id)
        XCTAssertNil(saved)
    }
}
#endif
