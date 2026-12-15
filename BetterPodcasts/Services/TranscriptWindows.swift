import Foundation

extension Transcript {
    // Coordinates in parsed text, with one separator between cues. Keep UTF-16
    // lengths so lookup works with composed characters and non-BMP scalars.
    struct Match: Hashable, Sendable {
        let revision: UUID
        let cue: Int
        let span: Range<Int>
    }

    struct Window: Codable, Sendable {
        let ordinal: Int
        let firstCue: Int
        let offset: Int
        let text: String
        let normalized: String?
        let textBytes: Int
        let sourceHash: String
        let language: String
        let transcribedOnDevice: Bool?
        let startMS: Int?
        let endMS: Int?
    }

    // Keeping each cue on one line lets a hit locate the exact subtitle,
    // even when the full-text analyzer matched across two of them.
    func windows(limit: Int = IndexJob.maximum) throws -> [Window] {
        let bound = 2048
        var result: [Window] = []
        var index = 0
        while index < cues.count && result.count < limit {
            try Task.checkCancellation()
            let first = index
            let start = cues[first].range?.lowerBound
            var end = cues[first].range?.upperBound
            var text = ""
            while index < cues.count {
                let cue = cues[index]
                let line = cue.text.replacingOccurrences(of: "\n", with: " ")
                if index > first {
                    if text.utf8.count + 1 + line.utf8.count > bound { break }
                    if let start, let time = cue.range {
                        if time.lowerBound < start || time.upperBound - start > 60_000 { break }
                        end = max(end ?? 0, time.upperBound)
                    }
                    text += "\n"
                }
                text += line
                index += 1
                if let start, let end, end - start >= 30_000,
                   let last = text.last, ".!?。！？".contains(last) { break }
                if text.utf8.count >= bound { break }
            }

            var rest = text[...]
            var offset = offsets[first]
            while !rest.isEmpty && result.count < limit {
                try Task.checkCancellation()
                // Split long paragraphs at character boundaries. A long subtitle
                // retains its one original cue range even when split.
                let stop = rest.utf8.index(rest.startIndex, offsetBy: bound, limitedBy: rest.endIndex) ?? rest.endIndex
                var boundary = String.Index(stop, within: rest)
                if boundary == nil {
                    boundary = rest.indices.prefix { $0 < stop }.last
                }
                let cut = max(rest.index(after: rest.startIndex), boundary ?? rest.endIndex)
                let part = String(rest[..<cut])
                let normalized = part.precomposedStringWithCanonicalMapping
                result.append(Window(ordinal: result.count, firstCue: first, offset: offset, text: part,
                    normalized: normalized.utf8.elementsEqual(part.utf8) ? nil : normalized,
                    textBytes: part.utf8.count, sourceHash: Data(normalized.utf8).sha256Hex,
                    language: source.language, transcribedOnDevice: source.speechLocale == nil ? nil : true,
                    startMS: start, endMS: end))
                offset += part.utf16.count
                rest = rest[cut...]
            }
            // Carry one complete subtitle into the next timed window when
            // there is room. Always make forward progress across gaps.
            if start != nil, index < cues.count, index > first + 1,
               let previous = cues[index - 1].range, let next = cues[index].range,
               next.upperBound - previous.lowerBound <= 60_000,
               cues[index - 1].text.utf8.count + cues[index].text.utf8.count < bound {
                index -= 1
            }
        }
        return result
    }

    func highlight(_ match: Match?, in index: Int) -> Range<String.Index>? {
        guard let match, match.revision == source.revision else { return nil }
        let text = cues[index].text
        let offset = offsets[index]
        let span = match.span.clamped(to: offset..<(offset + text.utf16.count))
        guard !span.isEmpty else { return nil }
        return Range(NSRange(location: span.lowerBound - offset, length: span.count), in: text)
    }
}
