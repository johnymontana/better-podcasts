#if DEBUG
import AVFoundation
import CryptoKit
import Relate
import XCTest
@testable import BetterPodcasts

// MARK: - Background launches and callback delivery

extension DownloadManifestTests {
    func testDuplicateErrorsDuringFailedOpenSignalPressureOncePerTask() async throws {
        let services = try sandbox()
        let downloads = Downloads(services: services)
        let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
        let (_, library) = try await store.load(catalog: catalog)
        var pressure = 0
        downloads.onStoragePressure = { pressure += 1 }
        for _ in 0..<100 {
            for task in [7, 8] {
                downloads.received(episode, taskID: task, result: .failure(POSIXError(.ENOSPC)))
            }
        }
        try await downloads.restore(store: store, library: library)
        try await downloads.reconcile(tasks: [])
        XCTAssertEqual(pressure, 2)
        XCTAssertNil(downloads.manifest[episode.id])
    }

    func testFailedReplayKeepsTheUnwrittenFailureForAnotherOpen() async throws {
        let services = try sandbox()
        let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
        try await store.db.write("CREATE (:Podcast {id: \(episode.showID)})")
        try await store.saveDownload(.init(state: .pending, taskID: 7), for: episode)
        try await store.db.write("MATCH (p:Podcast) DETACH DELETE p")
        var library = Library()
        library.remember(episode)
        let downloads = Downloads(services: services)
        downloads.received(episode, taskID: 7, result: .failure(POSIXError(.ENOSPC)))
        downloads.received(episode, taskID: 7, result: .failure(URLError(.cancelled)))
        do {
            try await downloads.restore(store: store, library: library)
            XCTFail("Persisted the failure without its parent show")
        } catch CocoaError.fileWriteUnknown {}
        let (_, loaded) = try await store.load(catalog: catalog)
        try await downloads.restore(store: store, library: loaded)
        let item = try await store.downloadManifest()[episode.id]
        XCTAssertEqual(item?.state, .failed)
        XCTAssertNil(item?.taskID)
        XCTAssertEqual(item?.retry, "Free some storage, then tap Download to try again.")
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
        let restored = downloads.connect { _, _, _ in }.records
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
        app.downloads.connect { [weak app] changed, ready, _ in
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
}

// MARK: - Task ownership, cancellation and last-pin removal

extension DownloadManifestTests {
    func testCompletedTaskWithVanishedStageCanRetryImmediately() async throws {
        let services = try sandbox()
        let task = FixtureTransfer(id: 8)
        task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
        services.fixtures?.transfers = [task]
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        task.state = .completed
        downloads.received(episode, taskID: 8, result: .success(stage))
        try FileManager.default.removeItem(at: stage)
        await downloads.waitForIdle()
        let item = try await store.downloadManifest()[episode.id]
        XCTAssertEqual(item?.state, .failed)
        XCTAssertEqual(item?.pins, [.manual])
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 1)
        XCTAssertNotNil(downloads.localURL(for: episode))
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

    func testInaccessibleFolderStillReattachesSuspendedLegacyTransfer() async throws {
        let services = try sandbox()
        let task = FixtureTransfer(id: 8)
        task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
        services.fixtures?.transfers = [task]
        let folder = services.downloadsDirectory.path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        let manifest = try await store.downloadManifest()
        XCTAssertEqual(manifest[episode.id]?.taskID, 8)
        XCTAssertEqual(manifest[episode.id]?.state, .pending)
        XCTAssertEqual(task.resumes, 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(task.resumes, 1)
        XCTAssertEqual(downloads.manifest[episode.id]?.taskID, 8)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testInaccessibleFolderDefersDuplicateCancellationUntilUnlock() async throws {
        let services = try sandbox()
        let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
        _ = try await store.load(catalog: catalog)
        try await store.saveDownload(.init(state: .pending, taskID: 8), for: episode)
        let (_, library) = try await store.load(catalog: catalog)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        let downloads = Downloads(services: services)
        downloads.received(episode, taskID: 8, result: .success(stage))
        downloads.received(episode, taskID: 8, result: .failure(URLError(.cancelled)))
        let folder = services.downloadsDirectory.path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        try await downloads.restore(store: store, library: library)
        XCTAssertEqual(downloads.manifest[episode.id]?.taskID, 8)
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .failed)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.localURL(for: episode), files.final(episode, ext: "m4a"))
        XCTAssertEqual(services.fixtures?.dispatched, [:])
    }

    func testLastPinCleanupResumesAfterLockOrInterruptedRemoval() async throws {
        for (locked, replaced) in [(true, false), (false, false), (false, true)] {
            let services = try sandbox()
            let files = AudioFiles(directory: services.downloadsDirectory)
            let file = files.final(episode, ext: "m4a")
            _ = try await files.stageFixture(clip, episode: episode, taskID: 8)
            do {
                let (store, downloads) = try await openDownloads(services, catalog: catalog)
                let audio = try XCTUnwrap(downloads.manifest[episode.id]?.audio)
                if locked {
                    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
                    downloads.cancel(episode)
                    await downloads.waitForIdle()
                    XCTAssertNil(downloads.localURL(for: episode))
                    let persisted = try await store.downloadManifest()
                    XCTAssertEqual(persisted[episode.id]?.pins, [])
                    XCTAssertEqual(persisted[episode.id]?.audio, audio)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                } else {
                    try await store.saveDownload(.init(state: .missing, pins: [], audio: audio), for: episode)
                    if replaced {
                        try Data(contentsOf: clip).write(to: file, options: .atomic)
                        XCTAssertNotEqual(try VerifiedAudio.Stamp(file), audio.stamp)
                    }
                }
            }
            for _ in 0..<2 {
                let (_, reopened) = try await openDownloads(services, catalog: catalog)
                XCTAssertEqual(FileManager.default.fileExists(atPath: file.path), replaced)
                XCTAssertNil(reopened.localURL(for: episode))
                XCTAssertNil(reopened.manifest[episode.id]?.audio)
                XCTAssertEqual(reopened.manifest[episode.id]?.pins, [])
            }
        }
    }

    func testConflictingStageCannotPreventLastPinCancellation() async throws {
        let services = try sandbox()
        let task = FixtureTransfer(id: 8)
        task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        try await downloads.reconcile(tasks: [task])
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        try AudioFiles.Transfer(episode: episode, taskID: 9).attach(to: stage)
        downloads.cancel(episode)
        await downloads.waitForIdle()
        let items = try await store.downloadManifest()
        XCTAssertEqual(items[episode.id]?.pins, [])
        XCTAssertNil(items[episode.id]?.taskID)
        XCTAssertEqual(task.state, .completed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stage.path))
    }

    func testQueuedSuccessSurvivesDuplicateCancellation() async throws {
        let services = try sandbox()
        do {
            let (store, library, stage) = try await pendingTransfer(in: services)
            let downloads = Downloads(services: services)
            downloads.received(episode, taskID: 8, result: .success(stage))
            downloads.received(episode, taskID: 8, result: .failure(URLError(.cancelled)))
            try await downloads.restore(store: store, library: library)
            XCTAssertNotNil(downloads.localURL(for: episode))
        }
        try await checkRecoveredQueuePin(in: services)
    }
}

// MARK: - Listener state and publisher metadata

extension DownloadManifestTests {
    func testRetiredShowArrivingAfterLaunchUpdatesTheLibraryOnce() async throws {
        let services = try sandbox()
        services.policy.setOffline(true)
        defer { services.policy.setOffline(false) }
        do {
            let (store, _) = try await openDownloads(services, catalog: catalog)
            try await store.checkpoint()
        }
        let app = AppModel(services: services)
        await app.load()
        XCTAssertNil(app.startupError)
        XCTAssertNil(app.shows[episode.showID])
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        app.downloads.received(episode, taskID: 8, result: .success(stage))
        app.downloads.received(episode, taskID: 8, result: .success(stage))
        await app.downloads.waitForIdle()
        XCTAssertEqual(app.shows[episode.showID]?.id, episode.showID)
        XCTAssertEqual(app.library.retainedShows.map(\.id), [episode.showID])
        XCTAssertTrue(app.play(episode, localOnly: true))
        app.player.pause()
        XCTAssertEqual(services.fixtures?.dispatched, [:])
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
            let records = downloads.connect { _, _, _ in }.records
            XCTAssertEqual(records[episode.id]?.episode, current)
            XCTAssertEqual(records[episode.id]?.downloaded, true)
        }
    }
}

