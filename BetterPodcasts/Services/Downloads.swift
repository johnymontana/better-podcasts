import Foundation
import Observation
import UIKit

@MainActor
final class DownloadAppDelegate: NSObject, UIApplicationDelegate {
    // The system can deliver downloads without first displaying a window.
    static let model = AppModel()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppModel.registerNotes()
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == AppServices.current.sessionID else { return completionHandler() }
        Self.model.handleBackgroundDownloads(completionHandler)
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        Self.model.answers.interrupt()
    }
}

@MainActor
protocol DownloadTask: AnyObject {
    var taskIdentifier: Int { get }
    var taskDescription: String? { get set }
    var state: URLSessionTask.State { get }
    var countOfBytesReceived: Int64 { get }
    var countOfBytesExpectedToReceive: Int64 { get }
    func resume()
    func suspend()
    func cancel()
}

extension URLSessionDownloadTask: DownloadTask {}

@MainActor @Observable
final class Downloads: NSObject, URLSessionDownloadDelegate {
    private let services: AppServices
    private let files: AudioFiles
    private(set) var manifest: [String: DownloadManifest] = [:]
    private var readyByShow: [String: [String: VerifiedAudio]] = [:]
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var recoveredShows: [String: Podcast] = [:]
    @ObservationIgnored private var records = ListeningRecords()
    @ObservationIgnored private var deferred = DeferredTransfers()
    @ObservationIgnored private let deliveries = BackgroundDeliveries()
    @ObservationIgnored private var active: [String: any DownloadTask] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var enabled = false
    private var allowed: Bool { enabled && services.policy.allowsNetwork }
    @ObservationIgnored private var onChange: ((Episode, Bool, Podcast?) -> Void)?
    @ObservationIgnored var onStoragePressure: (() async -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: services.sessionID)
        #if DEBUG
        if services.databaseURL != nil {
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
        }
        #endif
        config.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    init(services: AppServices = .current) {
        self.services = services
        files = AudioFiles(directory: services.downloadsDirectory)
        super.init()
    }

    // Preserve callback order across awaits. A finish-events barrier includes validation,
    // filesystem work and the Relate commit, even when the system delivered all at once.
    private func enqueue(_ action: @escaping @MainActor () async throws -> Void) {
        let previous = work
        work = Task {
            await previous?.value
            do { try await action() }
            catch { onError?("Couldn’t update downloads. Check storage and try again.") }
        }
    }

    func waitForIdle() async { await work?.value }

    // Take the launch snapshot and subscribe to subsequent download changes
    // in the same main-actor turn. The app owns listening edits after launch.
    @discardableResult
    func connect(_ handler: @escaping (Episode, Bool, Podcast?) -> Void)
        -> (records: ListeningRecords, recoveredShows: [Podcast]) {
        onChange = handler
        defer { recoveredShows.removeAll() }
        return (records, Array(recoveredShows.values))
    }

    private func tasks() async -> [any DownloadTask] {
        #if DEBUG
        if let fixtures = services.fixtures { return fixtures.transfers }
        #endif
        return await session.allTasks.compactMap { $0 as? URLSessionDownloadTask }
    }

