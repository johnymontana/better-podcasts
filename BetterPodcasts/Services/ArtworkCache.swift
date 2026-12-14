import ImageIO
import UIKit

/// One repository per library. The artwork URL is the catalog's revision for a show.
actor ArtworkCache {
    private let services: AppServices
    private var pinned: Set<String> = []
    private var requests: [String: Task<UIImage?, Never>] = [:]

    init(services: AppServices) {
        self.services = services
    }

    private func filename(_ show: Podcast) -> String {
        Data("\(show.id)\u{0}\(show.artwork.absoluteString)".utf8).sha256Hex + ".png"
    }

    /// Rebuild from the committed manifest. Never scan or delete anything in Downloads.
    func syncPins(_ shows: Set<Podcast>) async {
        guard !Task.isCancelled else { return }
        let previous = pinned
        pinned = Set(shows.map(filename))
        let files = FileManager.default
        let contents = try? files.contentsOfDirectory(at: services.pinnedArtworkDirectory,
                                                       includingPropertiesForKeys: nil)
        for file in contents ?? [] where file.pathExtension == "png" && !pinned.contains(file.lastPathComponent) {
            try? files.removeItem(at: file)
        }
        // One slow publisher must not hold up other covers. Leave existing pins alone
        // when another episode finishes, and revisit all pins on a fresh launch.
        await withTaskGroup(of: Void.self) { group in
            for show in shows {
                let key = filename(show)
                if previous.contains(key), files.fileExists(atPath: services.pinnedArtworkDirectory.appending(component: key).path) {
                    continue
                }
                group.addTask { _ = await self.image(for: show) }
            }
        }
    }

    /// A trip preview must never cause a request.
    func cachedCover(_ show: Podcast) -> UIImage? {
        let key = filename(show)
        let kept = services.pinnedArtworkDirectory.appending(component: key)
        if let data = try? Data(contentsOf: kept), let image = thumbnail(data) { return image }
        let temporary = services.artworkDirectory.appending(component: key)
        guard let data = try? Data(contentsOf: temporary), let image = thumbnail(data) else { return nil }
        if pinned.contains(key) { store(data, key: key) }
        return image
    }

    func image(for show: Podcast) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let key = filename(show)
        if let request = requests[key] { return await request.value }
        let request = Task<UIImage?, Never> {
            defer { requests[key] = nil }
            if let local = cachedCover(show) { return local }
            guard let data = try? await services.artworkData(from: show.artwork),
                  let image = thumbnail(data) else { return nil }
            // Recheck ownership after the await. A playlist may have disappeared.
            if let bytes = image.pngData() { store(bytes, key: key) }
            return image
        }
        requests[key] = request
        return await request.value
    }

    private func store(_ data: Data, key: String) {
        let keep = pinned.contains(key)
        var directory = keep ? services.pinnedArtworkDirectory : services.artworkDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if keep {
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
            }
            try data.write(to: directory.appending(component: key), options: .atomic)
        } catch {
            // The current image is still displayable. A later request can retry storage.
        }
    }

    private func thumbnail(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return UIImage(cgImage: image)
    }
}
