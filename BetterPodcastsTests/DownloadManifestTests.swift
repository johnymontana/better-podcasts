#if DEBUG
import AVFoundation
import CryptoKit
import Relate
import XCTest
@testable import RelatedPodcasts

@MainActor
func openDownloads(_ services: AppServices, catalog: Data) async throws -> (LibraryStore, Downloads) {
    let url = try XCTUnwrap(services.databaseURL)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let store = try await LibraryStore.open(at: url, embeddings: services.embeddings != nil)
    let (_, library) = try await store.load(catalog: catalog)
    let downloads = Downloads(services: services)
    try await downloads.restore(store: store, library: library)
    return (store, downloads)
}

@MainActor
final class DownloadManifestTests: XCTestCase {
    let episode = Episode(id: "clip", showID: "fixture", title: "Clip", summary: "",
                                  audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                                  published: nil, duration: 30)

    var catalog: Data {
        get throws {
            let show = Podcast(id: episode.showID, title: "Test", author: "", artwork: episode.audioURL,
                               feed: episode.audioURL, category: "", commentID: 50876124)
            return try JSONEncoder().encode([show])
        }
    }

    var clip: URL {
        get throws { try XCTUnwrap(Bundle.main.url(forResource: "FixtureClip", withExtension: "m4a")) }
    }

    func sandbox(id: String = UUID().uuidString) throws -> AppServices {
        let services = AppServices(environment: ["BP_TEST_LIBRARY": id])
        let root = services.downloadsDirectory
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        return services
    }

    private func suspended(_ session: URLSession) throws -> URLSessionDownloadTask {
        let task = session.downloadTask(with: episode.audioURL)
        task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
        return task
    }