    func restore(store: LibraryStore, library: Library) async throws {
        // Retry must wait for earlier delegate work. Release a failed writer
        // before any queued completion can inspect the partially restored state.
        try await withCheckedThrowingContinuation { continuation in
            enqueue { [self] in
                do {
                    try await restoreManifest(store: store, library: library)
                    continuation.resume()
                } catch {
                    self.store = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func restoreManifest(store: LibraryStore, library: Library) async throws {
        manifest = try await store.downloadManifest()
        self.store = store
        records = library.records
        recoveredShows.removeAll()
        readyByShow = [:]
        for (id, item) in manifest where item.state == .ready {
            if let episode = records[id]?.episode { indexAudio(item, for: episode) }
        }
        try await reconcile(tasks: tasks())
        if library.storedTrips != nil { await reconcileTripPins(library) }
        deliveries.launchFinished(open: true)
    }

    func setTransfersAllowed(_ permitted: Bool) {
        if !permitted {
            enabled = false
            suspendRunning(active.values)
            return
        }
        // A cancellation requested just before the toggle must commit before any resume.
        enqueue { [self] in
            enabled = services.policy.allowsNetwork
            for (id, task) in active { resumeIfEligible(task, id: id) }
        }
    }

    private func suspendRunning(_ tasks: some Sequence<any DownloadTask>) {
        for task in tasks where task.state == .running { task.suspend() }
    }

    private func resumeIfEligible(_ task: any DownloadTask, id: String) {
        guard allowed, task.state == .suspended,
              let item = manifest[id], item.state == .pending,
              item.taskID == task.taskIdentifier, !item.pins.isEmpty else { return }
        task.resume()
    }

    func waitForSuspension() async {
        await waitForIdle()
        while true {
            let outstanding = await tasks().filter { $0.state == .running || $0.state == .canceling }
            if outstanding.isEmpty { return }
            suspendRunning(outstanding)
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func indexAudio(_ item: DownloadManifest, for episode: Episode) {
        readyByShow[episode.showID, default: [:]][episode.id] = item.state == .ready ? item.audio : nil
    }

    func readyAudio(for showID: String) -> [String: VerifiedAudio] {
        readyByShow[showID, default: [:]]
    }

    func readyAudio(for ids: some Sequence<String>) -> [String: VerifiedAudio] {
        var result: [String: VerifiedAudio] = [:]
        for id in ids where manifest[id]?.state == .ready { result[id] = manifest[id]?.audio }
        return result
    }

    func verifiedIDs(in snapshot: [String: VerifiedAudio]) async throws -> Set<String> {
        let ids = try await files.verifiedIDs(in: snapshot)
        try Task.checkCancellation()
        for (id, audio) in snapshot where !ids.contains(id) {
            guard let episode = records[id]?.episode, let item = manifest[id], item.audio == audio else { continue }
            recheck(episode, item: item, url: files.final(episode, ext: audio.ext))
        }
        return ids.filter { manifest[$0]?.state == .ready && manifest[$0]?.audio == snapshot[$0] }
    }

    func verifiedMedia(for episodes: [Episode]) async throws -> [(episode: Episode, url: URL)] {
        let ready = readyAudio(for: episodes.map(\.id))
        let verified = try await verifiedIDs(in: ready)
        return episodes.compactMap { episode in
            guard verified.contains(episode.id), let audio = ready[episode.id] else { return nil }
            return (episode, files.final(episode, ext: audio.ext))
        }
    }

    private func recheck(_ episode: Episode, item: DownloadManifest, url: URL) {
        enqueue { [self] in
            guard manifest[episode.id] == item else { return }
            try await verify([url], for: episode, item: item)
        }
    }

    func localURL(for episode: Episode) -> URL? {
        verifiedMedia(for: episode)?.url
    }

    func verifiedMedia(for episode: Episode) -> (url: URL, revision: String)? {
        guard let item = manifest[episode.id], item.state == .ready, let audio = item.audio else { return nil }
        let url = files.final(episode, ext: audio.ext)
        // Cheap metadata probe at use. Only the file actor reads or decodes the bytes.
        guard (try? VerifiedAudio.Stamp(url)) == audio.stamp else {
            recheck(episode, item: item, url: url)
            return nil
        }
        return (url, audio.revision)
    }

    func progress(for episode: Episode) -> Double? {
        guard let item = manifest[episode.id], item.state == .pending else { return nil }
        guard let total = item.expectedBytes, total > 0 else { return 0 }
        return min(1, Double(item.receivedBytes) / Double(total))
    }

    private func commit(_ item: DownloadManifest, for episode: Episode) async throws {
        guard let store else { throw CocoaError(.fileWriteUnknown) }
        let ready = item.state == .ready
        let flagChanged = records[episode.id]?.downloaded != ready
        if manifest[episode.id] == item, !flagChanged { return }
        let stored = try await store.saveDownload(item, for: episode)
        if onChange == nil, let show = stored.retiredShow { recoveredShows[show.id] = show }
        manifest[episode.id] = item
        indexAudio(item, for: stored.episode)
        var record = records[episode.id] ?? ListeningRecord(episode: stored.episode)
        record.episode = stored.episode
        record.downloaded = ready
        records[episode.id] = record
        if flagChanged { onChange?(stored.episode, ready, stored.retiredShow) }
    }

    func start(_ episode: Episode, pin: DownloadManifest.Pin = .manual) {
        enqueue { [self] in
            // Retry local verification first, particularly after the device was locked.
            if owner(for: episode.id) == nil {
                let snapshot = try await files.files(for: episode.id)
                let result = try await recover(episode.id, from: snapshot)
                if manifest[episode.id] == nil, result == .handled || snapshot.defersAdoption() {
                    onError?("Can’t access this file. Unlock the device and try again.")
                    return
                }
            } else if let previous = manifest[episode.id], previous.state == .failed || previous.state == .ready {
                if let file = try await ownedFile(for: episode, item: previous) {
                    try await verify([file], for: episode, item: previous)
                    if let failed = manifest[episode.id], failed.state == .failed, failed.taskID != nil {
                        if let retry = failed.retry { onError?(retry) }
                        return
                    }
                } else if let audio = previous.audio {
                    try await verify([files.final(episode, ext: audio.ext)], for: episode, item: previous)
                }
            }
            var item = manifest[episode.id] ?? DownloadManifest(state: .missing, pins: [])
            item.pins.insert(pin)
            if item.state == .pending || item.state == .ready {
                try await commit(item, for: episode)
                return
            }
            guard allowed else {
                onError?("Downloads are paused. Allow transfers and try again.")
                return
            }
            item = DownloadManifest(state: .pending, pins: item.pins)
            #if DEBUG
            if let fixtures = services.fixtures {
                if fixtures.holdTransfers {
                    let task = FixtureTransfer(id: fixtures.transfers.count + 1)
                    fixtures.transfers.append(task)
                    try await begin(task, episode: episode, item: item)
                    return
                }
                item.taskID = -1
                try await commit(item, for: episode)
                do {
                    guard allowed else { throw CancellationError() }
                    let clip = try fixtures.audio(from: episode.audioURL, for: .backgroundTransfer)
                    let stage = try await files.stageFixture(clip, episode: episode, taskID: -1)
                    try await verify([stage], for: episode, item: item)
                } catch {
                    try await fail(episode, item: item, reason: DownloadFailure(error))
                }
                return
            }
            #endif
            try await begin(session.downloadTask(with: episode.audioURL), episode: episode, item: item)
        }
    }

    private func begin(_ task: any DownloadTask, episode: Episode, item: DownloadManifest) async throws {
        var item = item
        item.taskID = task.taskIdentifier
        do {
            task.taskDescription = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
            try await commit(item, for: episode)
        } catch { task.cancel(); throw error }
        active[episode.id] = task
        resumeIfEligible(task, id: episode.id)
    }

    func cancel(_ episode: Episode, pin: DownloadManifest.Pin = .manual) {
        remove(episode, pin: pin)
    }

    func remove(_ episode: Episode, pin: DownloadManifest.Pin = .manual) {
        enqueue { [self] in
            guard var item = manifest[episode.id], item.pins.remove(pin) != nil else { return }
            try await applyPins(item, to: episode)
        }
    }

    // Rebuild one complete set per episode before removing any file. This also
    // repairs an interruption between committing list edits and changing pins.
    func syncTripPins(_ library: Library) {
        enqueue { [self] in await reconcileTripPins(library) }
    }

    private func reconcileTripPins(_ library: Library) async {
        let requested = library.tripPins
        for id in Set(manifest.keys).union(requested.keys) {
            guard let episode = library.records[id]?.episode else { continue }
            var item = manifest[id] ?? DownloadManifest(state: .missing, pins: [])
            var pins = requested[id] ?? []
            if item.pins.contains(.manual) { pins.insert(.manual) }
            guard pins != item.pins else { continue }
            item.pins = pins
            do { try await applyPins(item, to: episode) }
            catch { onError?("Couldn’t update offline pins. Unlock the device, check storage and try again.") }
        }
    }

    private func applyPins(_ item: DownloadManifest, to episode: Episode) async throws {
        guard item.pins.isEmpty else { return try await commit(item, for: episode) }
        // Revoking ownership must succeed even when cleanup has to wait.
        let revoked = DownloadManifest(state: .missing, pins: [], audio: item.audio,
                                       retry: "Tap Download to save this episode again.")
        try await commit(revoked, for: episode)
        active.removeValue(forKey: episode.id)?.cancel()
        do {
            if let file = try await ownedFile(for: episode, item: item) { try await files.remove(file) }
        } catch {
            onError?("Couldn’t remove the audio file. Unlock the device and check storage.")
        }
        await finishRemoval(revoked, for: episode)
    }

    private func finishRemoval(_ item: DownloadManifest, for episode: Episode) async {
        guard item.pins.isEmpty, item.state == .missing, let audio = item.audio else { return }
        do {
            try await files.remove(files.final(episode, ext: audio.ext), matching: audio.stamp)
            var cleared = item
            cleared.audio = nil
            try await commit(cleared, for: episode)
        } catch {
            onError?("Couldn’t finish removing audio. Unlock the device and reopen the app.")
        }
    }

    private enum Verification { case ready, blocked, rejected }

    @discardableResult
    private func fail(_ episode: Episode, item owner: DownloadManifest?, reason: DownloadFailure,
                      file: URL? = nil, alert: Bool = true) async throws -> Verification {
        if reason == .storage { await onStoragePressure?() }
        // Keep ownership only if a file exists that can be retried.
        let blocked = reason.preservesFile && file != nil
        if !blocked, let file, file.lastPathComponent.hasPrefix(".") { try? await files.remove(file) }
        if var item = owner {
            item.state = reason == .missing ? .missing : .failed
            item.retry = reason.message
            if !blocked { item.taskID = nil }
            try await commit(item, for: episode)
            if alert, item.pins.contains(.manual) { onError?(reason.message) }
        }
        return blocked ? .blocked : .rejected
    }

    @discardableResult
    private func verify(_ candidates: [URL], for episode: Episode, item: DownloadManifest?) async throws -> Verification {
        for url in candidates {
            let stage = url.lastPathComponent.hasPrefix(".") ? url : nil
            let audio: VerifiedAudio
            do {
                audio = try await files.verify(url, for: episode, expected: item?.expectedBytes, previous: item?.audio)
            } catch {
                guard url == candidates.last else { continue }
                return try await fail(episode, item: item, reason: DownloadFailure(error), file: url, alert: item?.state == .pending)
            }

            // A retry can change container. Only retire the old file after verifying the new one.
            do {
                let finals = stage == nil && item?.audio == audio ? candidates : try await files.contents().filter {
                    $0.deletingPathExtension().lastPathComponent == episode.id
                }
                for other in finals where other.pathExtension != audio.ext {
                    try await files.remove(other)
                }
            } catch {
                onError?("Couldn’t remove an older copy. Unlock the device and check storage, then try again.")
            }
            let ready = DownloadManifest(state: .ready, pins: item?.pins ?? [.manual], receivedBytes: audio.stamp.bytes,
                                         expectedBytes: audio.stamp.bytes, audio: audio)
            try await commit(ready, for: episode)
            do { try await files.finishTransfer(for: episode, audio: audio) }
            catch { onError?("Couldn’t clear download metadata. Unlock the device and try again.") }
            return .ready
        }
        return .rejected
    }

    private func ownedFile(for episode: Episode, item: DownloadManifest) async throws -> URL? {
        guard let taskID = item.taskID else { return nil }
        return try await files.ownedFile(for: episode, taskID: taskID)
    }

    private func claimTransfers(_ tasks: [any DownloadTask]) {
        if !allowed {
            suspendRunning(tasks)
        }
        active.removeAll()
        for task in tasks where task.state == .running || task.state == .suspended {
            guard let episode = Self.metadata(for: task.taskDescription), active[episode.id] == nil else {
                task.cancel()
                continue
            }
            // A matching transfer can arrive after an empty session snapshot.
            // Cancellation removes its pins and task ID. Older libraries have no manifest.
            if let item = manifest[episode.id], item.taskID != task.taskIdentifier || item.pins.isEmpty {
                task.cancel()
                continue
            }
            active[episode.id] = task
            if records[episode.id] == nil { records[episode.id] = ListeningRecord(episode: episode) }
        }
    }

    func reconcile(tasks: [any DownloadTask]) async throws {
        // A legacy transfer can predate its manifest. Establish ownership
        // and inspect available files before replaying completion errors.
        claimTransfers(tasks)
        let inventory: AudioFiles.Inventory
        do {
            inventory = try await files.inventory(committed: manifest.compactMapValues(\.audio))
        } catch {
            // An inaccessible downloads folder must not prevent opening the library.
            for (id, record) in records where record.downloaded || manifest[id]?.state == .ready {
                try await fail(record.episode, item: manifest[id] ?? DownloadManifest(state: .failed),
                               reason: DownloadFailure(error), alert: false)
            }
            for (id, var item) in manifest where item.state == .pending && active[id] == nil {
                guard let episode = records[id]?.episode else { continue }
                item.state = .failed
                item.retry = "Unlock the device and tap Download to retry."
                try await commit(item, for: episode)
            }
            onError?("Can’t access downloads. Check storage and unlock the device, then try again.")
            // A failed scan cannot disprove a queued success. Keep callbacks
            // and task IDs for the next successful reconciliation.
            return
        }
        if inventory.values.contains(where: \.hasErrors) {
            onError?("Couldn’t read download metadata. Unlock the device and try again.")
        }
        try await replayCompletions(inventory)
        for id in Set(records.keys).union(inventory.keys) {
            let snapshot = inventory[id] ?? AudioFiles.EpisodeFiles()
            if try await recover(id, from: snapshot) == .fallback {
                try await reconcileRecord(id, snapshot: snapshot)
            }
        }
    }

    private func reconcileRecord(_ id: String, snapshot: AudioFiles.EpisodeFiles) async throws {
        guard let record = records[id] else { return }
        let episode = record.episode
        let task = active[id]
        if owner(for: id) == nil, snapshot.defersAdoption() { return }
        let finals = snapshot.finals
        guard manifest[id] != nil || record.downloaded || task != nil || !finals.isEmpty else { return }
        var item = manifest[id] ?? DownloadManifest(state: .pending, taskID: task?.taskIdentifier)
        guard !item.pins.isEmpty else {
            await finishRemoval(item, for: episode)
            return
        }
        if let stage = snapshot.stage(item.taskID) {
            active.removeValue(forKey: id)?.cancel()
            try await verify([stage], for: episode, item: item)
        } else if let task {
            item.state = .pending
            item.retry = nil
            item.receivedBytes = max(item.receivedBytes, task.countOfBytesReceived)
            if task.countOfBytesExpectedToReceive > 0 { item.expectedBytes = task.countOfBytesExpectedToReceive }
            try await commit(item, for: episode)
            resumeIfEligible(task, id: id)
        } else if let blocked = snapshot.blockedFile(taskID: item.taskID, audio: item.audio) {
            try await fail(episode, item: item, reason: .locked, file: blocked, alert: false)
        } else if !finals.isEmpty {
            // A crash after rename can leave two extensions and no committed revision.
            let preferred = item.audio?.ext
            let candidates = finals.sorted {
                if $1.pathExtension == preferred { return false }
                if $0.pathExtension == preferred { return true }
                return $0.pathExtension < $1.pathExtension
            }
            try await verify(candidates, for: episode, item: item)
        } else if item.state == .pending, item.taskID != nil {
            // A completion already enqueued by the delegate may still own this task ID.
            item.state = .failed
            item.retry = "Download interrupted. Tap Download to retry."
            try await commit(item, for: episode)
        } else if item.state != .failed {
            try await fail(episode, item: item, reason: .missing, alert: false)
        }
    }

    // Successful transfers are already in the scan. Only failed writes
    // need to survive this drain for the next reconciliation.
    private func replayCompletions(_ inventory: AudioFiles.Inventory) async throws {
        var firstFailure: Error?
        for (key, outcome) in deferred.takeBatch() {
            let snapshot = inventory[key.id] ?? AudioFiles.EpisodeFiles()
            switch outcome {
            case .staged:
                await discardObsoleteStage(for: key, in: snapshot)
            case .failure(let reason):
                do { try await processFailure(reason, for: key, snapshot: snapshot) }
                catch {
                    deferred.record(outcome, for: key)
                    firstFailure = firstFailure ?? error
                }
            }
        }
        if let firstFailure { throw firstFailure }
    }

    private enum Recovery { case handled, fallback }

    // Only a definitively rejected, unowned transfer permits fallback.
    private func recover(_ id: String, from snapshot: AudioFiles.EpisodeFiles) async throws -> Recovery {
        var result = Recovery.fallback
        for candidate in snapshot.transfers.sorted(by: { $0.taskID > $1.taskID }) {
            let item = owner(for: id)
            if item == nil, snapshot.defersAdoption(before: candidate.taskID) { return .handled }
            if let item, item.taskID != candidate.taskID || item.pins.isEmpty {
                do { try await files.discard(candidate) }
                catch { onError?("Couldn’t remove an older download. Unlock the device and check storage.") }
                continue
            }
            guard result == .fallback else { continue }
            active.removeValue(forKey: id)?.cancel()
            let episode: Episode
            do {
                let stored = try await files.episode(for: candidate)
                episode = records[id]?.episode ?? stored
            } catch {
                if let episode = records[id]?.episode {
                    try await fail(episode, item: item, reason: .locked, file: candidate.url)
                }
                return .handled
            }
            switch try await verify([candidate.url], for: episode, item: item) {
            case .blocked: return .handled
            case .ready: result = .handled
            case .rejected: if item != nil { result = .handled }
            }
        }
        return result
    }

    nonisolated private static func metadata(for description: String?) -> Episode? {
        guard let json = description else { return nil }
        return try? JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    private func enqueueDelegateEvent(ifUnavailable: @escaping @MainActor () -> Void = {},
                                      _ action: @escaping @MainActor () async throws -> Void) {
        enqueue { [self] in
            guard store != nil else { return ifUnavailable() }
            try await action()
        }
    }

    func received(_ episode: Episode, taskID: Int, result: Result<URL, Error>) {
        let key = DeferredTransfers.Key(id: episode.id, taskID: taskID)
        let outcome: DeferredTransfers.Outcome
        switch result {
        case .success: outcome = .staged
        case .failure(let error): outcome = .failure(DownloadFailure(error))
        }
        // Coalesce immediately while the library is closed. Never capture
        // publisher text in the callback backlog.
        guard store != nil else { return deferred.record(outcome, for: key) }
        enqueueDelegateEvent(ifUnavailable: { self.deferred.record(outcome, for: key) }) { [self] in
            do {
                let snapshot = try await files.files(for: key.id, committed: manifest[key.id]?.audio)
                switch outcome {
                case .staged:
                    await discardObsoleteStage(for: key, in: snapshot)
                    if try await recover(key.id, from: snapshot) == .handled { return }
                    if let item = owner(for: key.id), item.taskID == key.taskID,
                       let episode = records[key.id]?.episode,
                       let file = snapshot.blockedFile(taskID: key.taskID, audio: item.audio) {
                        active[key.id] = nil
                        try await fail(episode, item: item, reason: .locked, file: file)
                    }
                case .failure(let reason):
                    try await processFailure(reason, for: key, snapshot: snapshot)
                }
            } catch {
                deferred.record(outcome, for: key)
                throw error
            }
        }
    }

    private func owner(for id: String) -> DownloadManifest? {
        manifest[id] ?? active[id].map {
            DownloadManifest(state: .pending, taskID: $0.taskIdentifier)
        }
    }

    private func discardObsoleteStage(for key: DeferredTransfers.Key, in snapshot: AudioFiles.EpisodeFiles) async {
        guard let item = owner(for: key.id), item.taskID != key.taskID, let url = snapshot.stage(key.taskID)
        else { return }
        do { try await files.remove(url) }
        catch { onError?("Couldn’t remove an older download. Unlock the device and check storage.") }
    }

    private func processFailure(_ reason: DownloadFailure, for key: DeferredTransfers.Key,
                                snapshot: AudioFiles.EpisodeFiles) async throws {
        guard let item = owner(for: key.id), let episode = records[key.id]?.episode else {
            if reason == .storage { await onStoragePressure?() }
            return
        }
        guard item.taskID == key.taskID, snapshot.ownedFile(taskID: key.taskID) == nil else { return }
        active[key.id] = nil
        if let file = snapshot.blockedFile(taskID: key.taskID, audio: item.audio) {
            // A delegate error cannot reject audio we could not inspect.
            try await fail(episode, item: item, reason: reason == .storage ? .storage : .locked,
                           file: file, alert: false)
        } else {
            try await fail(episode, item: item, reason: reason)
        }
    }

    func progress(_ episode: Episode, taskID: Int, written: Int64, expected: Int64) {
        enqueueDelegateEvent { [self] in
            guard var item = manifest[episode.id], item.taskID == taskID, item.state == .pending,
                  written > item.receivedBytes else { return }
            let stride = expected > 0 ? max(1, expected / 100) : 1_048_576
            guard item.receivedBytes == 0 || written - item.receivedBytes >= stride || written == expected else { return }
            item.receivedBytes = written
            if expected > 0 { item.expectedBytes = expected }
            try await commit(item, for: episode)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession, downloadTask task: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let episode = Self.metadata(for: task.taskDescription) else { return }
        DispatchQueue.main.async {
            self.progress(episode, taskID: task.taskIdentifier, written: totalBytesWritten,
                          expected: totalBytesExpectedToWrite)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        guard let episode = Self.metadata(for: task.taskDescription) else { return }
        let result = Result {
            try files.stage(location, episode: episode, taskID: task.taskIdentifier, response: task.response,
                            expected: task.countOfBytesExpectedToReceive)
        }
        DispatchQueue.main.async { self.received(episode, taskID: task.taskIdentifier, result: result) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let episode = Self.metadata(for: task.taskDescription) else { return }
        DispatchQueue.main.async { self.received(episode, taskID: task.taskIdentifier, result: .failure(error)) }
    }

    func beginDelivery(_ completion: @escaping () -> Void) {
        deliveries.begin(completion)
        // Reattach even if opening the library fails before restore.
        enqueue { [self] in
            let transfers = await tasks()
            if !allowed { suspendRunning(transfers) }
        }
    }

    func failBackgroundLaunch() {
        deliveries.launchFinished(open: false)
    }

    func endDelivery() {
        let batch = deliveries.capture()
        enqueue { [self] in
            defer { deliveries.end(batch, libraryOpen: store != nil) }
            guard store != nil else { return }
            try await reconcile(tasks: tasks())
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { self.endDelivery() }
    }
}
