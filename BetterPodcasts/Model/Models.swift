import Foundation

struct Podcast: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let author: String
    let artwork: URL
    let feed: URL
    let category: String
    let commentID: Int

    static func discussionURL(_ itemID: Int) -> URL {
        URL(string: "https://news.ycombinator.com/item?id=\(itemID)")!
    }
}

struct Episode: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let showID: String
    let title: String
    let summary: String
    let audioURL: URL
    let published: Date?
    let duration: Double
    var publisherTags: [String]?
    var publisherFiles: PublisherFiles?
    var transcripts: [PublisherFile]? { publisherFiles?.contents.transcripts }
    var chapters: PublisherFile? { publisherFiles?.contents.chapters }
}

// Relate node properties cannot contain nested maps. Keep this bounded
// group of publisher-owned references together as a single JSON string.
struct PublisherFiles: Codable, Hashable, Sendable {
    struct Contents: Codable, Hashable, Sendable {
        var transcripts: [PublisherFile] = []
        var chapters: PublisherFile?
    }

    var contents: Contents

    init?(_ contents: Contents) {
        guard !contents.transcripts.isEmpty || contents.chapters != nil else { return nil }
        self.contents = contents
    }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        contents = try JSONDecoder().decode(Contents.self, from: Data(value.utf8))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(String(decoding: JSONEncoder().encode(contents), as: UTF8.self))
    }
}

struct PublisherFile: Codable, Hashable, Sendable {
    let url: URL
    let mime: String
    let language: String
}

struct Playlist: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var episodeIDs: [String]
}

struct ListeningRecord: Sendable, Equatable {
    var episode: Episode
    var position = 0.0
    var duration = 0.0
    var lastPlayed = 0.0
    var finished = false
    var saved = false
    var downloaded = false

    var resumeAt: Double { finished ? 0 : position }
    fileprivate var finishedShow: String? { finished ? episode.showID : nil }
}

/// The record and its membership in Unplayed have one write path. Swift
/// writes subscript edits (including changes to a single field) back here.
struct ListeningRecords: Sendable, Equatable, Sequence {
    private var byID: [String: ListeningRecord] = [:]
    private var finishedByShow: [String: Set<String>] = [:]

    var values: Dictionary<String, ListeningRecord>.Values { byID.values }
    var keys: Dictionary<String, ListeningRecord>.Keys { byID.keys }
    var count: Int { byID.count }
    func makeIterator() -> Dictionary<String, ListeningRecord>.Iterator { byID.makeIterator() }

    func finished(in showID: String) -> Set<String> { finishedByShow[showID, default: []] }

    subscript(id: String) -> ListeningRecord? {
        get { byID[id] }
        set {
            let previous = byID[id]?.finishedShow
            byID[id] = newValue
            let next = newValue?.finishedShow
            guard previous != next else { return }
            if let previous {
                finishedByShow[previous]?.remove(id)
                if finishedByShow[previous]?.isEmpty == true { finishedByShow[previous] = nil }
            }
            if let next { finishedByShow[next, default: []].insert(id) }
        }
    }
}

struct Library: Sendable, Equatable {
    var retainedShows: [Podcast] = []
    var following: Set<String> = []
    var records = ListeningRecords()
    var playlists: [Playlist] = []
    #if os(iOS) // The standalone catalog parser does not link the download manifest.
    // An absent plan field predates trip ownership. An explicitly empty
    // collection can still require cleanup after an interrupted last unpin.
    var storedTrips: [Trip]?
    var trips: [Trip] {
        get { storedTrips ?? [] }
        set { storedTrips = newValue }
    }
    #endif
    var queue = Playlist(id: "queue", name: "Up Next", episodeIDs: [])
    var currentID: String?
    var rate: Float = 1

    mutating func remember(_ episode: Episode) {
        if records[episode.id] == nil {
            records[episode.id] = ListeningRecord(episode: episode)
        }
    }

    func episodes(in list: Playlist) -> [Episode] {
        list.episodeIDs.compactMap { records[$0]?.episode }
    }

    var history: [Episode] {
        records.values.filter { $0.lastPlayed > 0 }
            .sorted { $0.lastPlayed > $1.lastPlayed }.map(\.episode)
    }
}