// MARK: - Locked recordings and legacy recovery

extension DownloadManifestTests {
    func testLegacyRecordingRetriesLocallyAfterDirectoryUnlock() async throws {
        var services = try sandbox()
        services.fixtures = FixtureServices(forbidRequests: true) { XCTFail($0.localizedDescription) }
        let fixture = try await LegacyLibraryFixture.write(to: XCTUnwrap(services.databaseURL))
        let legacy = try XCTUnwrap(fixture.library.history.first)
        let folder = services.downloadsDirectory
        let file = AudioFiles(directory: folder).final(legacy, ext: "m4a")
        try FileManager.default.copyItem(at: clip, to: file)
        let stamp = try VerifiedAudio.Stamp(file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        let (store, downloads) = try await openDownloads(services, catalog: fixture.catalog)
        XCTAssertEqual(downloads.manifest[legacy.id]?.state, .failed)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        downloads.setTransfersAllowed(true)
        downloads.start(legacy)
        await downloads.waitForIdle()
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        XCTAssertEqual(downloads.localURL(for: legacy), file)
        XCTAssertEqual(downloads.manifest[legacy.id]?.audio?.stamp, stamp)
        let (_, library) = try await store.load(catalog: fixture.catalog)
        XCTAssertEqual(library.records[legacy.id]?.position, 23.125)
        XCTAssertEqual(library.queue, fixture.library.queue)
    }

    func testLockedLegacyFilePreventsFallbackToAnOlderContainer() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let preferred = files.final(episode, ext: "caf")
        let alternate = files.final(episode, ext: "m4a")
        let (store, downloads) = try await openDownloads(services, catalog: catalog)
        var library = Library()
        library.remember(episode)
        try await store.save(library, replacing: Library())
        try makePlayableCAF(at: preferred)
        try FileManager.default.copyItem(at: clip, to: alternate)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: preferred.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: preferred.path) }
        try await downloads.restore(store: store, library: library)
        XCTAssertNil(downloads.localURL(for: episode))
        XCTAssertTrue(FileManager.default.fileExists(atPath: alternate.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: preferred.path)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(downloads.localURL(for: episode), preferred)
        XCTAssertEqual(services.fixtures?.dispatched, [:])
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
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertNil(downloads.manifest[episode.id])
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        try FileManager.default.removeItem(at: final)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(services.fixtures?.dispatched, [:])
        let manifest = try await store.downloadManifest()
        XCTAssertEqual(manifest[episode.id]?.pins, [.manual])
        XCTAssertEqual(downloads.localURL(for: episode), final)
    }

    func testLockedMovedAudioRecoversOnReopen() async throws {
        let services = try sandbox()
        _ = try await unlockMovedTransfer(in: services)
        try await checkRecoveredQueuePin(in: services)
    }

    func testLockedMovedAudioRetriesLocallyBeforeReopen() async throws {
        let services = try sandbox()
        do {
            let downloads = try await unlockMovedTransfer(in: services)
            downloads.setTransfersAllowed(true)
            downloads.start(episode, pin: .playlist("queue"))
            await downloads.waitForIdle()
            XCTAssertNotNil(downloads.localURL(for: episode))
            XCTAssertEqual(services.fixtures?.dispatched, [:])
        }
        try await checkRecoveredQueuePin(in: services)
    }

    private func pendingTransfer(in services: AppServices) async throws -> (LibraryStore, Library, URL) {
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        let store = try await LibraryStore.open(at: XCTUnwrap(services.databaseURL))
        _ = try await store.load(catalog: catalog)
        try await store.saveDownload(.init(state: .pending, pins: [.playlist("queue")], taskID: 8), for: episode)
        let (_, library) = try await store.load(catalog: catalog)
        return (store, library, stage)
    }

    private func unlockMovedTransfer(in services: AppServices) async throws -> Downloads {
        let (store, library, stage) = try await pendingTransfer(in: services)
        let files = AudioFiles(directory: services.downloadsDirectory)
        let final = files.final(episode, ext: "m4a")
        _ = try await files.verify(stage, for: episode, expected: nil)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: final.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: final.path) }
        let downloads = Downloads(services: services)
        try await downloads.restore(store: store, library: library)
        downloads.received(episode, taskID: 8, result: .failure(URLError(.cancelled)))
        downloads.received(episode, taskID: 8, result: .failure(URLError(.networkConnectionLost)))
        await downloads.waitForIdle()
        XCTAssertNil(downloads.localURL(for: episode))
        XCTAssertEqual(downloads.manifest[episode.id]?.taskID, 8)
        return downloads
    }

    private func checkRecoveredQueuePin(in services: AppServices) async throws {
        let final = AudioFiles(directory: services.downloadsDirectory).final(episode, ext: "m4a")
        for _ in 0..<2 {
            let (_, restored) = try await openDownloads(services, catalog: catalog)
            XCTAssertEqual(restored.localURL(for: episode), final)
            XCTAssertEqual(restored.manifest[episode.id]?.pins, [.playlist("queue")])
        }
    }
}

