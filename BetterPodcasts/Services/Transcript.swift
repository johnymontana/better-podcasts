import Foundation

extension PublisherFile {
    enum Format {
        case webVTT, subRip, plain

        init?(mime: String) {
            switch mime {
            case "text/vtt": self = .webVTT
            case "application/x-subrip", "text/srt", "application/srt": self = .subRip
            case "text/plain": self = .plain
            default: return nil
            }
        }
    }

    var format: Format? { Format(mime: mime) }

    var languageName: String {
        language == "und" ? "Language unknown" : Locale.current.localizedString(forIdentifier: language) ?? language
    }
}

struct Transcript: Sendable {
    struct Source: Codable, Equatable, Sendable {
        let revision: UUID
        let publisher: PublisherFile?
        let hash: String
        var alignedAudio: String?
        var speechLocale: String?

        var language: String { speechLocale ?? publisher?.language ?? "und" }

        func isAligned(with mediaRevision: String?) -> Bool {
            alignedAudio != nil && alignedAudio == mediaRevision
        }
    }

    struct Cue: Codable, Equatable, Sendable {
        let text: String
        let range: Range<Int>? // milliseconds, nil for untimed text
    }

    let source: Source
    let cues: [Cue]
    let offsets: [Int]

    init(source: Source, cues: [Cue]) {
        self.source = source
        self.cues = cues
        var offset = 0
        offsets = cues.map { cue in
            defer { offset += cue.text.utf16.count + 1 }
            return offset
        }
    }

    static let byteLimit = 2 * 1024 * 1024

    static func parse(_ bytes: Data, format: PublisherFile.Format) throws -> [Cue] {
        guard bytes.count <= byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        guard var text = String(data: bytes, encoding: .utf8),
              !bytes.contains(where: { $0 < 32 && ![9, 10, 13].contains($0) }) else {
            throw URLError(.cannotDecodeContentData)
        }
        if text.first == "\u{feff}" { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if format == .webVTT {
            guard ["WEBVTT\n", "WEBVTT ", "WEBVTT\t"].contains(where: text.hasPrefix),
                  let header = text.range(of: "\n\n"), !text[..<header.lowerBound].contains("-->") else {
                throw URLError(.cannotDecodeContentData)
            }
            text.removeSubrange(..<header.upperBound)
        }
        var cues: [Cue] = []
        var block: [String] = []
        for line in (text + "\n\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if !value.isEmpty {
                block.append(value)
                continue
            }
            guard !block.isEmpty else { continue }
            defer { block.removeAll(keepingCapacity: true) }
            try Task.checkCancellation()
            if format == .webVTT, let first = block.first?.split(whereSeparator: \.isWhitespace).first,
               ["NOTE", "REGION", "STYLE"].contains(first) { continue }
            guard cues.count < 20_000 else { throw URLError(.dataLengthExceedsMaximum) }
            if format == .plain {
                cues.append(Cue(text: block.joined(separator: "\n"), range: nil))
                continue
            }
            let index = block[0].contains("-->") ? 0 : 1
            guard block.count > index + 1 else { throw URLError(.cannotDecodeContentData) }
            let fields = block[index].split(whereSeparator: \.isWhitespace)
            guard fields.count >= 3, fields[1] == "-->",
                  let start = milliseconds(fields[0], format),
                  let end = milliseconds(fields[2], format), end > start,
                  !block.dropFirst(index + 1).contains(where: { $0.contains("-->") })
            else { throw URLError(.cannotDecodeContentData) }
            let body = block.dropFirst(index + 1).joined(separator: "\n")
            cues.append(Cue(text: body, range: start..<end))
        }
        guard !cues.isEmpty else { throw URLError(.cannotDecodeContentData) }
        return cues
    }

    private static func milliseconds(_ time: Substring, _ format: PublisherFile.Format) -> Int? {
        let fraction = time.split(separator: format == .webVTT ? "." : ",", omittingEmptySubsequences: false)
        guard fraction.count == 2, fraction[1].count == 3 else { return nil }
        let fields = fraction[0].split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3 || (fields.count == 2 && format == .webVTT),
              fields.suffix(2).allSatisfy({ $0.count == 2 }),
              (fields + fraction.suffix(1)).allSatisfy({ (2...4).contains($0.count) && $0.allSatisfy(\.isNumber) }),
              let seconds = Int(fields[fields.count - 1]), seconds < 60,
              let minutes = Int(fields[fields.count - 2]), minutes < 60,
              let hours = fields.count == 3 ? Int(fields[0]) : 0,
              let ms = Int(fraction[1]) else { return nil }
        return ((hours * 60 + minutes) * 60 + seconds) * 1000 + ms
    }
}

struct TranscriptClient: Sendable {
    let services: AppServices
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()

    @concurrent
    func fetch(_ file: PublisherFile) async throws -> Data {
        guard file.format != nil, file.url.scheme?.lowercased() == "https",
              file.url.host?.isEmpty == false, file.url.user == nil, file.url.password == nil else {
            throw URLError(.unsupportedURL)
        }
        return try await services.policy.request {
            #if DEBUG
            if let fixtures = services.fixtures { return try fixtures.transcript(from: file.url) }
            #endif
            let (stream, response) = try await Self.session.bytes(from: file.url)
            defer { stream.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https", let mime = http.mimeType,
                  PublisherFile.Format(mime: mime) == file.format else { throw URLError(.badServerResponse) }
            guard response.expectedContentLength <= Transcript.byteLimit else {
                throw URLError(.dataLengthExceedsMaximum)
            }
            var bytes = Data()
            for try await byte in stream {
                guard bytes.count < Transcript.byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
                bytes.append(byte)
            }
            if response.expectedContentLength >= 0, http.value(forHTTPHeaderField: "Content-Encoding") == nil,
               bytes.count != response.expectedContentLength { throw URLError(.networkConnectionLost) }
            return bytes
        }
    }
}
