// Compile with the production models and FeedClient. Only emit facts to the
// local capture process. Never copy publisher titles, descriptions or artwork.
import Foundation

struct Fact: Encodable {
    let id: String
    let audioURL: URL
    let published: Date?
    let duration: Double

    init(_ episode: Episode) {
        id = episode.id
        audioURL = episode.audioURL
        published = episode.published
        duration = episode.duration
    }
}

struct Feed: Encodable {
    let showID: String
    let facts: [Fact]
    let failure: String?
}

let catalog = try Data(contentsOf: URL(filePath: "BetterPodcasts/Resources/Catalog.json"))
let shows = try JSONDecoder().decode([Podcast].self, from: catalog)
let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .secondsSince1970
let directory = URL(filePath: CommandLine.arguments[1])
for show in shows {
    let file = directory.appending(path: show.id + ".xml")
    guard FileManager.default.fileExists(atPath: file.path()) else { continue }
    try autoreleasepool {
        let parser = XMLParser(data: try Data(contentsOf: file))
        let row: Feed
        do {
            let episodes = try FeedClient.parse(parser, for: show)
            row = Feed(showID: show.id, facts: episodes.map(Fact.init), failure: nil)
        } catch {
            row = Feed(showID: show.id, facts: [], failure: error.localizedDescription)
        }
        var data = try encoder.encode(row)
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
}
