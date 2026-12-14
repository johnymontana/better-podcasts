import Foundation
import Observation
import UIKit

@MainActor
final class DownloadAppDelegate: NSObject, UIApplicationDelegate {
    private static var completion: (() -> Void)?

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == Downloads.sessionID else { return completionHandler() }
        Self.completion = completionHandler
    }

    static func finishEvents() {
        let handler = completion
        completion = nil
        handler?()
    }
}

// The main delegate queue serializes file moves, cancellation and the observable state.
// A background session owns the actual transfer, including while the app is suspended.
@MainActor @Observable
final class Downloads: NSObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = Downloads()
    static let sessionID = (Bundle.main.bundleIdentifier ?? "BetterPodcasts") + ".downloads"
    private let folder = URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
    private var files: [String: URL] = [:]
    private var active: [String: URLSessionDownloadTask] = [:]
    private var fractions: [Int: Double] = [:]
    @ObservationIgnored private var cancelled: Set<Int> = []
    @ObservationIgnored private var changes: [(Episode, Bool)] = []
    @ObservationIgnored var onChange: ((Episode, Bool) -> Void)? {
        didSet {
            guard let onChange else { return }
            let pending = changes
            changes.removeAll()
            for (episode, saved) in pending { onChange(episode, saved) }
        }
    }
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    override init() {
        super.init()
        let contents = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        for url in contents ?? [] {
            files[url.deletingPathExtension().lastPathComponent] = url
        }
        Task {
            for case let task as URLSessionDownloadTask in await session.allTasks where task.state == .running {
                guard let episode = metadata(for: task), files[episode.id] == nil else {
                    task.cancel()
                    continue
                }
                if let other = active[episode.id], other.taskIdentifier != task.taskIdentifier {
                    task.cancel()
                } else {
                    active[episode.id] = task
                    fractions[task.taskIdentifier] = task.progress.fractionCompleted
                }
            }
        }
    }

    func localURL(for episode: Episode) -> URL? { files[episode.id] }

    func progress(for episode: Episode) -> Double? {
        guard let task = active[episode.id] else { return nil }
        return fractions[task.taskIdentifier] ?? 0
    }

    func start(_ episode: Episode) {
        guard active[episode.id] == nil, files[episode.id] == nil else { return }
        do {
            // URLSession keeps the description with the task across process launches.
            let description = String(decoding: try JSONEncoder().encode(episode), as: UTF8.self)
            let task = session.downloadTask(with: episode.audioURL)
            task.taskDescription = description
            active[episode.id] = task
            task.resume()
        } catch {
            onError?(error.localizedDescription)
        }
    }

    func cancel(_ episode: Episode) {
        guard let task = active.removeValue(forKey: episode.id) else { return }
        cancelled.insert(task.taskIdentifier)
        fractions[task.taskIdentifier] = nil
        task.cancel()
    }

    func remove(_ episode: Episode) {
        cancel(episode)
        guard let url = files[episode.id] else { return }
        do {
            try FileManager.default.removeItem(at: url)
            files[episode.id] = nil
            notify(episode, saved: false)
        } catch {
            onError?(error.localizedDescription)
        }
    }

    private func notify(_ episode: Episode, saved: Bool) {
        if let onChange { onChange(episode, saved) }
        else { changes.append((episode, saved)) }
    }

    private func metadata(for task: URLSessionTask) -> Episode? {
        guard let json = task.taskDescription else { return nil }
        return try? JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    func urlSession(
        _ session: URLSession, downloadTask task: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0, !cancelled.contains(task.taskIdentifier) else { return }
        let fraction = min(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 1)
        if fraction - (fractions[task.taskIdentifier] ?? 0) >= 0.01 {
            fractions[task.taskIdentifier] = fraction
        }
    }

    func urlSession(
        _ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        guard !cancelled.contains(task.taskIdentifier), let episode = metadata(for: task),
              files[episode.id] == nil, active[episode.id].map({ $0.taskIdentifier == task.taskIdentifier }) ?? true
        else { return }

        do {
            // The temporary file is only guaranteed to exist during this callback.
            let ext = try Self.audioExtension(for: task.response, at: location)
            var directory = folder
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let url = directory.appending(component: episode.id).appendingPathExtension(ext)
            try FileManager.default.moveItem(at: location, to: url)
            files[episode.id] = url
            notify(episode, saved: true)
        } catch {
            onError?("Couldn’t download “\(episode.title)”. \(error.localizedDescription)")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        fractions[task.taskIdentifier] = nil
        guard cancelled.remove(task.taskIdentifier) == nil, let episode = metadata(for: task) else { return }
        if active[episode.id]?.taskIdentifier == task.taskIdentifier { active[episode.id] = nil }
        if let error, (error as? URLError)?.code != .cancelled {
            onError?("Couldn’t download “\(episode.title)”. \(error.localizedDescription)")
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DownloadAppDelegate.finishEvents()
    }

    private static func audioExtension(for response: URLResponse?, at url: URL) throws -> String {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let mime = http.mimeType?.lowercased() ?? ""
        guard mime.hasPrefix("audio/") || ["", "application/octet-stream", "binary/octet-stream", "video/mp4", "application/mp4"].contains(mime) else {
            throw URLError(.cannotDecodeContentData)
        }
        // Podcast CDNs frequently use extensionless URLs or application/octet-stream.
        // Inspect the container, so even a 200 error page cannot become a download.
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
