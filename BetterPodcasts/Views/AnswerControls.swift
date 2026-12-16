import SwiftUI

struct AnswerPreference: View {
    @Environment(AppModel.self) private var app

    var searchTerm: String?
    @State private var checking = false

    var body: some View {
        let answers = app.answers
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { answers.enabled }, set: {
                answers.setEnabled($0)
                checking = $0
            })) {
                Label("On-device answers", systemImage: "sparkles")
                    .font(searchTerm == nil ? .headline : .subheadline.bold())
            }
            .tint(Color.lagoon)
            if searchTerm == nil || searchTerm?.hasSuffix("?") == true || checking {
                Text(message)
                    .font(.subheadline).foregroundStyle(Color.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                if answers.enabled, answers.readiness != .ready {
                    Button("Check again") { answers.refresh() }
                        .buttonStyle(.borderless).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                }
            }
        }
        .onChange(of: searchTerm) { checking = false }
        .onAppear { answers.refresh() }
        .onChange(of: answers.readiness) { AccessibilityNotification.Announcement(message).post() }
    }

    private var message: String {
        switch app.answers.readiness {
        case nil: "Turn on to check this device. You can always search and read sources."
        case .ready: "Model ready. Answers run here only when you ask."
        case .requiresUpdate: "Answers need iOS 26 or later. Keep using local search on this version."
        case .ineligible: "This device doesn’t support Apple Intelligence. Search the local library instead."
        case .intelligenceOff: "Turn on Apple Intelligence in Settings, then check again."
        case .modelNotReady: "The local model isn’t ready. Check Apple Intelligence in Settings and try again later."
        case .unsupportedLocale: "Choose a supported language in Settings or continue with local search."
        case .unavailable: "The local model is unavailable. Try again later or use local search."
        }
    }
}

/// Evidence belongs to an already displayed result page. Retrying it must
/// neither repeat the search nor advance its cursor.
enum AnswerEvidence {
    case idle, loading(UUID), ready([AnswerSource]), failed

    var request: UUID? {
        if case .loading(let id) = self { return id }
        return nil
    }

    var sources: [AnswerSource] {
        get {
            if case .ready(let sources) = self { return sources }
            return []
        }
        set { self = .ready(newValue) }
    }

    var missingText: Bool {
        if case .ready(let sources) = self { return sources.isEmpty }
        return false
    }
}

struct AnswerPrompt: View {
    @Environment(AppModel.self) private var app
    let question: AnswerQuestion
    let query: SearchRepository.Query
    @Binding var sources: [AnswerSource]

    var body: some View {
        let answers = app.answers
        if answers.readiness == .ready {
            if !SearchIntent.fits(question.text) {
                Text("Shorten the question to ask on this device.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        if answers.state == .working {
                            answers.cancel()
                            AccessibilityNotification.Announcement("Answer canceled.").post()
                        } else {
                            answers.ask(question, sources: sources) { source in
                                let valid = await app.isCurrent(source, query: query)
                                if !valid && !Task.isCancelled { sources.removeAll { $0 == source } }
                                return valid
                            }
                        }
                    } label: {
                        Label(answers.state == .working ? "Cancel answer" : "Ask on this device",
                              systemImage: answers.state == .working ? "xmark.circle" : "sparkles")
                            .font(.headline).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                    }
                    if let status { Text(status).font(.subheadline).foregroundStyle(Color.mutedInk) }
                }
                .onChange(of: answers.state) {
                    if let status { AccessibilityNotification.Announcement(status).post() }
                }
            }
        }
        ForEach(orderedSources) { source in
            let selected = answers.state == .excerpt(source)
            NavigationLink(value: SourceRoute(source: source, query: query)) {
                VStack(alignment: .leading, spacing: 8) {
                    if selected {
                        Label("On-device selection", systemImage: "sparkles").font(.headline)
                            .foregroundStyle(Color.lagoon)
                    }
                    attribution(source.origin)
                        .font(.subheadline.bold()).foregroundStyle(Color.lagoon).monospacedDigit()
                    Text(verbatim: source.text).lineSpacing(3)
                    Text(action(source.origin)).font(.footnote.weight(.medium)).foregroundStyle(Color.mutedInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(17).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 20))
            }
            .multilineTextAlignment(.leading).buttonStyle(.plain)
            .accessibilityIdentifier(identifier(source))
        }
    }

    private var orderedSources: [AnswerSource] {
        guard case .excerpt(let selected) = app.answers.state, sources.contains(selected) else { return sources }
        return [selected] + sources.filter { $0 != selected }
    }

    private func identifier(_ source: AnswerSource) -> String {
        if let post = source.post, app.shows[post.show]?.commentID == post.id {
            return "Read discussion"
        }
        return "source." + source.id
    }

    private func action(_ origin: AnswerSource.Origin) -> String {
        switch origin {
        case .post: "Read the post and reply"
        case .notes: "Read episode notes"
        case .passage: "Read transcript"
        }
    }

    @ViewBuilder private func attribution(_ origin: AnswerSource.Origin) -> some View {
        switch origin {
        case .post(let post):
            let name = post.author.map { "Contributor \($0)" } ?? "Author unavailable"
            let kind = post.parent == nil || post.parent == DiscussionRepository.story ? "Post" : "Reply"
            Label("\(app.shows[post.show]?.title ?? "Hacker News") · \(kind) · \(name) · \(post.stance.capitalized) mention",
                  systemImage: "text.bubble")
        case .notes(let episode):
            Label("Notes · \(episode.title)", systemImage: "doc.text")
        case .passage(let episode, _, let range):
            let times = range.map { " · \((Double($0.lowerBound) / 1000).clock)–\((Double($0.upperBound) / 1000).clock)" } ?? ""
            Label("Transcript · \(episode.title)\(times)", systemImage: "text.quote")
        }
    }

    private var status: String? {
        switch app.answers.state {
        case .idle, .filters: nil
        case .working: "Looking for an answer on this device…"
        case .excerpt: "Selected one local excerpt. Open it to check the context."
        case .noMatch: "Couldn’t verify an answer. Read the excerpts for context."
        case .refused: sources.contains(where: { $0.post != nil })
            ? "The model declined this question. Try another show or read the discussion."
            : "The model declined this question. You can still read the excerpts."
        case .interrupted: "Answer interrupted. Try again or read the excerpts."
        }
    }
}

struct SourceRoute: Hashable {
    let source: AnswerSource
    let query: SearchRepository.Query
}

struct SourceReader: View {
    @Environment(AppModel.self) private var app
    let source: AnswerSource
    let query: SearchRepository.Query
    @State private var current: Bool?

    var body: some View {
        Group {
            if current == true {
                switch source.origin {
                case .post(let post):
                    DiscussionView(id: post.id)
                case .passage(let episode, let match, _):
                    TranscriptReader(episode: episode, match: match)
                case .notes(let episode):
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(episode.title).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                            Text(verbatim: source.text).padding(16)
                                .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 17))
                            if episode.summary != source.text {
                                Text(verbatim: episode.summary).lineSpacing(3).textSelection(.enabled)
                            }
                        }
                        .padding(20).frame(maxWidth: 640, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .foregroundStyle(Color.ink).background(Color.sand.ignoresSafeArea())
                    .navigationTitle("Episode notes").navigationBarTitleDisplayMode(.inline)
                }
            } else if current == false {
                ContentUnavailableView("Source changed", systemImage: "doc.text",
                                       description: Text("Go back to Search to check for current excerpts."))
            } else {
                ProgressView("Checking source…")
            }
        }
        .task { current = await app.isCurrent(source, query: query) }
    }
}
