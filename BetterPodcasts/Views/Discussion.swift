import SwiftUI

struct DiscussionRoute: Hashable {
    let id: Int
}

private struct DiscussionPreparation: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.preparingSnapshot || app.discussionRevision == nil && !app.discussionFailed {
            ProgressView("Preparing discussion…")
        } else if app.discussionFailed {
            VStack(alignment: .leading, spacing: 6) {
                Text("Couldn’t prepare the local discussion.")
                if app.discussionRevision != nil {
                    Text("Showing the last reviewed results.").foregroundStyle(Color.mutedInk)
                }
                Button("Try again") { Task { await app.prepareDiscussion() } }
                    .frame(minHeight: 44)
            }
        }
    }
}

struct EpisodeMentions: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var items: [DiscussionRepository.MentionedEpisode] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DiscussionPreparation()
                if app.discussionRevision != nil {
                    section("Confirmed mentions", certainty: .confirmed)
                    section("Possible episodes", certainty: .possible)
                    if loading {
                        ProgressView("Loading episode mentions…").task { await load() }
                    } else if failed {
                        Button("Couldn’t read episode mentions. Try again") { loading = true }
                    } else if items.isEmpty && !app.preparingSnapshot && !app.discussionFailed {
                        ContentUnavailableView {
                            Label("No reviewed episode mentions yet", systemImage: "bubble.left.and.bubble.right")
                        } actions: {
                            Button("Back to shows") { dismiss() }
                        }
                    }
                }
            }
            .padding(20).frame(maxWidth: 700, alignment: .leading).frame(maxWidth: .infinity)
        }
        .environment(\.cachedArtworkOnly, true)
        .foregroundStyle(Color.ink).background(Color.sand.ignoresSafeArea())
        .navigationTitle("Episodes mentioned on HN").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func section(_ title: String, certainty: DiscussionRepository.EpisodeMention.Certainty) -> some View {
        let rows = items.filter { $0.certainty == certainty }
        if !rows.isEmpty {
            Text(title).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(rows) { row in
                    MentionedEpisodeRow(item: row)
                    Divider()
                }
            }
        }
    }

    private func load() async {
        do {
            let collection = try await app.readDiscussion { try await $0.mentionedEpisodes() }
            guard collection.revision == app.discussionVersion else { return }
            items = collection.items
            failed = false
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}

struct MentionCertainty: View {
    let source: DiscussionRepository.Source

    var body: some View {
        switch source.certainty {
        case .confirmed:
            Text("This episode").font(.beach(.footnote)).foregroundStyle(Color.lagoon)
        case .possible:
            Label("Possible match", systemImage: "questionmark.circle").font(.beach(.footnote)).foregroundStyle(Color.ink)
            if let explanation = source.explanation {
                Text(explanation).font(.reading(.footnote)).foregroundStyle(Color.ink)
            }
        case nil:
            Text("Show only").font(.beach(.footnote)).foregroundStyle(Color.mutedInk)
        }
    }
}

private struct MentionedEpisodeRow: View {
    @Environment(AppModel.self) private var app
    let item: DiscussionRepository.MentionedEpisode
    var inThread = false

    var body: some View {
        if let episode = item.episode {
            EpisodeRow(episode: episode, mention: item.primary)
        } else if inThread {
            unavailable.accessibilityElement(children: .combine)
        } else if item.sources.count == 1 {
            NavigationLink(value: DiscussionRoute(id: item.primary.id)) {
                HStack {
                    unavailable
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.lagoon)
                        .accessibilityHidden(true)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint("Read discussion")
            .accessibilityIdentifier("unavailable.\(item.id.show).\(item.primary.id)")
        } else {
            unavailable
            SourceLinks(sources: item.sources, episode: true, explainMissingText: false)
        }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let show = app.shows[item.id.show] {
                Text(show.title).font(.beach(.caption)).foregroundStyle(Color.lagoon)
            }
            Text(item.title).font(.beach(.headline))
            if let date = item.published {
                Text(date.formatted(date: .abbreviated, time: .omitted)).font(.reading(.caption))
            }
            MentionCertainty(source: item.primary)
            Text("Listing unavailable").font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
        }.multilineTextAlignment(.leading)
    }
}

struct DiscussionSource: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    var episodeID: String?
    var explainMissingText = false
    @State private var page: DiscussionRepository.SourcePage?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DiscussionPreparation()
            if app.discussionRevision != nil {
                if let page, page.revision == app.discussionVersion {
                    SourceLinks(sources: page.items, episode: episodeID != nil, explainMissingText: explainMissingText)
                } else if failed {
                    Button("Discussion unavailable. Try again") { Task { await load() } }
                } else {
                    ProgressView("Loading discussion…")
                }
            }
        }
        .task(id: app.discussionVersion) { await load() }
    }

    private func load() async {
        guard app.discussionRevision != nil else { return }
        failed = false
        do {
            page = try await app.readSources(show: show, episodeID: episodeID)
        } catch {
            if !Task.isCancelled && !(error is CancellationError) { failed = true }
        }
    }
}

