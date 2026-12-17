import SwiftUI

struct Episode: Identifiable, Hashable, Sendable {
    let id, title, show, art, category, author, summary, date: String
    let minutes: Int
    var mb: Int { (minutes * 8 + 9) / 10 }

    static let samples: [Episode] = {
        func item(_ key: String, _ art: Int, _ title: String, _ minutes: Int, _ date: String, _ summary: String) -> Episode {
            let show = Sources.index[art]!
            return Episode(id: key, title: title, show: show.name, art: "cover\(art)", category: show.topic,
                           author: show.author, summary: summary, date: date, minutes: minutes)
        }
        return [
            item("visa", 7, "Visa", 187, "Mar 23", "How a group of banks turned a piece of plastic into a global payment network. A story about trust, incentives and network effects."),
            item("beach", 10, "The Secret Lives of Beaches", 34, "Today", "Where does the sand under a beach towel actually come from? Meet the people who redesign a shoreline, one grain at a time."),
            item("sea", 40, "Who Owns the Ocean?", 42, "Today", "Follow an invisible line out to sea to learn how countries share the open ocean, from fishing rights to the cables on the seabed."),
            item("tide", 142, "The Other Side of the Tide", 28, "Yesterday", "A field trip through a tide pool reveals how the smallest creatures shape the world along the coast."),
            item("fork", 61, "Inside the AI Hardware Race", 47, "Yesterday", "A look at the new generation of personal devices and the future of on-device computing."),
            item("cards", 143, "The Price of a Swipe", 21, "Dec 11", "When a customer pays by card, who gets the fee? Trace a payment through merchants, banks and the network between them."),
            item("port", 45, "Venice and the Sea", 31, "Dec 10", "A voyage along the trade routes that made a city of islands into a maritime power."),
            item("silk", 8, "Wrath of the Khans", 96, "Dec 9", "The opening chapter of a story about the Mongol Empire and its influence on the world."),
            item("banks", 15, "The Rails Beneath Our Money", 39, "Dec 8", "How do banks settle a payment in seconds? A conversation about the history and future of money in motion."),
            item("aztec", 35, "The City on the Lake", 125, "Dec 7", "Reconstructing the canals, causeways and daily life of Tenochtitlan."),
            item("summer", 59, "The Longest Day of Summer", 57, "Dec 6", "Four stories of the plans we make in June and the memories we carry home in September."),
            item("rest", 4, "In Praise of Leisure", 26, "Dec 5", "What do philosophers mean when they talk about living well? On time, attention and the joy of doing very little."),
            item("costco", 7, "Costco", 178, "Dec 2", "The unlikely economics of a membership business and a very small markup."),
            item("roman-search", 40, "Why Do We Love Old Signs?", 32, "Nov 30", "Roman Mars joins PJ Vogt to explore the pull of the roadside neon sign."),
            item("roman-radio", 142, "An Ear for Architecture", 41, "Nov 29", "Roman Mars listens for the clues hidden inside everyday spaces."),
            item("maps", 10, "Drawing the Coastline", 29, "Nov 27", "A cartographer tries to draw the edge of the sea and encounters a mathematical paradox."),
            item("rome", 45, "A Day in Pompeii", 36, "Nov 22", "Walk the streets of an ancient port through its houses, shops and hand-painted signs."),
            item("coins", 143, "A Cashless Island", 19, "Nov 17", "Can an island run on credit cards alone? What happens when a payment terminal loses its connection?")
        ]
    }()
}

struct Sources: Sendable {
    let name, topic, author, handle, excerpt: String
    let post: Int
    init(_ name: String, _ topic: String, _ author: String, _ post: Int, _ handle: String, _ excerpt: String) {
        self.name = name; self.topic = topic; self.author = author
        self.post = post; self.handle = handle; self.excerpt = excerpt
    }
    // Short paraphrases of the public discussion. The sample episode listings above are illustrative.
    static let index: [Int: Sources] = [
        7: .init("Acquired","Business","Ben Gilbert & David Rosenthal",50876509,"rpicard","Suggests adding both Acquired and Hardcore History to the list."),
        8: .init("Hardcore History","History","Dan Carlin",50876509,"rpicard","Suggests adding both Acquired and Hardcore History to the list."),
        10: .init("99% Invisible","Design","Roman Mars",50876597,"lencastre","Names 99% Invisible in response to the question about favorite podcasts."),
        40: .init("Search Engine","Culture","PJ Vogt",50876890,"akerl_","Includes Search Engine for PJ Vogt’s deep dives into complex topics."),
        142: .init("Radiolab","Science","WNYC Studios",50880360,"prometheus1992","Keeps returning to Radiolab and Planet Money, among a few other shows."),
        61: .init("Hard Fork","Technology","The New York Times",50877003,"j_bum","Lists Hard Fork alongside Search Engine and This American Life."),
        143: .init("Planet Money","Business","NPR",50880360,"prometheus1992","Keeps returning to Planet Money and Radiolab, among a few other shows."),
        45: .init("The Rest Is History","History","Goalhanger",50876918,"quibono","Enjoys the show, with reservations about its use of secondary sources."),
        15: .init("Odd Lots","Business","Bloomberg",50876645,"Bayes7","Enjoys the show and especially appreciates its guests."),
        35: .init("Fall of Civilizations","History","Paul Cooper",50876855,"danparsonson","Finds the stories fascinating and well told, if sometimes bleak."),
        59: .init("This American Life","Culture","This American Life",50877003,"j_bum","Lists This American Life alongside Search Engine and Hard Fork."),
        4: .init("Philosophize This!","Culture","Stephen West",50876124,"adriancooney","Includes Philosophize This! in the original list that opened this discussion.")
    ]
    static func forShow(_ name: String) -> Sources? { index.values.first { $0.name == name } }
}

