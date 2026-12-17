#if DEBUG
import AVFoundation
import CryptoKit
import Relate
import XCTest
@testable import BetterPodcasts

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
            let updates = downloads.connect { _ in }
            let update = try XCTUnwrap(updates.first { $0.episode.id == episode.id })
            XCTAssertEqual(update.episode, current)
            var library = Library()
            library.records[episode.id] = ListeningRecord(episode: current, position: 42, saved: true)
            update.apply(to: &library)
            XCTAssertEqual(library.records[episode.id]?.downloaded, true)
            XCTAssertEqual(library.records[episode.id]?.saved, true)
            XCTAssertEqual(library.records[episode.id]?.position, 42)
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
#endif