private struct SourceLinks: View {
    let sources: [DiscussionRepository.Source]
    let episode: Bool
    let explainMissingText: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sources.count == 1, let source = sources.first {
                let action = "Read discussion"
                link(source, action: Text("Read discussion"), identifier: action) { heading }
            } else {
                heading.accessibilityAddTraits(.isHeader)
                ForEach(sources) { source in
                    link(source, action: itemMetadata(source.id, source.created),
                         identifier: "discussion.source.\(source.id)") { EmptyView() }
                    if source.id != sources.last?.id { Divider() }
                }
            }
        }
        .multilineTextAlignment(.leading).padding(17)
        .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 20))
    }

    private func link(_ source: DiscussionRepository.Source, action: Text, identifier: String,
                      @ViewBuilder heading: () -> some View) -> some View {
        DestinationLink(value: DiscussionRoute(id: source.id)) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    heading()
                    if episode { MentionCertainty(source: source) }
                    if let context = source.context {
                        Text(context).foregroundStyle(Color.ink).lineSpacing(2)
                    } else if explainMissingText && source.positionsOnly {
                        Text("The local discussion includes recommendation links and contributor counts. There’s no comment text to quote.")
                            .foregroundStyle(Color.ink).lineSpacing(2)
                    }
                    action.font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.lagoon)
                    .accessibilityHidden(true)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var heading: some View {
        Label("From Hacker News", systemImage: "bubble.left.and.bubble.right.fill")
            .font(.beach(.subheadline)).foregroundStyle(Color.lagoon)
    }
}

private func itemMetadata(_ id: Int, _ created: Int? = nil) -> Text {
    let item = Text("Item \(String(id))").font(.code())
    guard let created else { return item }
    let date = Date(timeIntervalSince1970: Double(created))
    return Text("\(item) · \(date.formatted(date: .abbreviated, time: .omitted))")
}

private extension DiscussionRepository.Post {
    var heading: String {
        if parent == nil { return "Original post" }
        switch state {
        case .deleted: return "Deleted comment"
        case .unavailable: return "Unavailable comment"
        case .present: return author.map { "Contributor \($0)" } ?? "Author unavailable"
        }
    }

    var bodyText: String {
        switch state {
        case .deleted: return "This comment was removed."
        case .unavailable: return "This item is missing from the snapshot."
        case .present: return context ?? "Text unavailable offline."
        }
    }
}

