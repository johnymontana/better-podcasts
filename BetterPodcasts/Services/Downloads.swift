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
    private(set) var verifiedEpisodeIDs: Set<String> = []
    var verifiedCount: Int { verifiedEpisodeIDs.count }
    @ObservationIgnored private(set) var countCheck: Task<Void, Never>?
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var recoveredShows: [String: Podcast] = [:]
    @ObservationIgnored private var records = ListeningRecords()
    @ObservationIgnored private var deferred = DeferredTransfers()
    @ObservationIgnored private let deliveries = BackgroundDeliveries()
    @ObservationIgnored private var active: [String: any DownloadTask] = [:]
    @ObservationIgnored private let events = DownloadEventQueue()
    @ObservationIgnored private var enabled = false
    private var allowed: Bool { enabled && services.policy.allowsNetwork }
    @ObservationIgnored private var onChange: ((DownloadUpdate) -> Void)?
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
        events.enqueue { [self] in
            do { try await action() }
            catch { onError?("Couldn’t update downloads. Check storage and try again.") }
        }
    }

    func waitForIdle() async { await events.waitForIdle() }

    // Take the launch snapshot and subscribe to subsequent download changes
    // in the same main-actor turn. The app owns listening edits after launch.
    @discardableResult
    func connect(_ handler: @escaping (DownloadUpdate) -> Void) -> [DownloadUpdate] {
        onChange = handler
        refreshVerifiedCount()
        defer { recoveredShows.removeAll() }
        return manifest.keys.compactMap { id in
            guard let record = records[id] else { return nil }
            return DownloadUpdate(episode: record.episode, downloaded: record.downloaded,
                                  retiredShow: recoveredShows[record.episode.showID])
        }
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
        let audio = item.state == .ready ? item.audio : nil
        guard readyByShow[episode.showID]?[episode.id] != audio else { return }
        readyByShow[episode.showID, default: [:]][episode.id] = audio
        // A replacement with the same ID must pass its own check before being shown as local.
        verifiedEpisodeIDs.remove(episode.id)
        refreshVerifiedCount()
    }

    // Recheck after launch reconciliation, changes to ready recordings,
    // foregrounding or entering Discover’s local filter.
    func refreshVerifiedCount() {
        guard onChange != nil else { return }
        countCheck?.cancel()
        countCheck = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let snapshot = readyAudio(for: manifest.keys)
            guard let ids = try? await verifiedIDs(in: snapshot) else { return }
            #if DEBUG
            await services.fixtures?.beforePublishingDownloadCount?()
            #endif
            guard !Task.isCancelled else { return }
            verifiedEpisodeIDs = ids
        }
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
        if flagChanged {
            onChange?(DownloadUpdate(episode: stored.episode, downloaded: ready, retiredShow: stored.retiredShow))
        }
    }

    private func snapshot(for id: String, callback: Int? = nil) async throws -> AudioFiles.EpisodeFiles {
        guard let item = owner(for: id) else {
            return try await files.inventory(committed: [:], for: id)[id] ?? AudioFiles.EpisodeFiles()
        }
        let tasks = Set([item.taskID, callback].compactMap { $0 })
        return try await files.files(for: id, tasks: tasks, committed: item.audio)
    }

    func start(_ episode: Episode, pin: DownloadManifest.Pin = .manual) {
        enqueue { [self] in
            if var pending = owner(for: episode.id), pending.state == .pending {
                pending.pins.insert(pin)
                return try await commit(pending, for: episode)
            }
            let snapshot = try await snapshot(for: episode.id)
            switch try await reconcileRecord(episode.id, snapshot: snapshot) {
            case .blocked:
                // Cleanup of an unpinned recording reports its own error.
                if manifest[episode.id]?.pins.isEmpty != true {
                    onError?(manifest[episode.id]?.retry ?? DownloadFailure.locked.message)
                }
                return
            case .ready:
                guard var ready = manifest[episode.id] else { throw CocoaError(.fileReadUnknown) }
                ready.pins.insert(pin)
                return try await commit(ready, for: episode)
            case .rejected, nil:
                break
            }
            guard allowed else {
                onError?("Downloads are paused. Allow transfers and try again.")
                return
            }
            var item = DownloadManifest(state: .pending, pins: manifest[episode.id]?.pins ?? [])
            item.pins.insert(pin)
            #if DEBUG
            if let fixtures = services.fixtures {
                if fixtures.variant.download == .hanging {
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
                    try await fail(episode, item: item, .rejected(DownloadFailure(error)))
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
            if let taskID = item.taskID { try await files.removeOwnedFile(for: episode, taskID: taskID) }
        } catch {
            onError?("Couldn’t remove the audio file. Unlock the device and check storage.")
        }
        await finishRemoval(revoked, for: episode)
    }

    @discardableResult
    private func finishRemoval(_ item: DownloadManifest, for episode: Episode) async -> Verification? {
        guard item.pins.isEmpty, item.state == .missing, let audio = item.audio else { return nil }
        do {
            try await files.remove(files.final(episode, ext: audio.ext), matching: audio.stamp)
            var cleared = item
            cleared.audio = nil
            try await commit(cleared, for: episode)
            return nil
        } catch {
            // A replacement must not erase the last stamp for a protected file.
            onError?("Couldn’t finish removing audio. Unlock the device and reopen the app.")
            return .blocked
        }
    }

    private enum Verification { case ready, blocked, rejected }

    private enum Failure {
        case blocked(DownloadFailure)
        case rejected(DownloadFailure)
    }

    @discardableResult
    private func fail(_ episode: Episode, item owner: DownloadManifest?, _ failure: Failure,
                      alert: Bool = true) async throws -> Verification {
        let reason: DownloadFailure
        let disposition: Verification
        switch failure {
        case .blocked(let cause): (reason, disposition) = (cause, .blocked)
        case .rejected(let cause): (reason, disposition) = (cause, .rejected)
        }
        if reason == .storage { await onStoragePressure?() }
        if var item = owner {
            item.state = reason == .missing ? .missing : .failed
            item.retry = reason.message
            if disposition == .rejected { item.taskID = nil }
            try await commit(item, for: episode)
            if alert, item.pins.contains(.manual) { onError?(reason.message) }
        }
        return disposition
    }

    @discardableResult
    private func verify(_ candidates: [URL], for episode: Episode, item: DownloadManifest?,
                        taskID: Int? = nil) async throws -> Verification {
        for url in candidates {
            let audio: VerifiedAudio
            do {
                audio = try await files.verify(url, for: episode, expected: item?.expectedBytes,
                                               previous: item?.audio, taskID: taskID ?? item?.taskID)
            } catch {
                let failure = DownloadFailure(error)
                if !failure.preservesFile, url != candidates.last { continue }
                let result: Failure = failure.preservesFile ? .blocked(failure) : .rejected(failure)
                return try await fail(episode, item: item, result, alert: item?.state == .pending)
            }

            // A retry can change container. Only retire the old file after verifying the new one.
            do {
                try await files.retireAlternates(for: episode.id, keeping: audio,
                                                 known: item?.audio == audio ? candidates : nil)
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
            if let item = manifest[episode.id], !item.owns(task.taskIdentifier) {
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
            try await reconcileUnavailableDirectory(DownloadFailure(error))
            return
        }
        if inventory.values.contains(where: \.hasErrors) {
            onError?("Couldn’t read download metadata. Unlock the device and try again.")
        }
        try await replayCompletions(inventory)
        for id in Set(records.keys).union(inventory.keys) {
            let snapshot = inventory[id] ?? AudioFiles.EpisodeFiles()
            try await reconcileRecord(id, snapshot: snapshot)
        }
    }

    // A failed scan cannot disprove a queued success. Preserve the backlog
    // and task ownership while withdrawing unverified playback readiness.
    private func reconcileUnavailableDirectory(_ reason: DownloadFailure) async throws {
        for (id, record) in records {
            if let task = active[id] {
                try await reconnect(task, id: id)
            } else if let item = manifest[id], item.state == .pending {
                try await interrupt(item, for: record.episode, retry: DownloadFailure.locked.message)
            } else if record.downloaded || manifest[id]?.state == .ready {
                try await fail(record.episode, item: manifest[id] ?? DownloadManifest(state: .failed),
                               .rejected(reason), alert: false)
            }
        }
        onError?("Can’t access downloads. Check storage and unlock the device, then try again.")
    }

    private func reconnect(_ task: any DownloadTask, id: String) async throws {
        guard let episode = records[id]?.episode, var item = owner(for: id) else { return }
        item.state = .pending
        item.retry = nil
        item.receivedBytes = max(item.receivedBytes, task.countOfBytesReceived)
        if task.countOfBytesExpectedToReceive > 0 { item.expectedBytes = task.countOfBytesExpectedToReceive }
        try await commit(item, for: episode)
        resumeIfEligible(task, id: id)
    }

    // Launch, terminal callbacks and manual retry all inspect the same files.
    @discardableResult
    private func reconcileRecord(_ id: String, snapshot: AudioFiles.EpisodeFiles) async throws -> Verification? {
        if let result = try await recover(id, from: snapshot) { return result }
        guard let record = records[id] else { return nil }
        let episode = record.episode
        let task = active[id]
        let finals = snapshot.finals
        guard manifest[id] != nil || record.downloaded || task != nil || !finals.isEmpty else { return nil }
        let item = manifest[id] ?? DownloadManifest(state: .pending, taskID: task?.taskIdentifier)
        guard !item.pins.isEmpty else {
            return await finishRemoval(item, for: episode)
        }
        if let stage = snapshot.stage(item.taskID) {
            active.removeValue(forKey: id)?.cancel()
            return try await verify([stage], for: episode, item: item)
        } else if let task {
            try await reconnect(task, id: id)
        } else if snapshot.blockedFile(taskID: item.taskID, audio: item.audio) != nil {
            return try await fail(episode, item: item, .blocked(.locked), alert: false)
        } else if !finals.isEmpty {
            // A crash after rename can leave two extensions and no committed revision.
            let preferred = item.audio?.ext
            let candidates = finals.sorted {
                if $1.pathExtension == preferred { return false }
                if $0.pathExtension == preferred { return true }
                return $0.pathExtension < $1.pathExtension
            }
            return try await verify(candidates, for: episode, item: item)
        } else if item.state == .pending, item.taskID != nil {
            try await interrupt(item, for: episode, retry: "Download interrupted. Tap Download to retry.")
        } else if item.state != .failed {
            return try await fail(episode, item: item, .rejected(.missing), alert: false)
        }
        return nil
    }

    // Unlike a rejected transfer, an interrupted task may still have a
    // queued completion. Retain its pins and task ID until that is resolved.
    private func interrupt(_ pending: DownloadManifest, for episode: Episode, retry: String) async throws {
        var interrupted = pending
        interrupted.state = .failed
        interrupted.retry = retry
        try await commit(interrupted, for: episode)
    }

    // The inventory sweep following replay already reconciles each episode.
    private func replayCompletions(_ inventory: AudioFiles.Inventory) async throws {
        var firstFailure: Error?
        for (key, outcome) in deferred.takeBatch() {
            let snapshot = inventory[key.id] ?? AudioFiles.EpisodeFiles()
            do { _ = try await apply(outcome, for: key, snapshot: snapshot) }
            catch {
                deferred.record(outcome, for: key)
                firstFailure = firstFailure ?? error
            }
        }
        if let firstFailure { throw firstFailure }
    }

    private func apply(_ outcome: DeferredTransfers.Outcome, for key: DeferredTransfers.Key,
                       snapshot: AudioFiles.EpisodeFiles) async throws -> Bool {
        switch outcome {
        case .staged:
            await completeTask(key, in: snapshot)
            return true
        case .failure(let reason):
            try await processFailure(reason, for: key, snapshot: snapshot)
            return false
        }
    }

    // A nil disposition lets reconciliation consider untagged legacy files.
    private func recover(_ id: String, from snapshot: AudioFiles.EpisodeFiles) async throws -> Verification? {
        let item = owner(for: id)
        let plan = TransferPlan(snapshot, owner: item)
        for candidate in plan.obsolete { await discard(candidate) }
        for (index, candidate) in plan.candidates.enumerated() {
            let episode: Episode
            do {
                let stored = try await files.episode(for: candidate)
                episode = records[id]?.episode ?? stored
            } catch is DecodingError {
                // The identity was readable, but the listing was malformed.
                continue
            } catch {
                if let episode = records[id]?.episode {
                    try await fail(episode, item: item, .blocked(.locked))
                }
                return .blocked
            }
            active.removeValue(forKey: id)?.cancel()
            let disposition = try await verify([candidate.url], for: episode, item: item, taskID: candidate.taskID)
            if disposition == .ready {
                for older in plan.candidates.dropFirst(index + 1) { await discard(older) }
            }
            if item != nil || disposition != .rejected { return disposition }
        }
        guard let barrier = plan.barrier else { return nil }
        return barrier == .locked ? .blocked : .rejected
    }

    private func discard(_ candidate: AudioFiles.Candidate) async {
        do { try await files.discard(candidate) }
        catch { onError?("Couldn’t remove an older download. Unlock the device and check storage.") }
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
                let snapshot = try await snapshot(for: key.id, callback: key.taskID)
                let needsReconciliation = try await apply(outcome, for: key, snapshot: snapshot)
                if needsReconciliation { try await reconcileRecord(key.id, snapshot: snapshot) }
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

    private func completeTask(_ key: DeferredTransfers.Key, in snapshot: AudioFiles.EpisodeFiles) async {
        guard let item = owner(for: key.id) else { return }
        if item.taskID == key.taskID {
            // Keep a pre-manifest task as the owner until the initial scan
            // has reconciled it. A persisted task no longer needs its handle.
            if manifest[key.id] != nil { active[key.id] = nil }
        } else if let url = snapshot.stage(key.taskID) {
            do { try await files.removeStage(url, id: key.id, taskID: key.taskID) }
            catch { onError?("Couldn’t remove an older download. Unlock the device and check storage.") }
        }
    }

    private func processFailure(_ reason: DownloadFailure, for key: DeferredTransfers.Key,
                                snapshot: AudioFiles.EpisodeFiles) async throws {
        guard let item = owner(for: key.id), let episode = records[key.id]?.episode else {
            if reason == .storage { await onStoragePressure?() }
            return
        }
        guard item.taskID == key.taskID, snapshot.ownedFile(taskID: key.taskID) == nil else { return }
        active[key.id] = nil
        if snapshot.blockedFile(taskID: key.taskID, audio: item.audio) != nil {
            // A delegate error cannot reject audio we could not inspect.
            try await fail(episode, item: item, .blocked(reason == .storage ? .storage : .locked), alert: false)
        } else {
            try await fail(episode, item: item, .rejected(reason))
        }
    }

    func progress(_ id: String, taskID: Int, written: Int64, expected: Int64) {
        guard store != nil else { return }
        let key = DeferredTransfers.Key(id: id, taskID: taskID)
        events.progress(key, written: written, expected: expected) { [self] key, counters in
            guard let store else { return }
            do { try await saveProgress(counters, for: key, in: store) }
            catch { onError?("Couldn’t save download progress. Check storage and try again.") }
        }
    }

    private func saveProgress(_ counters: DownloadEventQueue.Counts,
                              for key: DeferredTransfers.Key, in store: LibraryStore) async throws {
        guard let item = manifest[key.id], item.taskID == key.taskID, item.state == .pending,
              counters.written > item.receivedBytes else { return }
        let stride = counters.expected > 0 ? max(1, counters.expected / 100) : 1_048_576
        guard item.receivedBytes == 0 || counters.written - item.receivedBytes >= stride
                || counters.written == counters.expected else { return }
        if let updated = try await store.saveDownloadProgress(id: key.id, taskID: key.taskID,
                                                              written: counters.written, expected: counters.expected) {
            manifest[key.id] = updated
        }
    }

    nonisolated func urlSession(
        _ session: URLSession, downloadTask task: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let json = task.taskDescription,
              let reference = try? JSONDecoder().decode(EpisodeReference.self,
                                                        from: Data(json.utf8)) else { return }
        let taskID = task.taskIdentifier
        DispatchQueue.main.async {
            self.progress(reference.id, taskID: taskID, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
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
