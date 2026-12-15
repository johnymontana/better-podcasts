import CryptoKit
import Foundation

extension Data {
    var sha256Hex: String {
        SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined()
    }
}

struct FeedCredits: Sendable {
    struct Credit: Codable, Hashable, Sendable {
        let name: String
        let attributes: [String: String]

        var role: String { attributes["role"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "host" }
    }

    var channel: [Credit] = []
    var episodes: [String: [Credit]] = [:]
}

struct FeedClient: Sendable {
    // The macOS starter-catalog tool only parses local XML.
    #if os(iOS)
    var policy = AppServices.current.policy
    #if DEBUG
    var transport: (@Sendable (URLRequest) async throws -> (Data, HTTPURLResponse))?
    var fixtures = AppServices.current.fixtures
    var response: FixtureServices.Response = {
        switch ProcessInfo.processInfo.environment["BP_TEST_FEED"] {
        case "pages": .pages
        case "keyword": .keyword
        case "topics": .topics
        case "guests": .guests
        case "transcripts": .transcripts
        case "hanging": .slow(.seconds(120))
        case "offline": .offline
        default: .normal
        }
    }()
    #endif

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration)
    }()

    struct Validators: Equatable, Sendable {
        var etag: String?
        var modified: String?
    }

    struct Response: Sendable {
        let validators: Validators
        let episodes: [Episode]? // nil only for a conditional 304
        var credits = FeedCredits()

        init(validators: Validators, parser: XMLParser?, show: Podcast) throws {
            self.validators = validators
            if let parser {
                let feed = try FeedClient.read(parser, for: show)
                episodes = feed.episodes
                credits = feed.credits
            } else {
                episodes = nil
            }
        }
    }

    private static let loads = FeedLoads()

    func episodes(for show: Podcast) async throws -> [Episode] {
        guard let episodes = try await fetch(show, validators: Validators()).episodes else { throw FeedError.invalid }
        return episodes
    }

    @concurrent
    func fetch(_ show: Podcast, validators: Validators) async throws -> Response {
        try await policy.request { try await load(show, validators: validators) }
    }

    @concurrent
    private func load(_ show: Podcast, validators: Validators) async throws -> Response {
        await Self.loads.acquire()
        defer { Task { await Self.loads.release() } }
        try Task.checkCancellation()
        var request = URLRequest(url: show.feed, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(validators.etag, forHTTPHeaderField: "If-None-Match")
        request.setValue(validators.modified, forHTTPHeaderField: "If-Modified-Since")
        #if DEBUG
        if let transport {
            let (data, http) = try await transport(request)
            return try decode(http, validators, show) { XMLParser(data: data) }
        }
        if let fixtures {
            let data = try await fixtures.feed(from: show.feed, response: response)
            return try Response(validators: Validators(), parser: XMLParser(data: data), show: show)
        }
        #endif
        // Avoid holding both a large archive and the decoded episodes in memory.
        let (file, response) = try await Self.session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse else { throw FeedError.invalid }
        return try decode(http, validators, show) { XMLParser(contentsOf: file) }
    }

    private func decode(_ http: HTTPURLResponse, _ prior: Validators, _ show: Podcast,
                        parser: () -> XMLParser?) throws -> Response {
        try Task.checkCancellation()
        let etag = http.value(forHTTPHeaderField: "ETag")
        let modified = http.value(forHTTPHeaderField: "Last-Modified")
        if http.statusCode == 304 {
            guard prior != Validators() else { throw FeedError.invalid }
            return try Response(validators: Validators(etag: etag ?? prior.etag, modified: modified ?? prior.modified),
                                parser: nil, show: show)
        }
        guard http.statusCode == 200 else {
            throw FeedError.http(http.statusCode, http.value(forHTTPHeaderField: "Retry-After"))
        }
        guard let parser = parser() else { throw FeedError.invalid }
        return try Response(validators: Validators(etag: etag, modified: modified), parser: parser, show: show)
    }

    #endif

    static func parse(_ parser: XMLParser, for show: Podcast) throws -> [Episode] {
        try read(parser, for: show).episodes
    }

    private static func read(_ parser: XMLParser, for show: Podcast) throws -> (episodes: [Episode], credits: FeedCredits) {
        let reader = FeedReader(show: show)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let success = parser.parse()
        try Task.checkCancellation()
        guard success else { throw FeedError.invalid }
        guard !reader.episodes.isEmpty else { throw FeedError.noAudio }
        // Stable sort retains the publisher's order for ties and undated episodes.
        let episodes = reader.episodes.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        return (episodes, reader.credits)
    }
}

private actor FeedLoads {
    private var available = 3
    private var queue: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if available > 0 {
            available -= 1
        } else {
            await withCheckedContinuation { queue.append($0) }
        }
    }

    func release() {
        if queue.isEmpty { available += 1 }
        else { queue.removeFirst().resume() }
    }
}

enum FeedError: LocalizedError {
    case http(Int, String?), invalid, noAudio