struct DiscussionView: View {
    @Environment(AppModel.self) private var app
    let id: Int
    @State private var page: DiscussionRepository.ThreadPage?
    @State private var replies: [DiscussionRepository.Post] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Ask HN: Best podcasts of 2026?").font(.beach(.title)).accessibilityAddTraits(.isHeader)
                DiscussionPreparation()
                if page?.revision == app.discussionVersion, let thread = page?.thread {
                    let post = thread.post
                    if let parent = post.parent {
                        NavigationLink(value: DiscussionRoute(id: parent)) {
                            Label(parent == DiscussionRepository.story ? "Parent · Original post" : "Parent comment",
                                  systemImage: "arrow.turn.up.left")
                                .font(.beach(.subheadline)).frame(minHeight: 44)
                        }.accessibilityIdentifier("parent.\(parent)")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(post.heading).font(.beach(.headline)).foregroundStyle(Color.lagoon)
                            .accessibilityAddTraits(.isHeader)
                        itemMetadata(post.id, post.created).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                        Text(post.bodyText).lineSpacing(3).textSelection(.enabled)
                    }
                    ForEach(thread.associations) { item in
                        MentionedEpisodeRow(item: item, inThread: true)
                    }
                    if !replies.isEmpty {
                        Text("Replies").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(replies) { reply in
                                NavigationLink(value: DiscussionRoute(id: reply.id)) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(reply.heading).font(.beach(.subheadline)).foregroundStyle(Color.lagoon)
                                            Text(reply.bodyText).lineSpacing(3)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.lagoon)
                                    }.multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityIdentifier("reply.\(reply.id)")
                            }
                            if page?.next != nil && !loading {
                                Button("More replies") { Task { await load(more: true) } }
                            }
                        }
                        .padding(.leading, 20)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.lagoon.opacity(0.28)).frame(width: 3)
                        }
                    }
                    if !thread.mentions.isEmpty {
                        Text("Shows mentioned").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                        ForEach(thread.mentions, id: \.show) { mention in
                            if let show = app.shows[mention.show] {
                                DiscussionShowLink(show: show, detail: mention.stance.capitalized + " mention")
                                    .accessibilityIdentifier("mention." + mention.show)
                            }
                        }
                    }
                } else if !loading && !failed {
                    Text("This item is missing from the snapshot.")
                    if id != DiscussionRepository.story {
                        NavigationLink("Read original post", value: DiscussionRoute(id: DiscussionRepository.story))
                    }
                }
                if loading && app.discussionRevision != nil { ProgressView("Loading discussion…") }
                if failed {
                    Button("Couldn’t read the discussion. Try again") { Task { await load() } }
                }
                if app.policy.allowsNetwork {
                    Link(destination: Podcast.discussionURL(id)) {
                        Label("Open item on Hacker News", systemImage: "arrow.up.right.square")
                            .font(.reading(.subheadline)).frame(minHeight: 44)
                    }.accessibilityHint("Opens a website. Requires a connection.")
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20).frame(maxWidth: 660, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Hacker News").navigationBarTitleDisplayMode(.inline)
        .task(id: app.discussionVersion) { await load() }
    }

    private func load(more: Bool = false) async {
        guard app.discussionRevision != nil else { return }
        let after = more ? page?.next : nil
        failed = false
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            let result = try await app.readThread(id: id, after: after)
            if after == nil { replies = [] }
            replies += result.replies
            page = result
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if error is EpisodeRepository.ExpiredCursor {
                page = nil
                replies = []
            }
            failed = true
        }
    }
}

private struct DiscussionShowLink: View {
    let show: Podcast
    let detail: String

