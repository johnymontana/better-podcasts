#if DEBUG
import AVFoundation
import CryptoKit
import Relate
import XCTest
@testable import RelatedPodcasts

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
        let owned = try await files.files(for: selected.id, tasks: [24])
        XCTAssertEqual(owned.transfers.map(\.url), [selected.url])
        let unrelated = try await files.files(for: selected.id, tasks: [23, 25])
        XCTAssertTrue(unrelated.transfers.isEmpty)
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