    func retryDate(from now: Date) -> Date? {
        guard case .http(_, let value?) = self else { return nil }
        if let seconds = UInt(value) { return now.addingTimeInterval(TimeInterval(seconds)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: value)
    }

    var errorDescription: String? {
        switch self {
        case .http(let status, _): "The podcast feed returned HTTP \(status). Try again later."
        case .invalid: "The publisher's podcast feed couldn’t be read."
        case .noAudio: "This feed has no playable audio episodes."
        }
    }
}

private final class FeedReader: NSObject, XMLParserDelegate {
    private struct Item {
        var title = ""
        var guid = ""
        var summary = ""
        var audioURL: URL?
        var published: Date?
        var duration: Double = 0
        var tags: Set<String> = []
        var people: [FeedCredits.Credit] = []
        var files = PublisherFiles.Contents()

        mutating func addTag(_ text: String) {
            let tag = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if tags.count < 16, (1...128).contains(tag.utf8.count) { tags.insert(tag) }
        }
    }

    private let show: Podcast
    private var seen: Set<String> = []
    private(set) var episodes: [Episode] = []
    private(set) var credits = FeedCredits()
    private var parents: [String] = []
    private var person: [String: String]?
    private var item = Item()
    private var itemDepth = 0
    private var field = ""
    private var text = ""

    init(show: Podcast) { self.show = show }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        let name = (qualifiedName ?? elementName).lowercased()
        let parent = parents.last ?? ""
        parents.append(name)
        if person != nil { person = nil } // Reject nested markup inside a name.
        if elementName == "person", namespaceURI == "https://podcastindex.org/namespace/1.0",
           (itemDepth == 1 || (itemDepth == 0 && ["channel", "feed", "atom:feed"].contains(parent))),
           attributes.count <= 16, attributes.allSatisfy({ $0.key.utf8.count <= 128 && $0.value.utf8.count <= 2048 }) {
            person = attributes
            text = ""
        }
        if itemDepth == 0 {
            guard ["item", "entry", "atom:entry"].contains(name) else { return }
            if Task.isCancelled { parser.abortParsing() }
            item = Item()
            itemDepth = 1
            return
        }
        itemDepth += 1
        if name == "enclosure" || name == "media:content" ||
            (["link", "atom:link"].contains(name) && attributes["rel"] == "enclosure") {
            if item.audioURL == nil, let url = audioURL(attributes) {
                item.audioURL = url
                item.duration = Self.seconds(attributes["duration"] ?? "") ?? item.duration
            }
        }
        if itemDepth == 2 {
            field = name.hasPrefix("atom:") ? String(name.dropFirst(5)) : name
            text = ""
            if namespaceURI == "https://podcastindex.org/namespace/1.0",
               elementName == "transcript" || elementName == "chapters",
               let file = publisherFile(attributes) {
                if elementName == "chapters" {
                    item.files.chapters = file
                } else if item.files.transcripts.count < 16, !item.files.transcripts.contains(file) {
                    item.files.transcripts.append(file)
                }
            }
            if field == "category", let term = attributes["term"] {
                item.addTag(term)
                field = ""
            }
        } else if ["p", "br", "div", "li"].contains(name) {
            text += "\n"
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // Some feeds embed large transcripts or base64 images.
        if (itemDepth >= 2 || person != nil) && text.utf8.count < 32_768 {
            text += string.prefix(32_768)
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock.prefix(32_768), as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        parents.removeLast()
        if let attributes = person {
            person = nil
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, text.utf8.count <= 512 {
                let credit = FeedCredits.Credit(name: text, attributes: attributes)
                if itemDepth == 0 {
                    if credits.channel.count < 64, !credits.channel.contains(credit) { credits.channel.append(credit) }
                } else if item.people.count < 64, !item.people.contains(credit) {
                    item.people.append(credit)
                }
            }
        }
        guard itemDepth > 0 else { return }
        defer { itemDepth -= 1 }
        if itemDepth == 1 {
            finishItem()
            return
        }
        guard itemDepth == 2 else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        switch field {
        case "title": item.title = Self.plainText(value)
        case "itunes:title" where item.title.isEmpty: item.title = Self.plainText(value)
        case "category": item.addTag(value)
        case "guid", "id": item.guid = value
        case "description", "summary", "itunes:summary", "content:encoded", "content":
            if value.utf8.count > item.summary.utf8.count {
                let summary = Self.plainText(value)
                if summary.count > item.summary.count { item.summary = summary }
            }
        case "pubdate", "published", "dc:date": item.published = date(value) ?? item.published
        case "updated" where item.published == nil: item.published = date(value)
        case "itunes:duration", "duration": item.duration = Self.seconds(value) ?? item.duration
        default: break
        }
    }

    private func finishItem() {
        guard !item.title.isEmpty, let audio = item.audioURL else { return }
        let key = item.guid.isEmpty ? audio.absoluteString : item.guid
        let id = Data("\(show.id)\u{0}\(key)".utf8).sha256Hex
        guard seen.insert(id).inserted else { return }
        if !item.people.isEmpty { credits.episodes[id] = item.people }
        episodes.append(Episode(
            id: id, showID: show.id, title: item.title, summary: item.summary,
            audioURL: Self.playbackURL(audio), published: item.published, duration: item.duration,
            publisherTags: item.tags.isEmpty ? nil : item.tags.sorted(),
            publisherFiles: PublisherFiles(item.files)
        ))
    }

    // BBC's selector chooses the redirect scheme separately from the request scheme.
    // Apply that transport correction only after deriving the existing episode ID.
    private static func playbackURL(_ url: URL) -> URL {
        guard url.host?.lowercased() == "open.live.bbc.co.uk", url.port == nil,
              url.user == nil, url.password == nil,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let selector = #/(/mediaselector/6/redir/version/2\.0/mediaset/audio-nondrm-download-rss(?:-low)?/proto/)http(/vpid/[a-z0-9]+\.mp3)/#
        guard let match = parts.percentEncodedPath.wholeMatch(of: selector) else { return url }
        parts.percentEncodedPath = "\(match.1)https\(match.2)"
        return parts.url ?? url
    }

    private func publisherFile(_ attributes: [String: String]) -> PublisherFile? {
        guard let raw = attributes["url"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...2048).contains(raw.utf8.count),
              let url = URL(string: raw, relativeTo: show.feed)?.absoluteURL,
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil,
              let type = attributes["type"], (1...128).contains(type.utf8.count) else { return nil }
        let mime = type.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        let language = attributes["language"]?.trimmingCharacters(in: .whitespaces).lowercased() ?? "und"
        guard !mime.isEmpty, (1...63).contains(language.utf8.count),
              language.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return PublisherFile(url: url, mime: mime, language: language)
    }

    private func audioURL(_ attributes: [String: String]) -> URL? {
        guard let raw = (attributes["url"] ?? attributes["href"])?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, let url = URL(string: raw, relativeTo: show.feed)?.absoluteURL,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        let type = attributes["type"]?.lowercased() ?? ""
        let medium = attributes["medium"]?.lowercased()
        let audioTypes = ["mp3", "m4a", "mp4", "aac", "wav", "aif", "aiff", "caf", "flac"]
        guard type.hasPrefix("audio/") || medium == "audio" ||
            ((type.isEmpty || type == "application/octet-stream") && medium == nil &&
                audioTypes.contains(url.pathExtension.lowercased())) else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    private static func seconds(_ value: String) -> Double? {
        let fields = value.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count) else { return nil }
        var total: Double = 0
        for (index, field) in fields.enumerated() {
            guard let number = Double(field), number.isFinite, number >= 0,
                  index == 0 || number < 60 else { return nil }
            total = total * 60 + number
        }
        return total.isFinite && total < 31_536_000 ? total : nil
    }

    // Reuse formatters throughout the archive. RSS uses RFC 822 and Atom uses ISO 8601.
    private lazy var rssDates = ["d MMM yyyy HH:mm:ss z", "d MMM yyyy HH:mm z"].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = format
        return formatter
    }