    var body: some View {
        NavigationLink(value: DetailRoute(ShowSession(show))) {
            HStack(spacing: 14) {
                Cover(show: show, radius: 9).frame(width: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(show.title).font(.beach(.headline)).foregroundStyle(Color.ink)
                    Text(detail).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.lagoon)
            }.multilineTextAlignment(.leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// Share the same published rankings between Discover, show details and the
// supporting posts. The optional Discover section never holds up the shelf.
struct RecommendationResults<Content: View>: View {
    @Environment(AppModel.self) private var app
    let seed: String
    var quiet = false
    @ViewBuilder let content: ([DiscussionRepository.Recommendation]) -> Content

    private struct Request: Hashable {
        let seed: String
        let version: LibraryStore.Revision?
    }
    @State private var loaded: Request?
    @State private var results: [DiscussionRepository.Recommendation]?

    var body: some View {
        let request = Request(seed: seed, version: app.discussionVersion)
        VStack(alignment: .leading, spacing: 12) {
            if request.version?.discussion != nil {
                if loaded == request {
                    if let results {
                        content(results)
                    } else if !quiet {
                        Button("Couldn’t read recommendations. Try again") { Task { await load(request) } }
                    }
                } else if !quiet {
                    ProgressView("Loading recommendations…")
                }
            }
        }
        .task(id: request) { await load(request) }
    }

    private func load(_ request: Request) async {
        guard request.version?.discussion != nil, app.discussionVersion == request.version,
              loaded != request || results == nil else { return }
        loaded = nil
        let rows = try? await app.readDiscussion {
            try await $0.recommendations(for: request.seed, at: request.version)
        }
        guard !Task.isCancelled, request.version == app.discussionVersion else { return }
        results = rows
        loaded = request
    }
}

struct RecommendedShows: View {
    @Environment(AppModel.self) private var app
    let show: Podcast

    var body: some View {
        RecommendationResults(seed: show.id) { results in
            Text("Also recommended").font(.beach(.title2)).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            if results.isEmpty {
                Text("No shared recommendations in this discussion yet.")
                    .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
            }
            ForEach(results) { result in
                if let other = app.shows[result.id] {
                    DiscussionShowLink(show: other, detail: SupporterEvidence.reason(result.supporters.count))
                        .accessibilityIdentifier("recommended." + other.id)
                    SupporterEvidence(show: show, other: other, supporters: result.supporters)
                }
            }
        }
    }
}

struct RecommendationEvidence: View {
    @Environment(AppModel.self) private var app
    let seed: String
    let other: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DiscussionPreparation()
                RecommendationResults(seed: seed) { results in
                    if let result = results.first(where: { $0.id == other }),
                       let show = app.shows[seed], let partner = app.shows[other] {
                        Text("\(show.title) and \(partner.title)").font(.beach(.title)).accessibilityAddTraits(.isHeader)
                        Text(SupporterEvidence.reason(result.supporters.count))
                        SupporterEvidence(show: show, other: partner, supporters: result.supporters).posts
                    } else {
                        Text("These shows no longer have a shared recommendation in this discussion.")
                    }
                }
            }
            .padding(20).frame(maxWidth: 660, alignment: .leading).frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.ink).background(Color.sand.ignoresSafeArea())
        .navigationTitle("Recommended together").navigationBarTitleDisplayMode(.inline)
    }
}

struct SupporterEvidence: View {
    let show: Podcast
    let other: Podcast
    let supporters: [DiscussionRepository.Supporter]

    var body: some View {
        DisclosureGroup {
            posts
        } label: {
            Label("See who recommended both", systemImage: "person.2")
                .font(.beach(.subheadline)).frame(minHeight: 44)
                .foregroundStyle(Color.lagoon)
                .accessibilityLabel("See who recommended both \(show.title) and \(other.title)")
        }
    }

    var posts: some View {
        ForEach(supporters) { supporter in
            evidence(for: supporter)
        }
    }

    nonisolated static func reason(_ count: Int) -> String {
        count == 1 ? String(localized: "1 person recommended both shows")
                   : String(localized: "\(count) people recommended both shows")
    }

    private func evidence(for supporter: DiscussionRepository.Supporter) -> some View {
        let posts = Set(supporter.seedPosts).union(supporter.candidatePosts).sorted()
        return VStack(alignment: .leading, spacing: 4) {
            Text("Contributor \(supporter.id)").font(.beach(.headline)).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(posts, id: \.self) { id in
                let seed = supporter.seedPosts.contains(id)
                let candidate = supporter.candidatePosts.contains(id)
                let title = seed && candidate ? "Both shows" : seed ? show.title : other.title
                DestinationLink(value: DiscussionRoute(id: id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.beach(.subheadline))
                        itemMetadata(id).foregroundStyle(Color.mutedInk)
                    }
                    .multilineTextAlignment(.leading).foregroundStyle(Color.lagoon)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }.accessibilityIdentifier("evidence.\(id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}
