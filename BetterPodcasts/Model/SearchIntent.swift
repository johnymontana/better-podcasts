import Foundation

/// An in-memory draft. Only a listener can resolve a warning or request a preview.
struct SearchIntent: Equatable, Sendable {
    static let budgets = [30, 45, 60, 90, 120, 180]
    var query: SearchRepository.Query
    var minutes: Int?
    var warning: String?

    private static var local: Regex<Substring> {
        #/\b(?:download(?:ed|s) only|only download(?:ed|s)|on this device|offline only|local only|no streaming|without streaming)\b/#
    }

    private static var unfinished: Regex<Substring> {
        #/\b(?:(?:excluding|exclude|skip|no|without|not|(?:don't|do not|never) (?:include|allow)) (?:finished|completed|played)(?: episodes?)?|excluding episodes i've finished|unfinished(?: only)?)\b/#
    }

    static func recognizes(_ text: String) -> Bool {
        let lower = text.lowercased().replacing("’", with: "'")
        return lower.contains(#/\b(mix|minutes?|mins?|hours?)\b/#) || lower.contains(local) || lower.contains(unfinished)
    }

    static func fits(_ text: String) -> Bool { text.utf8.count <= 1024 && text.count <= 256 }

    init(_ text: String, controls: SearchRepository.Query, topics: [Topic], catalog: [Podcast]) {
        query = controls
        query.term = ""
        guard Self.fits(text) else {
            warning = "Shorten the request to 256 characters or choose filters manually."
            return
        }
        let trim = CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ".?!"))
        var rest = text.trimmingCharacters(in: trim).lowercased().replacing("’", with: "'")
        let mix = rest.contains(#/\bmix\b/#)
        let duration = #/\b(?:(episodes? (?:under|up to)|under|up to) )?(\d+)[ -]?(minutes?|mins?|hours?)(?: (each|per episode|total|in total))?\b/#
        var total: Int?
        var cap: Int?
        for match in rest.matches(of: duration) {
            guard let n = Int(match.2), (1...360).contains(n) else {
                warning = "Check the time. Use whole minutes within the available limits."
                continue
            }
            let value = match.3.hasPrefix("hour") ? n * 60 : n
            let each = match.1?.hasPrefix("episode") == true || match.4 == "each" || match.4 == "per episode"
            if each {
                if value > 360 || (cap != nil && cap != value) || match.4?.contains("total") == true {
                    warning = "Choose a single limit of up to 360 minutes per episode."
                } else { cap = value }
            } else if !Self.budgets.contains(value) || (total != nil && total != value) {
                warning = "Choose one available time for the whole mix."
            } else if match.1 != nil && !mix && match.4 == nil {
                warning = "Is this time for the whole mix or for each episode?"
            } else { total = value }
        }
        minutes = total ?? (mix ? 90 : nil)
        if let cap, let chosen = controls.maxMinutes, chosen != cap {
            warning = "Your episode limit differs from the request. Check the limit per episode."
        }
        query.maxMinutes = controls.maxMinutes ?? cap
        rest = rest.replacing(duration, with: " ")
        // Consume exclusions first so “don't include finished” cannot also match “include finished”.
        let excludesFinished = rest.contains(Self.unfinished)
        rest = rest.replacing(Self.unfinished, with: " ")
        let include = #/\b(?:include|including|allow) (?:finished|completed|played)(?: episodes?)?\b/#
        let includesFinished = rest.contains(include)
        if includesFinished && (controls.unfinished || excludesFinished) {
            warning = "Choose whether to include finished episodes."
        }
        query.unfinished = controls.unfinished || excludesFinished || (minutes != nil && !includesFinished)
        rest = rest.replacing(include, with: " ")
        query.localOnly = controls.localOnly || rest.contains(Self.local) || minutes != nil
        rest = rest.replacing(Self.local, with: " ")
            .replacing(#/^(?:give me|build|make|create|find)(?: a)?\b/#, with: " ")
            .replacing(#/\bmix\b/#, with: " ")
            .replacing(#/\s+/#, with: " ")

        // Consume complete clauses only. An unrecognized exclusion or dangling number
        // must stay visible, even if the model returns a plausible shorter phrase.
        for clause in rest.split(separator: ",") {
            let part = String(clause).trimmingCharacters(in: .whitespacesAndNewlines)
                .replacing(#/^episodes? /#, with: "")
                .replacing(#/^(?:on |about |and )/#, with: "")
            if part.isEmpty || part == "episodes" { continue }
            if part.hasPrefix("from ") || part.hasPrefix("show ") {
                let name = String(part.dropFirst(5))
                guard let id = Self.show(named: name, in: catalog), query.showID == nil || query.showID == id else {
                    warning = "Choose one recognized show from the catalog."
                    continue
                }
                query.showID = id
                continue
            }
            if part.contains(#/\d|^[-+]|\b(?:or|not|no|don't|never|only|under|over|at least|excluding|exclude|without|except|skip|finished|completed|unplayed|from|per|minutes?|hours?|seconds?)\b/#) {
                warning = "Some constraints are unclear. Reword the request or review the filters below."
                continue
            }
            let name = part.replacing(#/^topic /#, with: "")
            if let topic = Self.topic(named: name, in: topics) {
                if !controls.topicIDs.isEmpty && !controls.topicIDs.contains(topic) {
                    warning = "Your selected topics differ from the request."
                } else { query.topicIDs.insert(topic) }
            } else if part.hasPrefix("topic ") || !query.term.isEmpty {
                warning = "Check the topic or enter one keyword phrase."
            } else { query.term = part }
        }
    }

    var canApply: Bool {
        warning == nil && Self.fits(query.term)
            && (minutes.map(Self.budgets.contains) ?? true)
            && (query.maxMinutes.map((1...360).contains) ?? true)
            && (minutes == nil || query.localOnly)
    }

    private static func show(named name: String, in catalog: [Podcast]) -> String? {
        let matches = catalog.filter { $0.title.lowercased() == name.lowercased() }
        return matches.count == 1 ? matches.first?.id : nil
    }

    private static func topic(named name: String, in topics: [Topic]) -> String? {
        guard let topic = TopicTaxonomy.reviewed.topic(named: name), topics.contains(where: { $0.id == topic.id })
        else { return nil }
        return topic.id
    }

    /// The model can suggest how to split free text. It never sets a time, scope or exclusion.
    struct Suggestion: Equatable, Sendable {
        var phrase = ""
        var topic = ""
        var show = ""
    }

    func applying(_ suggestion: Suggestion, topics: [Topic], catalog: [Podcast]) -> SearchIntent? {
        let fields = [suggestion.phrase, suggestion.topic, suggestion.show].filter { !$0.isEmpty }
        guard canApply, !fields.isEmpty, fields.allSatisfy({
            Self.fits($0) && query.term.localizedCaseInsensitiveContains($0)
        }) else { return nil }
        var draft = self
        if !suggestion.topic.isEmpty {
            guard let id = Self.topic(named: suggestion.topic, in: topics),
                  query.topicIDs.isEmpty || query.topicIDs.contains(id) else { return nil }
            draft.query.topicIDs.insert(id)
        }
        if !suggestion.show.isEmpty {
            guard let id = Self.show(named: suggestion.show, in: catalog),
                  query.showID == nil || query.showID == id else { return nil }
            draft.query.showID = id
        }
        draft.query.term = suggestion.phrase
        return draft
    }
}