// MARK: - File moves, verification and interrupted commits

extension DownloadManifestTests {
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

    private func makePlayableCAF(at old: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000))
        buffer.frameLength = buffer.frameCapacity
        try XCTUnwrap(buffer.floatChannelData)[0].initialize(repeating: 0, count: 8_000)
        try AVAudioFile(forWriting: old, settings: format.settings).write(from: buffer)
    }
}

// MARK: - Transfer identity and conflicting metadata

extension DownloadManifestTests {
    func testBacklogRevalidatesSelectedFileAndReadsItsCurrentMetadata() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let summary = String(repeating: "Long local publisher description. ", count: 512)
        for taskID in 1...64 {
            let item = Episode(id: "episode.\(taskID)", showID: episode.showID, title: "Original",
                               summary: summary, audioURL: episode.audioURL, published: nil, duration: 30)
            _ = try await files.stageFixture(clip, episode: item, taskID: taskID)
        }
        let inventory = try await files.inventory(committed: [:])
        XCTAssertEqual(inventory.count, 64)
        let selected = try XCTUnwrap(inventory["episode.24"]?.transfers.first)
        let updated = Episode(id: selected.id, showID: episode.showID, title: "Corrected",
                              summary: summary, audioURL: episode.audioURL, published: nil, duration: 30)
        try AudioFiles.Transfer(episode: updated, taskID: 24).attach(to: selected.url)
        let recovered = try await files.episode(for: selected)
        XCTAssertEqual(recovered, updated)
        try AudioFiles.Transfer(episode: updated, taskID: 25).attach(to: selected.url)
        do {
            _ = try await files.episode(for: selected)
            XCTFail("Reused a stale transfer identity")
        } catch CocoaError.fileReadCorruptFile {}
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

