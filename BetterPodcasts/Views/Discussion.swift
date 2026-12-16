import SwiftUI

struct DiscussionRoute: Hashable {
    let id: Int
}

struct DiscussionSource: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    var episodeID: String?
    var explainMissingText = false
    @State private var source: DiscussionRepository.Source?
    @State private var revision: String?
    @State private var failed = false

    var body: some View {
        Group {
            if app.discussionFailed || failed {
                Button("Discussion unavailable. Try again") {
                    Task {
                        if app.discussionFailed { await app.prepareDiscussion() }
                        else { await load() }
                    }
                }
            } else if let source, revision == app.discussionRevision, app.discussion != nil {
                NavigationLink(value: DiscussionRoute(id: source.id)) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("From Hacker News", systemImage: "bubble.left.and.bubble.right.fill")
                                .font(.subheadline.bold())
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.foregroundStyle(Color.lagoon)
                        if let context = source.context {
                            Text(context).foregroundStyle(Color.ink).lineSpacing(2)
                        } else if explainMissingText && source.positionsOnly {
                            Text("The local discussion includes recommendation links and contributor counts. There’s no comment text to quote.")
                                .foregroundStyle(Color.ink).lineSpacing(2)
                        }
                        let scope = episodeID == nil ? "" : source.isEpisode ? "This episode · " : "Show only · "
                        Text(scope + "Read discussion").font(.footnote.weight(.medium)).foregroundStyle(Color.mutedInk)
                    }
                    .multilineTextAlignment(.leading).padding(17)
                    .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("Read discussion")
            } else {
                ProgressView("Preparing discussion…")
            }
        }
        .task(id: [app.discussionRevision, app.feedRevision]) { await load() }
    }

    private func load() async {
        guard let repository = app.discussion else { return }
        failed = false
        do {
            let current = app.discussionRevision
            let result = try await repository.source(show: show, episodeID: episodeID)
            guard !Task.isCancelled, current == app.discussionRevision else { return }
            source = result
            revision = current
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

private extension DiscussionRepository.Post {
    var metadata: String {
        let item = "Item \(id)"
        guard let created else { return item }
        let date = Date(timeIntervalSince1970: Double(created))
        return item + " · " + date.formatted(date: .abbreviated, time: .omitted)
    }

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
    @State private var thread: DiscussionRepository.Thread?
    @State private var replies: [DiscussionRepository.Post] = []
    @State private var hasMore = false
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Ask HN: Best podcasts of 2026?").font(.beach(.title)).accessibilityAddTraits(.isHeader)
                if let thread {
                    let post = thread.post
                    if let parent = post.parent {
                        NavigationLink(value: DiscussionRoute(id: parent)) {
                            Label(parent == DiscussionRepository.story ? "Parent · Original post" : "Parent comment",
                                  systemImage: "arrow.turn.up.left")
                                .font(.subheadline.bold()).frame(minHeight: 44)
                        }.accessibilityIdentifier("parent.\(parent)")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(post.heading).font(.headline).foregroundStyle(Color.lagoon)
                            .accessibilityAddTraits(.isHeader)
                        Text(post.metadata).font(.subheadline).foregroundStyle(Color.mutedInk)
                        Text(post.bodyText).lineSpacing(3).textSelection(.enabled)
                    }
                    ForEach(thread.episodes) { episode in EpisodeRow(episode: episode) }
                    if !replies.isEmpty {
                        Text("Replies").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(replies) { reply in
                                NavigationLink(value: DiscussionRoute(id: reply.id)) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(reply.heading).font(.subheadline.bold()).foregroundStyle(Color.lagoon)
                                            Text(reply.bodyText).lineSpacing(3)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.lagoon)
                                    }.multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityIdentifier("reply.\(reply.id)")
                            }
                            if hasMore && !loading {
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
                if loading { ProgressView("Loading discussion…") }
                if failed {
                    Button("Couldn’t read the discussion. Try again") { Task { await load() } }
                }
                if app.policy.allowsNetwork {
                    Link(destination: Podcast.discussionURL(id)) {
                        Label("Open item on Hacker News", systemImage: "arrow.up.right.square")
                            .font(.subheadline).frame(minHeight: 44)
                    }.accessibilityHint("Opens a website. Requires a connection.")
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20).frame(maxWidth: 660, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Hacker News").navigationBarTitleDisplayMode(.inline)
        .task(id: app.feedRevision) { await load() }
    }

    private func load(more: Bool = false) async {
        guard let repository = app.discussion else { return }
        failed = false
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            let detail = try await repository.thread(id: id)
            let page = try await repository.replies(to: id, after: more ? replies.last?.ordinal ?? -1 : -1, limit: 21)
            try Task.checkCancellation()
            thread = detail
            if !more { replies = [] }
            replies += page.prefix(20)
            hasMore = page.count > 20
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

private struct DiscussionShowLink: View {
    let show: Podcast
    let detail: String

    var body: some View {
        NavigationLink(value: DetailRoute(show)) {
            HStack(spacing: 14) {
                Cover(show: show, radius: 9).frame(width: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(show.title).font(.headline).foregroundStyle(Color.ink)
                    Text(detail).font(.subheadline).foregroundStyle(Color.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.lagoon)
            }.multilineTextAlignment(.leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct RecommendedShows: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    @State private var results: [DiscussionRepository.Recommendation]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let results {
                Text("Also recommended").font(.beach(.title2)).foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                if results.isEmpty {
                    Text("No shared recommendations in this discussion yet.")
                        .font(.subheadline).foregroundStyle(Color.mutedInk)
                }
                ForEach(results) { result in
                    if let other = app.shows[result.id] {
                        DiscussionShowLink(show: other, detail: SupporterEvidence.reason(result.supporters.count))
                            .accessibilityIdentifier("recommended." + other.id)
                        SupporterEvidence(show: show, other: other, supporters: result.supporters)
                    }
                }
            }
            if failed {
                Button("Couldn’t read recommendations. Try again") { Task { await load() } }
            }
        }
        .task(id: app.discussion != nil) { await load() }
    }

    private func load() async {
        guard let repository = app.discussion else { return }
        failed = false
        do {
            let rows = try await repository.recommendations(for: show.id)
            if !Task.isCancelled { results = rows }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct SupporterEvidence: View {
    let show: Podcast
    let other: Podcast
    let supporters: [DiscussionRepository.Supporter]

    var body: some View {
        DisclosureGroup {
            ForEach(supporters) { supporter in
                evidence(for: supporter)
            }
        } label: {
            Label("See who recommended both", systemImage: "person.2")
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                .foregroundStyle(Color.lagoon)
                .accessibilityLabel("See who recommended both \(show.title) and \(other.title)")
        }
    }

    nonisolated static func reason(_ count: Int) -> String {
        count == 1 ? "1 person recommended both shows" : "\(count) people recommended both shows"
    }

    private func evidence(for supporter: DiscussionRepository.Supporter) -> some View {
        let posts = Set(supporter.seedPosts).union(supporter.candidatePosts).sorted()
        return VStack(alignment: .leading, spacing: 4) {
            Text("Contributor \(supporter.id)").font(.headline).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(posts, id: \.self) { id in
                let seed = supporter.seedPosts.contains(id)
                let candidate = supporter.candidatePosts.contains(id)
                let title = seed && candidate ? "Both shows" : seed ? show.title : other.title
                NavigationLink(value: DiscussionRoute(id: id)) {
                    Label("\(title) · Item \(String(id))", systemImage: "bubble.left")
                        .font(.subheadline).multilineTextAlignment(.leading).frame(minHeight: 44)
                }.accessibilityIdentifier("evidence.\(id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}