    func testFilenameAloneCannotRestoreReadiness() async throws {
        let services = try sandbox()
        let fixture = try await LegacyLibraryFixture.write(to: XCTUnwrap(services.databaseURL))
        let episode = try XCTUnwrap(fixture.library.history.first)
        let path = services.downloadsDirectory.appending(component: episode.id + ".mp3")
        try Data("ID3 an error page".utf8).write(to: path)
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        XCTAssertNil(downloads.localURL(for: episode))
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .failed)
        let (_, state) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(state.records[episode.id]?.downloaded, false)
        XCTAssertEqual(state.history, fixture.library.history)
    }

    func testMigrateManualDownloadAndRecheckMissingAudioAfterRestore() async throws {
        let services = try sandbox()
        let fixture = try await LegacyLibraryFixture.write(to: XCTUnwrap(services.databaseURL))
        let episode = try XCTUnwrap(fixture.library.history.first)
        let path = services.downloadsDirectory.appending(component: episode.id + ".m4a")
        try FileManager.default.copyItem(at: clip, to: path)
        do {
            let (store, downloads) = try await openDownloads(services, catalog: catalog)
            XCTAssertEqual(downloads.localURL(for: episode), path)
            XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.manual])
            let values = try services.downloadsDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values.isExcludedFromBackup, true)
            try await store.checkpoint()
        }
        try FileManager.default.removeItem(at: path)
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        XCTAssertNil(downloads.localURL(for: episode))
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .missing)
        let (_, restored) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(restored.records[episode.id]?.downloaded, false)
        XCTAssertEqual(restored.records[episode.id]?.position, 23.125)
        XCTAssertEqual(restored.queue, fixture.library.queue)
    }

    func testOneTransferForMultipleListsAndManualPins() async throws {
        let services = try sandbox()
        do {
            let (store, downloads) = try await openDownloads(services, catalog: catalog)
            downloads.setTransfersAllowed(true)
            var transfers = 0
            downloads.connect { if !$0.downloaded { transfers += 1 } }
            downloads.start(episode, pin: .playlist("queue"))
            downloads.start(episode, pin: .playlist("weekend"))
            downloads.start(episode)
            downloads.start(episode)
            await downloads.waitForIdle()
            XCTAssertEqual(transfers, 1)
            XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.manual, .playlist("queue"), .playlist("weekend")])
            downloads.remove(episode, pin: .playlist("queue"))
            await downloads.waitForIdle()
            let paths = try FileManager.default.contentsOfDirectory(atPath: services.downloadsDirectory.path)
            XCTAssertEqual(paths, ["clip.m4a"])
            var stale = Library()
            stale.remember(episode)
            stale.records[episode.id]?.position = 4
            try await store.save(stale, replacing: Library())
            try await store.checkpoint()
        }
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        let (_, state) = try await store.load(catalog: catalog)
        XCTAssertEqual(state.records[episode.id]?.downloaded, true)
        XCTAssertEqual(state.records[episode.id]?.position, 4)
        XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.manual, .playlist("weekend")])
        downloads.remove(episode)
        await downloads.waitForIdle()
        let file = try XCTUnwrap(downloads.localURL(for: episode))
        downloads.remove(episode, pin: .playlist("weekend"))
        await downloads.waitForIdle()
        XCTAssertNil(downloads.localURL(for: episode))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(services.fixtures?.blocked, [:])
    }

    func testHTTPFailureTypeShortWriteAndErrorPageNeverBecomeReady() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let valid = try Data(contentsOf: clip)
        let bytes = Int64(valid.count)
        for (status, mime, payload, expected) in [(404, "audio/mp4", valid, bytes),
                                                 (206, "audio/mp4", valid, bytes),
                                                 (200, "text/html", valid, bytes),
                                                 (200, "audio/mp4", valid.dropLast(), bytes),
                                                 (200, "audio/mp4", Data("<html>Error</html>".utf8), -1)] {
            let temp = services.downloadsDirectory.appending(component: UUID().uuidString)
            try payload.write(to: temp)
            let response = HTTPURLResponse(url: episode.audioURL, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": mime])
            XCTAssertThrowsError(try files.stage(temp, episode: episode, taskID: 1,
                                                response: response, expected: expected))
        }
        let temp = services.downloadsDirectory.appending(component: "truncated")
        try valid.prefix(256).write(to: temp)
        let response = HTTPURLResponse(url: episode.audioURL, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/octet-stream"])
        let stage = try files.stage(temp, episode: episode, taskID: 1, response: response, expected: -1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        do {
            _ = try await files.verify(stage, for: episode, expected: nil)
            XCTFail("Truncated container passed decoding")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.final(episode, ext: "m4a").path))
    }

    func testRetryReplacesCorruptLegacyFileWithDifferentExtension() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let old = files.final(episode, ext: "mp3")
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            var library = Library()
            library.remember(episode)
            try await store.save(library, replacing: Library())
            try Data("ID3 an error page".utf8).write(to: old)
            try await store.checkpoint()
        }
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .failed)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.localURL(for: episode), files.final(episode, ext: "m4a"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        let persisted = try await store.downloadManifest()
        XCTAssertEqual(persisted[episode.id]?.audio?.ext, "m4a")
    }

    func testSameIdentityDurationAndSizeGetNewRevisionWhenBytesChange() async throws {
        let services = try sandbox()
        let file = services.downloadsDirectory.appending(component: "clip.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 240_000))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        samples.initialize(repeating: 0, count: Int(buffer.frameLength))
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            var state = Library()
            state.remember(episode)
            try await store.save(state, replacing: Library())
        }
        var revisions: Set<String> = []
        let ranking = AppModel.RankedSearch()
        for sample: Float in [0, 0.25] {
            samples[10_000] = sample
            try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
            let (store, downloads) = try await openDownloads(services, catalog: catalog)
            let manifest = try await store.downloadManifest()
            let audio = try XCTUnwrap(manifest[episode.id]?.audio)
            let bytes = try Data(contentsOf: file)
            XCTAssertEqual(audio.revision, Data(SHA256.hash(data: bytes)).base64EncodedString())
            XCTAssertEqual(downloads.localURL(for: episode), file)
            XCTAssertEqual(downloads.verifiedMedia(for: episode)?.revision, audio.revision)
            let ready = downloads.readyAudio(for: episode.showID)
            let pending = ranking.availability(for: ready)
            XCTAssertTrue(pending.checking)
            XCTAssertTrue(pending.local.isEmpty)
            await ranking.checkAudio(ready, using: downloads)
            let verified = ranking.availability(for: ready)
            XCTAssertFalse(verified.checking)
            XCTAssertEqual(verified.local, [episode.id])
            revisions.insert(audio.revision)
        }
        XCTAssertEqual(revisions.count, 2)
    }

    func testStaleProgressCannotRestoreRevokedPinsOrOverwriteAReplacement() async throws {
        let services = try sandbox()
        let (store, _) = try await openDownloads(services, catalog: catalog)
        let revoked = DownloadManifest(state: .missing, pins: [])
        let replacement = DownloadManifest(state: .pending, pins: [.playlist("queue")], taskID: 8, receivedBytes: 50)
        for current in [revoked, replacement] {
            try await store.saveDownload(current, for: episode)
            let stale = try await store.saveDownloadProgress(id: episode.id, taskID: 7, written: 90, expected: 100)
            XCTAssertNil(stale)
            let saved = try await store.downloadManifest()
            XCTAssertEqual(saved[episode.id], current)
        }
        let delayed = try await store.saveDownloadProgress(id: episode.id, taskID: 8, written: 20, expected: 100)
        XCTAssertNil(delayed)
        let fresh = try await store.saveDownloadProgress(id: episode.id, taskID: 8, written: 80, expected: 100)
        XCTAssertEqual(fresh?.receivedBytes, 80)
        XCTAssertEqual(fresh?.pins, replacement.pins)
    }

    func testRestoredSuspendedTaskDeduplicationAndCancelBeforeLateCallback() async throws {
        let services = try sandbox()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = try suspended(session)
        let duplicate = try suspended(session)
        do {
            let (store, downloads) = try await openDownloads(services, catalog: catalog)
            try await downloads.reconcile(tasks: [task, duplicate])
            for byte in 1...400 {
                downloads.progress(episode.id, taskID: task.taskIdentifier, written: Int64(byte), expected: 1000)
            }
            downloads.progress(episode.id, taskID: task.taskIdentifier, written: 30, expected: 1000)
            await downloads.waitForIdle()
            XCTAssertEqual(task.state, .suspended)
            XCTAssertNotEqual(duplicate.state, .suspended)
            try await store.checkpoint()
        }
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        try await downloads.reconcile(tasks: [task])
        XCTAssertEqual(task.state, .suspended)
        XCTAssertEqual(downloads.progress(for: episode), 0.4)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: task.taskIdentifier)
        downloads.cancel(episode)
        downloads.progress(episode.id, taskID: task.taskIdentifier, written: 700, expected: 1000)
        downloads.received(episode, taskID: task.taskIdentifier, result: .success(stage))
        downloads.received(episode, taskID: task.taskIdentifier, result: .failure(URLError(.cancelled)))
        await downloads.waitForIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
        XCTAssertNil(downloads.localURL(for: episode))
        let items = try await store.downloadManifest()
        XCTAssertEqual(items[episode.id]?.pins, [])
        XCTAssertNil(items[episode.id]?.taskID)
    }

    func testLowStorageAndFailedRenamePreservePinsAndOfferRetry() async throws {
        let services = try sandbox()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = try suspended(session)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        try await downloads.reconcile(tasks: [task])
        downloads.received(episode, taskID: task.taskIdentifier, result: .failure(CocoaError(.fileWriteOutOfSpace)))
        await downloads.waitForIdle()
        let items = try await store.downloadManifest()
        XCTAssertEqual(items[episode.id]?.state, .failed)
        XCTAssertTrue(items[episode.id]?.retry?.contains("storage") == true)
        let blocked = files.final(episode, ext: "m4a")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .failed)
        XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.manual])
        XCTAssertNil(downloads.localURL(for: episode))
        XCTAssertTrue(FileManager.default.fileExists(atPath: blocked.path))
        try FileManager.default.removeItem(at: blocked)
        downloads.setTransfersAllowed(false)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.localURL(for: episode), blocked)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: services.downloadsDirectory.path), ["clip.m4a"])
    }

    func testShortcutCountsRestoredAndPlayedAudioAndRechecksOnForeground() async throws {
        let services = try sandbox()
        let fixture = try await LegacyLibraryFixture.write(to: XCTUnwrap(services.databaseURL))
        let history = fixture.library.history
        let played = try XCTUnwrap(history.first { fixture.library.records[$0.id]?.finished == true })
        let files = AudioFiles(directory: services.downloadsDirectory)
        for item in history { try FileManager.default.copyItem(at: clip, to: files.final(item, ext: "m4a")) }

        services.policy.setOffline(true)
        defer { services.policy.setOffline(false) }
        let app = AppModel(services: services)
        await app.load()
        let downloads = app.downloads
        let initial = try XCTUnwrap(downloads.countCheck)
        await initial.value
        XCTAssertEqual(downloads.verifiedEpisodeIDs, Set(history.map(\.id)))
        XCTAssertEqual(downloads.verifiedCount, 2)
        app.tripDraft.choice = .playlist("list")
        app.setOffline(false)
        app.setOffline(true)
        try await waitUntilOffline(app)
        XCTAssertEqual(downloads.countCheck, initial)
        XCTAssertEqual(downloads.verifiedEpisodeIDs, Set(history.map(\.id)))
        XCTAssertEqual(downloads.verifiedCount, 2)

        try FileManager.default.removeItem(at: files.final(played, ext: "m4a"))
        downloads.refreshVerifiedCount()
        await downloads.countCheck?.value
        XCTAssertEqual(downloads.verifiedEpisodeIDs, Set(history.map(\.id)).subtracting([played.id]))
        XCTAssertEqual(downloads.verifiedCount, 1)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.manifest[played.id]?.state, .missing)
        XCTAssertEqual(downloads.manifest[played.id]?.pins, [.manual])
        await app.checkpoint()
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testShortcutIgnoresPendingProgressAndPinEdits() async throws {
        let services = try sandbox()
        let (_, downloads) = try await openDownloads(services, catalog: catalog)
        downloads.connect { _ in }
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        let check = try XCTUnwrap(downloads.countCheck)
        await check.value
        XCTAssertEqual(downloads.verifiedEpisodeIDs, [episode.id])
        XCTAssertEqual(downloads.verifiedCount, 1)
        downloads.start(episode, pin: .playlist("queue"))
        await downloads.waitForIdle()

        let pending = FixtureServices.tripEpisodes(count: 1, showID: episode.showID)[0]
        let transfer = FixtureTransfer(id: 8)
        transfer.taskDescription = String(decoding: try JSONEncoder().encode(pending), as: UTF8.self)
        try await downloads.reconcile(tasks: [transfer])
        downloads.progress(pending.id, taskID: 8, written: 40, expected: 100)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.progress(for: pending), 0.4)
        XCTAssertEqual(downloads.countCheck, check)
        XCTAssertEqual(downloads.verifiedEpisodeIDs, [episode.id])
        XCTAssertEqual(downloads.verifiedCount, 1)
        downloads.remove(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.playlist("queue")])
        XCTAssertEqual(downloads.countCheck, check)
        XCTAssertEqual(downloads.verifiedEpisodeIDs, [episode.id])
        XCTAssertEqual(downloads.verifiedCount, 1)
        downloads.remove(episode, pin: .playlist("queue"))
        await downloads.waitForIdle()
        await downloads.countCheck?.value
        XCTAssertTrue(downloads.verifiedEpisodeIDs.isEmpty)
        XCTAssertEqual(downloads.verifiedCount, 0)
    }

    func testShortcutDiscardsLateResultAfterSameIDReplacement() async throws {
        let services = try sandbox()
        let (_, downloads) = try await openDownloads(services, catalog: catalog)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        let original = try XCTUnwrap(downloads.manifest[episode.id]?.audio)
        let file = try XCTUnwrap(downloads.localURL(for: episode))
        try Data(contentsOf: clip).write(to: file, options: .atomic)

        // The first check finds the old stamp missing. Let local recovery
        // verify and publish the replacement before releasing that zero.
        var held: CheckedContinuation<Void, Never>?
        services.fixtures?.beforePublishingDownloadCount = {
            if held == nil { await withCheckedContinuation { held = $0 } }
        }
        downloads.connect { _ in }
        let old = try XCTUnwrap(downloads.countCheck)
        try await waitUntil { held != nil }
        defer { held?.resume() }
        await downloads.waitForIdle()
        XCTAssertNotEqual(downloads.manifest[episode.id]?.audio, original)
        XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.manual])
        guard let replacement = downloads.countCheck, replacement != old else {
            return XCTFail("A new recording under the same ID needs its own check")
        }
        await replacement.value
        XCTAssertEqual(downloads.verifiedEpisodeIDs, [episode.id])
        XCTAssertEqual(downloads.verifiedCount, 1)
        held?.resume()
        held = nil
        await old.value
        XCTAssertEqual(downloads.verifiedEpisodeIDs, [episode.id])
        XCTAssertEqual(downloads.verifiedCount, 1)
        XCTAssertEqual(services.fixtures?.dispatched, [.backgroundTransfer: 1])
    }

    func testShowAudioSnapshotRechecksFilesWithoutChangingManualPins() async throws {
        let services = try sandbox()
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        let audio = downloads.readyAudio(for: episode.showID)
        XCTAssertTrue(downloads.readyAudio(for: "other").isEmpty)
        let ready = try await downloads.verifiedIDs(in: audio)
        XCTAssertEqual(ready, [episode.id])
        try FileManager.default.removeItem(at: XCTUnwrap(downloads.localURL(for: episode)))
        let afterLoss = try await downloads.verifiedIDs(in: audio)
        XCTAssertTrue(afterLoss.isEmpty)
        await downloads.waitForIdle()
        let items = try await store.downloadManifest()
        XCTAssertEqual(items[episode.id]?.state, .missing)
        XCTAssertEqual(items[episode.id]?.pins, [.manual])
        XCTAssertTrue(downloads.readyAudio(for: episode.showID).isEmpty)
    }

    func testPointOfUseLockedThenMissingFile() async throws {
        let services = try sandbox()
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        let file = try XCTUnwrap(downloads.localURL(for: episode))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertNil(downloads.localURL(for: episode))
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .failed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let dispatched = services.fixtures?.dispatched
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(services.fixtures?.dispatched, dispatched)
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .failed)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try await downloads.reconcile(tasks: [])
        XCTAssertEqual(downloads.localURL(for: episode), file)
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(downloads.localURL(for: episode))
        await downloads.waitForIdle()
        let items = try await store.downloadManifest()
        XCTAssertEqual(items[episode.id]?.state, .missing)
    }

    func testDuplicateCallbacksAndExactlyOneBackgroundCompletionAfterCommit() async throws {
        let services = try sandbox()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = try suspended(session)
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        try await downloads.reconcile(tasks: [task])
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: task.taskIdentifier)
        var completions = 0
        downloads.beginDelivery {
            completions += 1
            XCTAssertNotNil(downloads.localURL(for: self.episode))
        }
        downloads.received(episode, taskID: task.taskIdentifier, result: .success(stage))
        downloads.received(episode, taskID: task.taskIdentifier, result: .success(stage))
        downloads.received(episode, taskID: task.taskIdentifier, result: .failure(URLError(.cancelled)))
        downloads.urlSessionDidFinishEvents(forBackgroundURLSession: session)
        downloads.urlSessionDidFinishEvents(forBackgroundURLSession: session)
        await Task.yield()
        await downloads.waitForIdle()
        XCTAssertEqual(completions, 1)
        let items = try await store.downloadManifest()
        XCTAssertEqual(items[episode.id]?.state, .ready)
        XCTAssertNil(items[episode.id]?.taskID)
        XCTAssertEqual(items[episode.id]?.receivedBytes, Int64(try Data(contentsOf: clip).count))
    }
}
#endif