struct Mix: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var episodes: [Episode]
}

enum Destination: String, CaseIterable, Identifiable {
    case home = "Home", discover = "Discover", library = "Library", search = "Search"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .home: "house"
        case .discover: "safari"
        case .library: "books.vertical"
        case .search: "magnifyingglass"
        }
    }
}

enum Route: Hashable {
    case catalog, mentions, show(String), episode(Episode), evidence, thread(String), post(Int)
    case offline, queue, saved, history, playlist(UUID), guests(Bool), transcript(Episode, String)
}

@Observable @MainActor
final class Demo {
    let episodes = Episode.samples
    var shows: [Episode] {
        var seen = Set<String>()
        let featured = [episodes[0], episodes[4], episodes[3]]
        return (featured + episodes).filter { seen.insert($0.show).inserted }
    }
    var current = Episode.samples[0]
    var playing = false
    var rate = 1.0
    var queue = [Episode.samples[1], Episode.samples[5], Episode.samples[2]]
    var playlists = [
        Mix(name: "Island hopping", episodes: [1, 2, 3, 6, 10].map { Episode.samples[$0] }),
        Mix(name: "Money moves", episodes: [5, 8, 0].map { Episode.samples[$0] })
    ]
    var saved: Set = ["cards", "beach", "visa"]
    var follows: Set = ["Acquired", "99% Invisible", "Radiolab", "Search Engine", "Planet Money"]
    var history: [Episode] = [Episode.samples[0], Episode.samples[6], Episode.samples[2]]
    var downloads: Set = ["visa", "beach", "cards", "tide", "port", "banks", "rome", "coins"]
    var progress: [String: Double] = ["visa": 0.32, "port": 0.43, "sea": 0.24]
    var offline = false
    var intelligence = false
    var transcripts: Set = ["visa", "beach", "sea", "tide"]
    var sleep = "Off"
    var showPlayer = false
    var showMix = false
    var budget = 90
    var missing: Episode?
    var showSettings = false
    var destination = Destination.home
    var paths: [Destination: [Route]] = [:]
    var chosenTrip: UUID?
    var query = ""
    var localOnly = false
    var searchPosition: String?
    var shelfPositions: [Destination: String] = [:]
    var topic = "All topics"
    var downloadsOnly = false
    let firstRun: Bool
    var hasPlayer = true

    // Read the launch fixture once. Rebuilding a column never replays a push or opens a sheet.
    init(preview: String? = UserDefaults.standard.string(forKey: "preview")) {
        firstRun = preview == "first-run"
        switch preview {
        case "first-run":
            hasPlayer = false
            queue = []
            playlists = []
            saved = []
            follows = []
            history = []
            downloads = []
            progress = [:]
            transcripts = []
        case "settings": showSettings = true
        case "discover": destination = .discover
        case "library": destination = .library
        case "offline":
            downloads = ["visa", "beach", "cards"]
            paths[.home] = [.offline]
        case "search": destination = .search
        case "player": showPlayer = true
        case "mix":
            destination = .library
            downloads = ["visa", "beach", "cards", "tide"]
            showMix = true
        case "show": paths[.home] = [.show("Acquired")]
        case "episode": paths[.home] = [.episode(current)]
        case "thread": paths[.home] = [.thread("Acquired")]
        case "transcript": paths[.home] = [.transcript(current, "")]
        default: break // Home with a paused recording.
        }
    }

    var downloadSummary: String {
        downloads.isEmpty ? "No audio downloaded" :
            downloads.count == 1 ? "1 download" : "\(downloads.count) downloads"
    }

    subscript(path tab: Destination) -> [Route] {
        get { paths[tab, default: []] }
        set { paths[tab] = newValue }
    }

    func push(_ route: Route) {
        if paths[destination]?.last != route { paths[destination, default: []].append(route) }
    }

    func play(_ episode: Episode) {
        guard !offline || isLocal(episode) else { missing = episode; return }
        hasPlayer = true
        current = episode
        if progress[episode.id] == 1 { progress[episode.id] = 0 }
        queue.removeAll { $0 == episode }
        history.removeAll { $0 == episode }
        history.insert(episode, at: 0)
        playing = true
    }

    func togglePlayback() {
        if playing { playing = false } else { play(current) }
    }

    func toggleDownload(_ episode: Episode) {
        if isLocal(episode) {
            downloads.remove(episode.id)
            if offline && episode == current { playing = false }
        } else if offline { missing = episode }
        else { downloads.insert(episode.id) }
    }

    func toggleSave(_ episode: Episode) {
        if !saved.insert(episode.id).inserted { saved.remove(episode.id) }
    }
    func toggleFollow(_ name: String) {
        if !follows.insert(name).inserted { follows.remove(name) }
    }
    func seek(_ fraction: Double) { progress[current.id] = min(1, max(0, fraction)) }
    func isLocal(_ episode: Episode) -> Bool { downloads.contains(episode.id) }
    func remaining(_ episode: Episode) -> Int {
        Int(ceil(Double(episode.minutes) * (1 - (progress[episode.id] ?? 0)) / rate))
    }
    func showEpisodes(_ name: String) -> [Episode] { episodes.filter { $0.show == name } }

    func tick() {
        guard playing else { return }
        seek((progress[current.id] ?? 0) + rate / Double(current.minutes * 60))
        if progress[current.id] == 1 {
            playing = false
            if let next = queue.first, sleep == "Off" { play(next) }
        }
    }
}