    func testMalformedNewerTagCannotBlockOlderValidRecording() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let older = try await files.stageFixture(clip, episode: episode, taskID: 7)
        let expected = try VerifiedAudio.Stamp(older)
        let newer = try await files.stageFixture(clip, episode: episode, taskID: 8)
        let malformed = Data("{".utf8)
        let result = malformed.withUnsafeBytes {
            setxattr(newer.path, "com.johnymontana.BetterPodcasts.transfer.v1",
                     $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        XCTAssertEqual(result, 0)
        let (_, downloads) = try await openDownloads(services, catalog: catalog)
        XCTAssertEqual(downloads.manifest[episode.id]?.audio?.stamp, expected)
        XCTAssertTrue(FileManager.default.fileExists(atPath: newer.path))
    }

    func testConflictingTagPreservesStageButAllowsExplicitReplacement() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let stage = try await files.stageFixture(clip, episode: episode, taskID: 8)
        try AudioFiles.Transfer(episode: episode, taskID: 9).attach(to: stage)
        let original = try VerifiedAudio.Stamp(stage)
        let (_, downloads) = try await openDownloads(services, catalog: catalog)
        XCTAssertNil(downloads.manifest[episode.id])
        downloads.setTransfersAllowed(true)
        downloads.start(episode)
        await downloads.waitForIdle()
        XCTAssertEqual(services.fixtures?.dispatched[.backgroundTransfer], 1)
        XCTAssertEqual(downloads.manifest[episode.id]?.state, .ready)
        XCTAssertEqual(try VerifiedAudio.Stamp(stage), original)
    }

    func testConflictingNewerStageDefersAutomaticAdoptionUntilCorrected() async throws {
        let services = try sandbox()
        let files = AudioFiles(directory: services.downloadsDirectory)
        let older = try await files.stageFixture(clip, episode: episode, taskID: 7)
        let newer = try await files.stageFixture(clip, episode: episode, taskID: 8)
        // A conflicting identity cannot grant a pin or authorize automatic fallback.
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
        XCTAssertTrue(FileManager.default.fileExists(atPath: alternate.path))
        try await downloads.reconcile(tasks: [])
        XCTAssertEqual(downloads.localURL(for: episode), files.final(episode, ext: "m4a"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: alternate.path))
    }
}
#endif
