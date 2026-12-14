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

    private nonisolated func prepare() throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    static func duration(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let (duration, precise) = try? await asset.load(.duration, .providesPreciseDurationAndTiming),
              precise else { return nil }
        return duration.seconds
    }

    func contents() throws -> [URL] {
        try prepare()
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    }

    nonisolated func final(_ episode: Episode, ext: String) -> URL {
        directory.appending(component: episode.id).appendingPathExtension(ext)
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
        let ext = try Self.audioExtension(at: location)
        try prepare()
        let url = directory.appending(component: ".\(episode.id).\(taskID).\(ext)")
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

    func remove(_ url: URL) throws {
        do { _ = try VerifiedAudio.Stamp(url) }
        catch POSIXError.ENOENT { return }
        try FileManager.default.removeItem(at: url)
    }

    // Validate in place before the same-volume rename. Reopening after either boundary
    // can repeat this operation with the stage or the final URL.
    func verify(_ url: URL, for episode: Episode, expected: Int64?,
                previous: VerifiedAudio? = nil) throws -> VerifiedAudio {
        let stamp = try VerifiedAudio.Stamp(url)
        guard stamp.bytes > 0, expected == nil || expected == stamp.bytes else {
            throw URLError(.networkConnectionLost)
        }
        if let previous, previous.stamp == stamp, previous.ext == url.pathExtension { return previous }
        let ext = try Self.audioExtension(at: url)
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

    private static func audioExtension(at url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let header = try file.read(upToCount: 16) ?? Data()
        guard header.count >= 12 else { throw URLError(.cannotDecodeContentData) }
        if header.starts(with: "ID3".utf8) { return "mp3" }
        if header.dropFirst(4).starts(with: "ftyp".utf8) { return "m4a" }
        if header.starts(with: "fLaC".utf8) { return "flac" }
        if header.starts(with: "RIFF".utf8) { return "wav" }
        if header.starts(with: "FORM".utf8) { return "aiff" }
        if header.starts(with: "caff".utf8) { return "caf" }
        if header[0] == 0xff, header[1] & 0xe0 == 0xe0 {
            return header[1] & 0xf6 == 0xf0 ? "aac" : "mp3"
        }
        throw URLError(.cannotDecodeContentData)
    }
}
