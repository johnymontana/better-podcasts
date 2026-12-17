import AVFoundation
import CryptoKit
import Foundation

struct VerifiedAudio: Codable, Equatable, Sendable {
    struct Stamp: Codable, Equatable {
        let bytes: Int64
        let inode: UInt64
        let modified: Int64

        init(_ url: URL) throws {
            // Open the file to check data protection as well as its directory entry.
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                throw CocoaError(.fileReadNoPermission)
            }
            bytes = info.st_size
            inode = info.st_ino
            modified = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        }
    }

    let ext: String
    let stamp: Stamp
    let revision: String
}

actor AudioFiles {
    let directory: URL

    init(directory: URL) { self.directory = directory }

    static func duration(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let (duration, precise) = try? await asset.load(.duration, .providesPreciseDurationAndTiming),
              precise else { return nil }
        return duration.seconds
    }

    // Bound simultaneous AVAsset reads while returning one slot per ranked input.
    static func durations(of urls: [URL]) async throws -> [Double?] {
        try await withThrowingTaskGroup(of: (Int, Double?).self) { group in
            var result = [Double?](repeating: nil, count: urls.count)
            let parallelism = 4
            for (index, url) in urls.enumerated() {
                if index >= parallelism, let (slot, value) = try await group.next() {
                    result[slot] = value
                }
                try Task.checkCancellation()
                group.addTask { (index, await duration(of: url)) }
            }
            for try await (slot, value) in group { result[slot] = value }
            try Task.checkCancellation()
            return result
        }
    }

    // ADR-0038. The attribute stays on the same file when verification
    // moves it. It describes a candidate, never a pin or a playable file.
    struct Transfer: Codable, Sendable {
        let episode: Episode
        let taskID: Int

        private static let key = "com.johnymontana.BetterPodcasts.transfer.v1"
        var stageName: String { Self.stageName(episode.id, taskID) }
        static func stageName(_ id: String, _ taskID: Int) -> String { ".\(id).\(taskID)" }

        static func stageIdentity(_ name: String) -> (id: String, taskID: Int)? {
            guard name.hasPrefix("."), let dot = name.lastIndex(of: "."), dot > name.startIndex,
                  let taskID = Int(name[name.index(after: dot)...]) else { return nil }
            return (String(name[..<dot].dropFirst()), taskID)
        }

        func attach(to url: URL) throws {
            let data = try JSONEncoder().encode(self)
            let result = data.withUnsafeBytes {
                setxattr(url.path, Self.key, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
            }
            guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }

        // Scan just the identity. Large summaries are decoded only for the
        // selected recording, and never retained in the directory inventory.
        fileprivate struct Identity: Decodable {
            let episode: EpisodeReference
            let taskID: Int
        }

        static func read(from url: URL) throws -> Self? {
            guard let value: Self = try decodeAttribute(url) else { return nil }
            let name = url.deletingPathExtension().lastPathComponent
            guard name == value.stageName || name == value.episode.id else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return value
        }

        fileprivate static func decodeAttribute<T: Decodable>(_ url: URL) throws -> T? {
            let size = getxattr(url.path, key, nil, 0, 0, XATTR_NOFOLLOW)
            if size < 0 {
                if errno == ENOATTR || errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            var data = Data(count: size)
            let count = data.withUnsafeMutableBytes {
                getxattr(url.path, key, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
            }
            guard count == size else { throw CocoaError(.fileReadUnknown) }
            return try JSONDecoder().decode(T.self, from: data)
        }

        static func clear(from url: URL) throws {
            if removexattr(url.path, key, XATTR_NOFOLLOW) != 0, errno != ENOATTR, errno != ENOENT {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    struct Candidate: Sendable {
        let url: URL
        let id: String
        let taskID: Int
    }

    struct EpisodeFiles: Sendable {
        fileprivate(set) var finals: [URL] = []
        fileprivate(set) var transfers: [Candidate] = []
        fileprivate var stages: [Int: URL] = [:]
        private(set) var obstacles: [(url: URL, taskID: Int?, reason: DownloadFailure)] = []

        private(set) var hasErrors = false

        func stage(_ taskID: Int?) -> URL? { taskID.flatMap { stages[$0] } }

        func blockedFile(taskID: Int?, audio: VerifiedAudio?) -> URL? {
            let blocked = obstacles.lazy.filter { $0.reason == .locked }
            if let taskID, let stage = blocked.first(where: { $0.taskID == taskID }) { return stage.url }
            return blocked.first { $0.taskID == nil && (audio == nil || audio?.ext == $0.url.pathExtension) }?.url
        }

        func ownedFile(taskID: Int) -> URL? {
            transfers.first { $0.taskID == taskID }?.url ?? stages[taskID]
        }

        fileprivate mutating func inspect(_ url: URL, id: String, stage: Int?, committed: VerifiedAudio?) {
            do {
                // A directory at an audio path warrants a warning. It can
                // block a rename but is never a recording to adopt or remove.
                if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    hasErrors = true
                    return
                }
                if stage == nil, let committed, committed.ext == url.pathExtension,
                   try VerifiedAudio.Stamp(url) == committed.stamp {
                    // A commit may have succeeded just before metadata cleanup.
                    finals.append(url)
                } else if let tag: Transfer.Identity = try Transfer.decodeAttribute(url) {
                    guard tag.episode.id == id, stage == nil || tag.taskID == stage else {
                        obstacles.append((url, stage, .invalid))
                        return
                    }
                    transfers.append(Candidate(url: url, id: id, taskID: tag.taskID))
                } else if let stage {
                    stages[stage] = url
                } else {
                    finals.append(url)
                }
            } catch is DecodingError {
                // Reject an undecodable tag without adopting or deleting the file.
                return
            } catch {
                hasErrors = true
                obstacles.append((url, stage, .locked))
            }
        }
    }

    typealias Inventory = [String: EpisodeFiles]

    func inventory(committed: [String: VerifiedAudio], for id: String? = nil) throws -> Inventory {
        try AppServices.prepareBackupExcludedDirectory(directory)
        var scanError: Error?
        guard let entries = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsSubdirectoryDescendants],
            errorHandler: { _, error in scanError = error; return false }
        ) else { throw CocoaError(.fileReadUnknown) }
        var result = Inventory()
        for case let url as URL in entries {
            let name = url.deletingPathExtension().lastPathComponent
            let stage = Transfer.stageIdentity(name)
            let episodeID = stage?.id ?? name
            if let id, episodeID != id { continue }
            result[episodeID, default: EpisodeFiles()].inspect(url, id: episodeID, stage: stage?.taskID,
                                                              committed: committed[episodeID])
        }
        if let scanError { throw scanError }
        return result
    }

    // Only cold recovery and unknown legacy transfers need a directory walk.
    // For an established owner the set of possible names is bounded by the
    // supported containers and the task IDs in the manifest and callback.
    func files(for id: String, tasks: Set<Int>, committed: VerifiedAudio? = nil) throws -> EpisodeFiles {
        try AppServices.prepareBackupExcludedDirectory(directory)
        var result = EpisodeFiles()
        func inspect(_ url: URL, stage: Int?) throws {
            var info = stat()
            if lstat(url.path, &info) != 0 {
                if errno == ENOENT { return }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            result.inspect(url, id: id, stage: stage, committed: committed)
        }
        for container in Container.allCases {
            try inspect(final(id: id, ext: container.rawValue), stage: nil)
            for task in tasks {
                let url = directory.appending(component: Transfer.stageName(id, task))
                    .appendingPathExtension(container.rawValue)
                try inspect(url, stage: task)
            }
        }
        return result
    }

    func retireAlternates(for id: String, keeping audio: VerifiedAudio, known: [URL]?) throws {
        let finals = try known ?? files(for: id, tasks: []).finals
        for url in finals where url.pathExtension != audio.ext {
            // A transfer may have arrived since the inventory was taken.
            guard url.deletingPathExtension().lastPathComponent == id,
                  try Transfer.read(from: url) == nil else { continue }
            try remove(url)
        }
    }

    func removeOwnedFile(for episode: Episode, taskID: Int) throws {
        let snapshot = try files(for: episode.id, tasks: [taskID])
        if let candidate = snapshot.transfers.first(where: { $0.taskID == taskID }) {
            try discard(candidate)
        } else if let stage = snapshot.stage(taskID) {
            try removeStage(stage, id: episode.id, taskID: taskID)
        } else if snapshot.blockedFile(taskID: taskID, audio: nil) != nil {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    func episode(for candidate: Candidate) throws -> Episode {
        guard let live = try Transfer.read(from: candidate.url), live.taskID == candidate.taskID,
              live.episode.id == candidate.id else { throw CocoaError(.fileReadCorruptFile) }
        return live.episode
    }

    func discard(_ candidate: Candidate) throws {
        // A different stage may already have replaced the final file.
        guard let live: Transfer.Identity = try Transfer.decodeAttribute(candidate.url),
              live.taskID == candidate.taskID, live.episode.id == candidate.id else { return }
        try remove(candidate.url)
    }

    func removeStage(_ url: URL, id: String, taskID: Int, matching stamp: VerifiedAudio.Stamp? = nil) throws {
        guard url.deletingPathExtension().lastPathComponent == Transfer.stageName(id, taskID) else { return }
        if let live: Transfer.Identity = try Transfer.decodeAttribute(url),
           live.taskID != taskID || live.episode.id != id { return }
        try remove(url, matching: stamp)
    }

    func finishTransfer(for episode: Episode, audio: VerifiedAudio) throws {
        let url = final(episode, ext: audio.ext)
        guard try VerifiedAudio.Stamp(url) == audio.stamp else { return }
        try Transfer.clear(from: url)
    }

    nonisolated func final(_ episode: Episode, ext: String) -> URL {
        final(id: episode.id, ext: ext)
    }

    private nonisolated func final(id: String, ext: String) -> URL {
        directory.appending(component: id).appendingPathExtension(ext)
    }

    func verifiedIDs(in audio: [String: VerifiedAudio]) throws -> Set<String> {
        var ids = Set<String>()
        for (id, file) in audio {
            try Task.checkCancellation()
            let url = final(id: id, ext: file.ext)
            if (try? VerifiedAudio.Stamp(url)) == file.stamp { ids.insert(id) }
        }
        return ids
    }

    // Called on the serial URLSession delegate queue. The temporary URL dies on return.
    nonisolated func stage(_ location: URL, episode: Episode, taskID: Int,
                           response: URLResponse?, expected: Int64) throws -> URL {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let mime = http.mimeType?.lowercased() ?? ""
        guard mime.hasPrefix("audio/") || ["", "application/octet-stream", "binary/octet-stream",
                                          "video/mp4", "application/mp4"].contains(mime) else {
            throw URLError(.cannotDecodeContentData)
        }
        let bytes = try VerifiedAudio.Stamp(location).bytes
        for length in [expected, http.expectedContentLength] where length >= 0 && length != bytes {
            throw URLError(.networkConnectionLost)
        }
        let ext = try Self.container(at: location).rawValue
        try AppServices.prepareBackupExcludedDirectory(directory)
        let transfer = Transfer(episode: episode, taskID: taskID)
        let url = directory.appending(component: transfer.stageName).appendingPathExtension(ext)
        try transfer.attach(to: location)
        try FileManager.default.moveItem(at: location, to: url)
        return url
    }

    #if DEBUG
    func stageFixture(_ clip: URL, episode: Episode, taskID: Int) throws -> URL {
        let temp = directory.appending(component: UUID().uuidString)
        try FileManager.default.copyItem(at: clip, to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        let response = HTTPURLResponse(url: episode.audioURL, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "audio/mp4"])
        return try stage(temp, episode: episode, taskID: taskID, response: response, expected: -1)
    }
    #endif

    func remove(_ url: URL, matching expected: VerifiedAudio.Stamp? = nil) throws {
        do {
            let current = try VerifiedAudio.Stamp(url)
            if let expected, current != expected { return }
        }
        catch POSIXError.ENOENT { return }
        try FileManager.default.removeItem(at: url)
    }

    // Validate in place before the same-volume rename. Reopening after either boundary
    // can repeat this operation with the stage or the final URL.
    func verify(_ url: URL, for episode: Episode, expected: Int64?,
                previous: VerifiedAudio? = nil, taskID: Int? = nil) throws -> VerifiedAudio {
        let stamp = try VerifiedAudio.Stamp(url)
        do {
            return try validate(url, stamp: stamp, for: episode, expected: expected, previous: previous)
        } catch {
            if let taskID, !DownloadFailure(error).preservesFile {
                try? removeStage(url, id: episode.id, taskID: taskID, matching: stamp)
            }
            throw error
        }
    }

    private func validate(_ url: URL, stamp: VerifiedAudio.Stamp, for episode: Episode,
                          expected: Int64?, previous: VerifiedAudio?) throws -> VerifiedAudio {
        guard stamp.bytes > 0, expected == nil || expected == stamp.bytes else {
            throw URLError(.networkConnectionLost)
        }
        if let previous, previous.stamp == stamp, previous.ext == url.pathExtension { return previous }
        let ext = try Self.container(at: url).rawValue
        guard ext == url.pathExtension else { throw URLError(.cannotDecodeContentData) }
        let audio = try AVAudioFile(forReading: url)
        let length = audio.length
        guard length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                        frameCapacity: 16_384) else {
            throw URLError(.cannotDecodeContentData)
        }
        var frames: Int64 = 0
        while frames < length {
            try audio.read(into: buffer)
            guard buffer.frameLength > 0 else { throw URLError(.cannotDecodeContentData) }
            frames += Int64(buffer.frameLength)
        }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 256 * 1024), !data.isEmpty {
            hash.update(data: data)
        }
        guard try file.offset() == UInt64(stamp.bytes), try VerifiedAudio.Stamp(url) == stamp else {
            throw URLError(.cannotDecodeContentData)
        }
        let destination = final(episode, ext: ext)
        if url != destination {
            // Never replace a protected file or a directory on a retry.
            do { _ = try VerifiedAudio.Stamp(destination) }
            catch let error as POSIXError where error.code == .ENOENT {}
            guard rename(url.path, destination.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        return VerifiedAudio(ext: ext, stamp: stamp, revision: Data(hash.finalize()).base64EncodedString())
    }

    private enum Container: String, CaseIterable { case mp3, aac, m4a, flac, wav, aiff, caf }

    private static func container(at url: URL) throws -> Container {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let header = try file.read(upToCount: 16) ?? Data()
        guard header.count >= 12 else { throw URLError(.cannotDecodeContentData) }
        if header.starts(with: "ID3".utf8) { return .mp3 }
        if header.dropFirst(4).starts(with: "ftyp".utf8) { return .m4a }
        if header.starts(with: "fLaC".utf8) { return .flac }
        if header.starts(with: "RIFF".utf8) { return .wav }
        if header.starts(with: "FORM".utf8) { return .aiff }
        if header.starts(with: "caff".utf8) { return .caf }
        if header[0] == 0xff, header[1] & 0xe0 == 0xe0 {
            return header[1] & 0xf6 == 0xf0 ? .aac : .mp3
        }
        throw URLError(.cannotDecodeContentData)
    }
}
