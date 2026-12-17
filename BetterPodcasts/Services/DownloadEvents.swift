import Foundation

/// Both the task description and the transfer attribute contain an Episode.
struct EpisodeReference: Decodable, Sendable {
    let id: String
}

/// A URLSession finish notification closes only the deliveries known at that
/// instant. Each handler also waits for the result of its own library launch.
@MainActor
final class BackgroundDeliveries {
    final class Delivery {
        fileprivate let completion: () -> Void
        fileprivate var ended = false
        fileprivate var launchFailed = false

        fileprivate init(_ completion: @escaping () -> Void) { self.completion = completion }
    }

    private var pending: [Delivery] = []

    func begin(_ completion: @escaping () -> Void) {
        pending.append(Delivery(completion))
    }

    func capture() -> [Delivery] { pending }

    func end(_ batch: [Delivery], libraryOpen: Bool) {
        for delivery in batch { delivery.ended = true }
        releaseCompleted(libraryOpen: libraryOpen)
    }

    func launchFinished(open: Bool) {
        if !open {
            for delivery in pending { delivery.launchFailed = true }
        }
        releaseCompleted(libraryOpen: open)
    }

    private func releaseCompleted(libraryOpen: Bool) {
        var callbacks: [() -> Void] = []
        pending.removeAll { delivery in
            guard delivery.ended, libraryOpen || delivery.launchFailed else { return false }
            callbacks.append(delivery.completion)
            return true
        }
        // Remove before calling out. A completion can begin another delivery.
        for callback in callbacks { callback() }
    }
}

enum DownloadFailure: Equatable {
    case missing, storage, locked, inaccessible, invalid
    #if DEBUG
    case fixture(String)
    #endif

    init(_ error: Error) {
        switch error {
        case POSIXError.ENOENT, CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile:
            self = .missing
        case POSIXError.ENOSPC, CocoaError.fileWriteOutOfSpace, URLError.cannotWriteToFile:
            self = .storage
        case POSIXError.EACCES, POSIXError.EPERM, CocoaError.fileReadNoPermission, CocoaError.fileWriteNoPermission:
            self = .locked
        case is POSIXError, is CocoaError:
            self = .inaccessible
        #if DEBUG
        case let blocked as FixtureServices.Service:
            self = .fixture(blocked.localizedDescription)
        #endif
        default:
            self = .invalid
        }
    }

    var message: String {
        switch self {
        case .missing: "The audio is missing. Tap Download to try again."
        case .storage: "Free some storage, then tap Download to try again."
        case .locked: "Can’t access this file. Unlock the device and try again."
        case .inaccessible: "Couldn’t access this file. Unlock the device and check storage, then try again."
        case .invalid: "Couldn’t verify the download. Check the connection and tap Download to retry."
        #if DEBUG
        case .fixture(let reason): reason
        #endif
        }
    }

    var preservesFile: Bool {
        self == .storage || self == .locked || self == .inaccessible
    }
}

/// Consecutive progress events share a single queue position. A completion,
/// cancellation or any other queued action closes this batch to new updates.
@MainActor
final class TransferProgress {
    private(set) var updates: [DeferredTransfers.Key: (written: Int64, expected: Int64)] = [:]

    func record(_ key: DeferredTransfers.Key, written: Int64, expected: Int64) {
        guard written > (updates[key]?.written ?? 0) else { return }
        updates[key] = (written, expected)
    }
}

/// Keep one outcome per system task while the store is unavailable. Successful
/// audio carries its own episode metadata and always outranks a duplicate error.
struct DeferredTransfers {
    struct Key: Hashable {
        let id: String
        let taskID: Int
    }

    enum Outcome {
        case staged
        case failure(DownloadFailure)
    }

    private var pending: [Key: Outcome] = [:]

    mutating func record(_ outcome: Outcome, for key: Key) {
        if case .failure = outcome {
            if case .staged = pending[key] { return }
            if case .failure(.storage) = pending[key] { return }
        }
        pending[key] = outcome
    }

    mutating func takeBatch() -> [Key: Outcome] {
        defer { pending = [:] }
        return pending
    }
}

extension DownloadManifest {
    func owns(_ taskID: Int) -> Bool { self.taskID == taskID && !pins.isEmpty }
}

/// A current owner outranks any legacy transfer. Without one, inspect
/// candidates in descending task order up to the first ambiguous file.
struct TransferPlan {
    private(set) var obsolete: [AudioFiles.Candidate] = []
    private(set) var candidates: [AudioFiles.Candidate] = []
    private(set) var barrier: DownloadFailure?

    init(_ files: AudioFiles.EpisodeFiles, owner: DownloadManifest?) {
        for candidate in files.transfers.sorted(by: { $0.taskID > $1.taskID }) {
            if let owner {
                if !owner.owns(candidate.taskID) {
                    obsolete.append(candidate)
                    continue
                }
            } else if let obstacle = Self.barrier(in: files, before: candidate.taskID) {
                barrier = obstacle
                return
            }
            candidates.append(candidate)
        }
        if owner == nil { barrier = Self.barrier(in: files) }
    }

    // Conflicts prevent automatic adoption. Only access failures should
    // prevent the listener from explicitly requesting a replacement.
    private static func barrier(in files: AudioFiles.EpisodeFiles, before taskID: Int? = nil) -> DownloadFailure? {
        var conflict = false
        for obstacle in files.obstacles {
            if let taskID, let other = obstacle.taskID, other < taskID { continue }
            if obstacle.reason == .locked { return .locked }
            conflict = true
        }
        return conflict ? .invalid : nil
    }
}

/// Publish only media changes. The installed library owns all listener edits.
struct DownloadUpdate {
    let episode: Episode
    let downloaded: Bool
    let retiredShow: Podcast?

    func apply(to library: inout Library) {
        library.remember(episode)
        library.records[episode.id]?.downloaded = downloaded
        if let show = retiredShow, !library.retainedShows.contains(where: { $0.id == show.id }) {
            library.retainedShows.append(show)
        }
    }
}
