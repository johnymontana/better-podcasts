#if DEBUG
import AVFoundation
import CryptoKit
import Relate
import XCTest
@testable import BetterPodcasts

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
    private let episode = Episode(id: "clip", showID: "fixture", title: "Clip", summary: "",
                                  audioURL: URL(string: "https://fixtures.invalid/clip.m4a")!,
                                  published: nil, duration: 30)

    private var catalog: Data {
        get throws {
            let show = Podcast(id: episode.showID, title: "Test", author: "", artwork: episode.audioURL,
                               feed: episode.audioURL, category: "", commentID: 50876124)
            return try JSONEncoder().encode([show])
        }
    }

    private var clip: URL {
        get throws { try XCTUnwrap(Bundle.main.url(forResource: "FixtureClip", withExtension: "m4a")) }
    }

    private func sandbox(id: String = UUID().uuidString) throws -> AppServices {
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

    func testQueuedCompletionAfterReconciliationFailurePreservesRetryPins() async throws {
        let services = try sandbox()
        let downloads = Downloads(services: services)
        let url = try XCTUnwrap(services.databaseURL)
        // Losing the parent show makes reconciliation fail when it marks task 6 interrupted.
        do {
            let store = try await LibraryStore.open(at: url)
            try await store.db.write("CREATE (:Podcast {id: \(episode.showID)})")
            try await store.saveDownload(.init(state: .pending, taskID: 6), for: episode)
            try await store.db.write("MATCH (p:Podcast) DETACH DELETE p")
            var library = Library()
            library.remember(episode)
            do {
                try await downloads.restore(store: store, library: library)
                XCTFail("Reconciliation needed a parent show")
            } catch CocoaError.fileWriteUnknown {}
        }

        let store = try await LibraryStore.open(at: url)
        _ = try await store.load(catalog: catalog)
        let pending = DownloadManifest(state: .pending, pins: [.playlist("queue")], taskID: 7)
        try await store.saveDownload(pending, for: episode)
        let (_, library) = try await store.load(catalog: catalog)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let inaccessible = services.downloadsDirectory.appending(component: ".clip.5.m4a")
        try FileManager.default.createDirectory(at: inaccessible, withIntermediateDirectories: false)
        let obsolete = try await files.stageFixture(clip, episode: episode, taskID: 6)
        let staged = try await files.stageFixture(clip, episode: episode, taskID: 7)
        // The stale manifest would discard task 7's file. Only Retry knows its pins.
        var warnings: [String] = []
        downloads.onError = { warnings.append($0) }
        downloads.received(episode, taskID: 5, result: .success(inaccessible))
        downloads.received(episode, taskID: 6, result: .success(obsolete))
        downloads.received(episode, taskID: 7, result: .success(staged))
        var completions = 0
        downloads.beginDelivery {
            completions += 1
            XCTAssertNotNil(downloads.localURL(for: self.episode))
        }
        downloads.endDelivery()
        await downloads.waitForIdle()
        XCTAssertEqual(completions, 0)
        try await downloads.restore(store: store, library: library)
        await downloads.waitForIdle()
        XCTAssertEqual(completions, 1)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: inaccessible.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: obsolete.path))
        let persisted = try await store.downloadManifest()
        let restored = downloads.connect { _, _ in }
        XCTAssertEqual(restored[episode.id]?.downloaded, true)
        XCTAssertNotNil(downloads.localURL(for: episode))
        XCTAssertEqual(persisted[episode.id]?.state, .ready)
        XCTAssertEqual(persisted[episode.id]?.pins, pending.pins)
        XCTAssertEqual(downloads.manifest, persisted)
    }

    func testFailedBackgroundLaunchCannotFinishTheNextDelivery() async throws {
        var services = try sandbox()
        services.fixtures = FixtureServices(openFailures: "full", forbidRequests: true)
        services.policy.setOffline(true)
        defer { services.policy.setOffline(false) }
        let app = AppModel(services: services)
        var finished: [Int] = []
        app.handleBackgroundDownloads { finished.append(1) }
        app.downloads.endDelivery()
        await app.load()
        await app.downloads.waitForIdle()
        XCTAssertEqual(app.startupError?.category, .lowSpace)
        XCTAssertEqual(finished, [1])

        let item = Episode(id: "second", showID: "1050462261", title: "Second", summary: "",
                           audioURL: episode.audioURL, published: nil, duration: 30)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: item, taskID: 8)
        app.handleBackgroundDownloads { [weak app] in
            XCTAssertNotNil(app?.downloads.localURL(for: item))
            finished.append(2)
        }
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertEqual(finished, [1])
        app.downloads.received(item, taskID: 8, result: .success(stage))
        app.downloads.endDelivery()
        await app.downloads.waitForIdle()
        XCTAssertEqual(finished, [1, 2])
        XCTAssertEqual(app.library.records[item.id]?.downloaded, true)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testFailedOpenStillWaitsForSessionAndSuspendsTransfers() async throws {
        var services = try sandbox()
        let fixtures = FixtureServices(openFailures: "full", forbidRequests: true)
        let task = FixtureTransfer(id: 8)
        task.resume()
        fixtures.transfers = [task]
        services.fixtures = fixtures
        let app = AppModel(services: services)
        var completions = 0
        app.handleBackgroundDownloads { completions += 1 }
        await app.load()
        await app.downloads.waitForIdle()
        XCTAssertEqual(app.startupError?.category, .lowSpace)
        XCTAssertEqual(task.state, .suspended)
        XCTAssertEqual(completions, 0)
        app.downloads.endDelivery()
        await app.downloads.waitForIdle()
        XCTAssertEqual(completions, 1)
    }

    func testBlockedLegacyMoveRetriesWithoutInventingAPin() async throws {
        let services = try sandbox()
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        let final = files.final(episode, ext: "m4a")
        try FileManager.default.createDirectory(at: final, withIntermediateDirectories: false)
        downloads.received(episode, taskID: 8, result: .success(stage))
        await downloads.waitForIdle()
        XCTAssertNil(downloads.manifest[episode.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: stage.path))
        try FileManager.default.removeItem(at: final)
        try await downloads.reconcile(tasks: [])
        let manifest = try await store.downloadManifest()
        XCTAssertEqual(manifest[episode.id]?.pins, [.manual])
        XCTAssertEqual(downloads.localURL(for: episode), final)
    }

    func testBlockedMovePreservesSavedEpisodeAndStageAcrossRelaunch() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let final = files.final(episode, ext: "m4a")
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            var library = Library()
            library.remember(episode)
            library.records[episode.id]?.saved = true
            library.records[episode.id]?.position = 23
            try await store.save(library, replacing: Library())
        }
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        try FileManager.default.createDirectory(at: final, withIntermediateDirectories: false)
        for launch in 0..<2 {
            let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
            let (_, library) = try await store.load(catalog: catalog)
            let downloads = Downloads(services: services)
            if launch == 0 { downloads.received(episode, taskID: 8, result: .success(stage)) }
            try await downloads.restore(store: store, library: library)
            try await downloads.reconcile(tasks: [])
            let items = try await store.downloadManifest()
            XCTAssertNil(items[episode.id])
            XCTAssertNil(downloads.localURL(for: episode))
            XCTAssertTrue(FileManager.default.fileExists(atPath: stage.path))
        }
        try FileManager.default.removeItem(at: final)
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        let manifest = try await store.downloadManifest()
        XCTAssertEqual(manifest[episode.id]?.pins, [.manual])
        XCTAssertEqual(downloads.localURL(for: episode), final)
        let (_, restored) = try await store.load(catalog: catalog)
        XCTAssertEqual(restored.records[episode.id]?.saved, true)
        XCTAssertEqual(restored.records[episode.id]?.position, 23)
    }

    func testColdLaunchRecoversStagedAudioAfterBackgroundOpenFailure() async throws {
        var services = try sandbox()
        services.fixtures = FixtureServices(openFailures: "full", forbidRequests: true)
        services.policy.setOffline(true)
        defer { services.policy.setOffline(false) }
        let files = AudioFiles(directory: services.downloadsDirectory)
        do {
            let app = AppModel(services: services)
            var ended = false
            let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
            app.handleBackgroundDownloads { ended = true }
            app.downloads.received(episode, taskID: 8, result: .success(stage))
            app.downloads.endDelivery()
            await app.load()
            await app.downloads.waitForIdle()
            XCTAssertEqual(app.startupError?.category, .lowSpace)
            XCTAssertTrue(ended)
            XCTAssertTrue(FileManager.default.fileExists(atPath: stage.path))
        }
        for _ in 0..<2 {
            let (store, downloads) = try await openDownloads(services, catalog: catalog)
            XCTAssertEqual(downloads.localURL(for: episode), files.final(episode, ext: "m4a"))
            XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.manual])
            try await store.checkpoint()
        }
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testFirstManifestWriteFailureAfterMoveRecoversOnRetryAndReopen() async throws {
        try await checkFirstManifestWriteFailure(retryInProcess: true)
        try await checkFirstManifestWriteFailure(retryInProcess: false)
    }

    private func checkFirstManifestWriteFailure(retryInProcess: Bool) async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        let final = files.final(episode, ext: "m4a")
        do {
            let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
            let downloads = Downloads(services: services)
            downloads.received(episode, taskID: 8, result: .success(stage))
            do {
                // The missing show makes the first save fail after moving the file.
                try await downloads.restore(store: store, library: Library())
                XCTFail("Saved audio without a parent show")
            } catch CocoaError.fileWriteUnknown {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: final.path))
            XCTAssertEqual(try AudioFiles.Transfer.read(from: final)?.taskID, 8)
            let (_, library) = try await store.load(catalog: catalog)
            XCTAssertNil(library.records[episode.id])
            if retryInProcess {
                try await downloads.restore(store: store, library: library)
                XCTAssertEqual(downloads.localURL(for: episode), final)
            }
            try await store.checkpoint()
        }
        for _ in 0..<2 {
            let (store, reopened) = try await openDownloads(services, catalog: catalog)
            XCTAssertEqual(reopened.manifest[episode.id]?.pins, [.manual])
            XCTAssertEqual(reopened.localURL(for: episode), final)
            XCTAssertNil(try AudioFiles.Transfer.read(from: final))
            try await store.checkpoint()
        }
    }

    func testColdRecoveryRespectsCancellationAndNewerTransfer() async throws {
        for (cancelled, moved) in [(true, false), (true, true), (false, true)] {
            let services = try sandbox()
            let files = AudioFiles(directory: services.downloadsDirectory)
            let owner = cancelled ? DownloadManifest(state: .missing, pins: [])
                : DownloadManifest(state: .pending, pins: [.playlist("queue")], taskID: 9)
            do {
                let (store, _) = try await openDownloads(services, catalog: catalog)
                try await store.saveDownload(owner, for: episode)
            }
            let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
            if moved { _ = try await files.verify(stage, for: episode, expected: nil) }
            for _ in 0..<2 {
                let (_, downloads) = try await openDownloads(services, catalog: catalog)
                XCTAssertNil(downloads.localURL(for: episode))
                XCTAssertEqual(downloads.manifest[episode.id]?.pins, owner.pins)
                XCTAssertEqual(downloads.manifest[episode.id]?.taskID, owner.taskID)
                XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: files.final(episode, ext: "m4a").path))
            }
        }
    }

    func testConflictingTransferCannotClaimStageByFilenameOnRetry() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            try await store.saveDownload(.init(state: .pending, taskID: 8), for: episode)
        }
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        try AudioFiles.Transfer(episode: episode, taskID: 9).attach(to: stage)
        do {
            let (_, downloads) = try await openDownloads(services, catalog: catalog)
            downloads.received(episode, taskID: 8, result: .success(stage))
            downloads.start(episode)
            await downloads.waitForIdle()
            XCTAssertNil(downloads.localURL(for: episode))
            XCTAssertEqual(downloads.manifest[episode.id]?.taskID, 8)
            XCTAssertTrue(FileManager.default.fileExists(atPath: stage.path))
        }
        try AudioFiles.Transfer(episode: episode, taskID: 8).attach(to: stage)
        let final = files.final(episode, ext: "m4a")
        do {
            let (_, downloads) = try await openDownloads(services, catalog: catalog)
            XCTAssertEqual(downloads.localURL(for: episode), final)
        }
        // A committed stamp still identifies the file if cleanup was interrupted.
        try AudioFiles.Transfer(episode: episode, taskID: 8).attach(to: final)
        let (_, restored) = try await openDownloads(services, catalog: catalog)
        XCTAssertEqual(restored.localURL(for: episode), final)
        XCTAssertNil(try AudioFiles.Transfer.read(from: final))
    }

    func testCancelledDuplicateCannotClaimSuspendedLegacyTransfer() async throws {
        let services = try sandbox()
        let task = FixtureTransfer(id: 8)
        task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
        services.fixtures?.transfers = [task]
        let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
        let (_, library) = try await store.load(catalog: catalog)
        let downloads = Downloads(services: services)
        downloads.received(episode, taskID: 7, result: .failure(URLError(.cancelled)))
        try await downloads.restore(store: store, library: library)
        let manifest = try await store.downloadManifest()
        XCTAssertEqual(manifest[episode.id]?.state, .pending)
        XCTAssertEqual(manifest[episode.id]?.taskID, task.taskIdentifier)
        XCTAssertEqual(task.state, .suspended)
    }

    func testLegacyCompletionSurvivesDuplicateCancellationInEitherOrder() async throws {
        for successFirst in [false, true] {
            let services = try sandbox()
            do {
                let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
                let (_, library) = try await store.load(catalog: catalog)
                let downloads = Downloads(services: services)
                let files = AudioFiles(directory: services.downloadsDirectory)
                let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
                let events: [(Int, Result<URL, Error>)] = [
                    (7, .failure(URLError(.cancelled))), (8, .success(stage))
                ]
                for (id, result) in successFirst ? events.reversed() : events {
                    downloads.received(episode, taskID: id, result: result)
                }
                try await downloads.restore(store: store, library: library)
                XCTAssertNotNil(downloads.localURL(for: episode))
                try await store.checkpoint()
            }
            let (_, reopened) = try await openDownloads(services, catalog: catalog)
            XCTAssertEqual(reopened.manifest[episode.id]?.pins, [.manual])
            XCTAssertEqual(reopened.manifest[episode.id]?.state, .ready)
            XCTAssertNotNil(reopened.localURL(for: episode))
        }
    }

    func testDeferredOutOfSpacePreservesActionableRetry() async throws {
        let services = try sandbox()
        let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
        _ = try await store.load(catalog: catalog)
        try await store.saveDownload(.init(state: .pending, taskID: 7), for: episode)
        let (_, library) = try await store.load(catalog: catalog)
        let downloads = Downloads(services: services)
        var pressure = 0
        downloads.onStoragePressure = { pressure += 1 }
        downloads.received(episode, taskID: 7, result: .failure(POSIXError(.ENOSPC)))
        try await downloads.restore(store: store, library: library)
        let manifest = try await store.downloadManifest()
        XCTAssertEqual(pressure, 1)
        XCTAssertEqual(manifest[episode.id]?.state, .failed)
        XCTAssertEqual(manifest[episode.id]?.retry, "Free some storage, then tap Download to try again.")
    }

    func testOfflineLaunchAdoptsCompletionsBeforeAndDuringRestore() async throws {
        let id = UUID().uuidString
        let services = try sandbox(id: id)
        services.policy.setOffline(true)
        defer { services.policy.setOffline(false) }
        let listener = AppServices(environment: ["BP_TEST_LIBRARY": id])
        XCTAssertEqual(listener.policy.state, .stopping)
        let app = AppModel(services: listener)
        let files = AudioFiles(directory: services.downloadsDirectory)
        func clipEpisode(_ id: String) -> Episode {
            Episode(id: id, showID: "1050462261", title: id, summary: "",
                    audioURL: episode.audioURL, published: nil, duration: 30)
        }
        let first = clipEpisode("earlier")
        let second = clipEpisode("later")
        let early = try await files.stageFixture(clip, episode: first, taskID: 8)
        // Make the second file invisible to the initial inventory scan.
        let holding = services.downloadsDirectory.deletingLastPathComponent().appending(component: "Waiting")
        try FileManager.default.createDirectory(at: holding, withIntermediateDirectories: false)
        let waiting = try await AudioFiles(directory: holding).stageFixture(clip, episode: second, taskID: 9)
        let late = services.downloadsDirectory.appending(component: waiting.lastPathComponent)
        app.downloads.connect { [weak app] changed, ready in
            if changed.id == first.id, ready {
                do { try FileManager.default.moveItem(at: waiting, to: late) }
                catch { return XCTFail("Could not deliver the late fixture") }
                app?.downloads.received(second, taskID: 9, result: .success(late))
            }
        }
        app.downloads.received(first, taskID: 8, result: .success(early))
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertEqual(app.policy.state, .offline)
        for item in [first, second] {
            XCTAssertEqual(app.library.records[item.id]?.downloaded, true)
            XCTAssertNotNil(app.downloads.localURL(for: item))
        }
        XCTAssertEqual(listener.fixtures?.dispatched, [:])
    }

    func testRecoveredEpisodeCanPlayFromARetiredShowOnFirstLaunch() async throws {
        let services = try sandbox()
        services.policy.setOffline(true)
        defer { services.policy.setOffline(false) }
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            try await store.checkpoint()
        }
        let files = AudioFiles(directory: services.downloadsDirectory)
        _ = try await files.stageFixture(clip, episode: episode, taskID: 8)
        let app = AppModel(services: services)
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertFalse(app.catalog.contains { $0.id == episode.showID })
        XCTAssertEqual(app.library.retainedShows.map(\.id), [episode.showID])
        XCTAssertTrue(app.play(episode, localOnly: true))
        app.player.pause()
        XCTAssertEqual(services.fixtures?.dispatched, [:])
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
            downloads.connect { _, ready in if !ready { transfers += 1 } }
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

    func testCrashOnEachSideOfRenameReopensExactlyOneFile() async throws {
        // The invalid copy can sort before or after the new .m4a.
        for (moved, oldExtension) in [(false, "mp3"), (true, "mp3"), (true, "aac")] {
            let services = try sandbox()
            let files = AudioFiles(directory: services.downloadsDirectory)
            do {
                let (store, _) = try await openDownloads(services, catalog: catalog)
                var library = Library()
                library.remember(episode)
                library.records[episode.id]?.position = 19
                library.records[episode.id]?.lastPlayed = 20
                try await store.save(library, replacing: Library())
                try Data("ID3 an error page".utf8).write(to: files.final(episode, ext: oldExtension))
                try await store.saveDownload(DownloadManifest(state: .pending, taskID: 2), for: episode)
                let stage = try await files.stageFixture(clip, episode: episode, taskID: 2)
                if moved { _ = try await files.verify(stage, for: episode, expected: nil) }
                try await store.checkpoint()
            }
            for _ in 0..<2 {
                let (store, downloads) = try await openDownloads(services, catalog: catalog)
                XCTAssertEqual(downloads.localURL(for: episode), files.final(episode, ext: "m4a"))
                XCTAssertEqual(downloads.manifest[episode.id]?.pins, [.manual])
                let (_, state) = try await store.load(catalog: catalog)
                XCTAssertEqual(state.history, [episode])
                XCTAssertEqual(state.records[episode.id]?.position, 19)
                XCTAssertEqual(state.records[episode.id]?.downloaded, true)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: services.downloadsDirectory.path),
                               ["clip.m4a"])
                try await store.checkpoint()
            }
        }
    }

    func testMovedTransferBeatsOlderPlayableFile() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let old = files.final(episode, ext: "caf")
        let final = files.final(episode, ext: "m4a")
        let revision = Data(SHA256.hash(data: try Data(contentsOf: clip))).base64EncodedString()
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            try await store.saveDownload(.init(state: .pending, taskID: 2), for: episode)
            try makePlayableCAF(at: old)
            _ = try await files.verify(old, for: episode, expected: nil)
            let stage = try await files.stageFixture(clip, episode: episode, taskID: 2)
            _ = try await files.verify(stage, for: episode, expected: nil)
        }
        for _ in 0..<2 {
            let (_, downloads) = try await openDownloads(services, catalog: catalog)
            XCTAssertEqual(downloads.localURL(for: episode), final)
            XCTAssertEqual(downloads.manifest[episode.id]?.audio?.revision, revision)
            XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        }
    }

    func testFirstInteractionUsesCurrentListingWhenRecoveringAnOlderTransfer() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let current = Episode(id: episode.id, showID: episode.showID, title: "Corrected title",
                              summary: "", audioURL: episode.audioURL, published: nil, duration: 31)
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            try await store.db.write("""
                MATCH (p:Podcast {id: \(current.showID)})
                CREATE (p)-[:PUBLISHED]->(e:Episode) SET e += \(try CypherValue(encoding: current))
                """)
            _ = try await files.stageFixture(clip, episode: episode, taskID: 8)
        }
        for _ in 0..<2 {
            let (_, downloads) = try await openDownloads(services, catalog: catalog)
            let records = downloads.connect { _, _ in }
            XCTAssertEqual(records[episode.id]?.episode, current)
            XCTAssertEqual(records[episode.id]?.downloaded, true)
        }
    }

    private func makePlayableCAF(at old: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000))
        buffer.frameLength = buffer.frameCapacity
        try XCTUnwrap(buffer.floatChannelData)[0].initialize(repeating: 0, count: 8_000)
        try AVAudioFile(forWriting: old, settings: format.settings).write(from: buffer)
    }

    func testBlockedNewerTransferWinsRegardlessOfDeliveryOrder() async throws {
        for order in [[], [7, 8], [8, 7]] {
            let services = try sandbox()
            let files = AudioFiles(directory: services.downloadsDirectory)
            let old = files.final(episode, ext: "caf")
            try makePlayableCAF(at: old)
            let older = try await files.stageFixture(old, episode: episode, taskID: 7)
            try FileManager.default.removeItem(at: old)
            let newer = try await files.stageFixture(clip, episode: episode, taskID: 8)
            let final = files.final(episode, ext: "m4a")
            try FileManager.default.createDirectory(at: final, withIntermediateDirectories: false)
            do {
                let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
                let (_, library) = try await store.load(catalog: catalog)
                let downloads = Downloads(services: services)
                for task in order {
                    downloads.received(episode, taskID: task, result: .success(task == 7 ? older : newer))
                }
                try await downloads.restore(store: store, library: library)
                XCTAssertNil(downloads.manifest[episode.id])
                XCTAssertTrue(FileManager.default.fileExists(atPath: newer.path))
            }
            try FileManager.default.removeItem(at: final)
            for _ in 0..<2 {
                let (_, downloads) = try await openDownloads(services, catalog: catalog)
                XCTAssertEqual(downloads.localURL(for: episode), final)
                XCTAssertFalse(FileManager.default.fileExists(atPath: older.path))
            }
        }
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

    func testRestoredSuspendedTaskDeduplicationAndCancelBeforeLateCallback() async throws {
        let services = try sandbox()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = try suspended(session)
        let duplicate = try suspended(session)
        do {
            let (store, downloads) = try await openDownloads(services, catalog: catalog)
            try await downloads.reconcile(tasks: [task, duplicate])
            downloads.progress(episode, taskID: task.taskIdentifier, written: 400, expected: 1000)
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
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try await downloads.reconcile(tasks: [])
        XCTAssertEqual(downloads.localURL(for: episode), file)
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(downloads.localURL(for: episode))
        await downloads.waitForIdle()
        let items = try await store.downloadManifest()
        XCTAssertEqual(items[episode.id]?.state, .missing)
    }

    func testPendingMovedFileSurvivesLockAndDuplicateCancellation() async throws {
        for locked in [true, false] {
            let services = try sandbox()
            let files = AudioFiles(directory: services.downloadsDirectory)
            let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
            let final = files.final(episode, ext: "m4a")
            do {
                let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
                _ = try await store.load(catalog: catalog)
                try await store.saveDownload(.init(state: .pending, pins: [.playlist("queue")], taskID: 8), for: episode)
                let (_, library) = try await store.load(catalog: catalog)
                let downloads = Downloads(services: services)
                if locked {
                    _ = try await files.verify(stage, for: episode, expected: nil)
                    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: final.path)
                } else {
                    downloads.received(episode, taskID: 8, result: .success(stage))
                    downloads.received(episode, taskID: 8, result: .failure(URLError(.cancelled)))
                }
                try await downloads.restore(store: store, library: library)
                if locked {
                    downloads.received(episode, taskID: 8, result: .failure(URLError(.cancelled)))
                    await downloads.waitForIdle()
                    XCTAssertNil(downloads.localURL(for: episode))
                    XCTAssertEqual(downloads.manifest[episode.id]?.taskID, 8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: final.path)
                } else {
                    XCTAssertEqual(downloads.localURL(for: episode), final)
                }
            }
            for _ in 0..<2 {
                let (_, restored) = try await openDownloads(services, catalog: catalog)
                XCTAssertEqual(restored.localURL(for: episode), final)
                XCTAssertEqual(restored.manifest[episode.id]?.pins, [.playlist("queue")])
            }
        }
    }

    func testUnreadableNewerStageDefersOlderCandidateUntilUnlock() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let older = try await files.stageFixture(clip, episode: episode, taskID: 7)
        let newer = try await files.stageFixture(clip, episode: episode, taskID: 8)
        // An unreadable identity cannot grant a pin or authorize fallback.
        try AudioFiles.Transfer(episode: episode, taskID: 9).attach(to: newer)
        do {
            let (_, downloads) = try await openDownloads(services, catalog: catalog)
            downloads.received(episode, taskID: 7, result: .success(older))
            await downloads.waitForIdle()
            XCTAssertNil(downloads.manifest[episode.id])
            XCTAssertTrue(FileManager.default.fileExists(atPath: older.path))
        }
        try AudioFiles.Transfer(episode: episode, taskID: 8).attach(to: newer)
        let expected = try VerifiedAudio.Stamp(newer)
        let (_, restored) = try await openDownloads(services, catalog: catalog)
        XCTAssertEqual(restored.manifest[episode.id]?.audio?.stamp, expected)
    }

    func testUnreadableAlternateCannotDisplaceLiveOrCommittedAudio() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let alternate = files.final(episode, ext: "caf")
        let (_, downloads) = try await openDownloads(services, catalog: catalog)
        let other = Episode(id: "other", showID: episode.showID, title: "Other", summary: "",
                            audioURL: episode.audioURL, published: nil, duration: 30)
        let task = FixtureTransfer(id: 8)
        task.countOfBytesExpectedToReceive = try VerifiedAudio.Stamp(clip).bytes
        task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
        try makePlayableCAF(at: alternate)
        try AudioFiles.Transfer(episode: other, taskID: 7).attach(to: alternate)
        try await downloads.reconcile(tasks: [task])
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .pending)
        XCTAssertEqual(downloads.manifest[episode.id]?.taskID, 8)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        _ = try await files.verify(stage, for: episode, expected: nil)
        try await downloads.reconcile(tasks: [])
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .ready)
        try makePlayableCAF(at: alternate)
        try AudioFiles.Transfer(episode: other, taskID: 7).attach(to: alternate)
        try await downloads.reconcile(tasks: [])
        XCTAssertEqual(downloads.localURL(for: episode), files.final(episode, ext: "m4a"))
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