    private func date(_ value: String) -> Date? {
        if value.dropFirst(10).first == "T" {
            if let result = try? Date.ISO8601FormatStyle().parse(value) { return result }
            return try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value)
        }
        let date = (value.split(separator: ",", maxSplits: 1).last.map(String.init) ?? value)
            .trimmingCharacters(in: .whitespaces)
        for formatter in rssDates {
            if let parsed = formatter.date(from: date) { return parsed }
        }
        return nil
    }

    // NSAttributedString's HTML importer may synchronously wait for the main thread.
    private static func plainText(_ value: String) -> String {
        var result = value
        if result.contains("<") {
            result = result.replacingOccurrences(of: #"(?i)<(?:br|/?p|/?li|/?div)\b[^>]*>"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"</?[A-Za-z][^>]*>"#, with: "", options: .regularExpression)
        }
        if result.contains("&") {
            let input = result as NSString
            var output = ""
            var start = 0
            for match in entities.matches(in: result, range: NSRange(location: 0, length: input.length)) {
                guard let decoded = decode(input.substring(with: match.range(at: 1))) else { continue }
                output += input.substring(with: NSRange(location: start, length: match.range.location - start))
                output += decoded
                start = NSMaxRange(match.range)
            }
            result = output + input.substring(from: start)
        }
        return result.split(whereSeparator: \.isNewline).map {
            $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static let entities = try! NSRegularExpression(pattern: #"&(#x?[0-9a-fA-F]+|[a-zA-Z]+);"#)
    private static let replacements = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "rsquo": "’", "lsquo": "‘", "ldquo": "“",
        "rdquo": "”", "hellip": "…", "bull": "•", "copy": "©", "trade": "™"
    ]

    private static func decode(_ name: String) -> String? {
        guard name.hasPrefix("#") else { return replacements[name] }
        let hex = name.hasPrefix("#x")
        guard let code = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
              let scalar = Unicode.Scalar(code) else { return nil }
        return String(scalar)
    }
}
