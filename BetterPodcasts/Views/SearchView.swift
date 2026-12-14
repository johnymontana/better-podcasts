import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var topicID: String?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostcardTitle(title: "Search")
                SearchField(text: $query, prompt: "Shows, episodes, comments")
                topics
                if term.isEmpty {
                    Text("Find a show, creator or phrase in cached episodes, notes and approved discussion excerpts.")
                        .font(.subheadline).foregroundStyle(Color.mutedInk)
                }
                SearchResults(term: term, topicID: $topicID)
                    .id(term).id(topicID).id(app.snapshot?.id).id(app.feedRevision)
                    .id(app.discussionRevision).id(app.search != nil)
            }
            .padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var topics: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                chip(nil, "All topics")
                ForEach(app.selectableTopics) { chip($0.id, $0.label) }
                if let topicID, !app.selectableTopics.contains(where: { $0.id == topicID }) {
                    chip(topicID, "Topic unavailable")
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ id: String?, _ label: String) -> some View {
        let selected = topicID == id
        return Button { topicID = selected ? nil : id } label: {
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                Text(label)
            }
            .font(.subheadline.bold()).padding(.horizontal, 15).frame(minHeight: 44)
            .foregroundStyle(selected ? .white : Color.ink)
            .background(selected ? Color.action : Color.seaGlass, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("topic." + (id ?? "all"))
    }
}

private struct SearchResults: View {
    @Environment(AppModel.self) private var app
    let term: String
    @Binding var topicID: String?
    @State private var page = SearchRepository.Page()
    @State private var loading = true
    @State private var failed = false

    private var shows: [Podcast] {
        if !term.isEmpty, app.search != nil, page.next != nil || !(loading || failed) { return page.shows }
        // The small catalog is available even during first-run indexing.
        return app.catalog.filter {
            (topicID == nil || app.topic(for: $0)?.id == topicID)
                && (term.isEmpty || $0.title.localizedStandardContains(term) || $0.author.localizedStandardContains(term))
        }
    }

    var body: some View {
        let matches = shows
        LazyVStack(alignment: .leading, spacing: 16) {
            if !matches.isEmpty {
                heading("Shows")
                ForEach(matches) { show in
                    ShowLink(show: show)
                    if show.title.localizedStandardCompare(term) == .orderedSame, app.discussion != nil {
                        DiscussionSource(show: show)
                    }
                }
            }
            if !page.episodes.isEmpty {
                heading("Episodes")
                ForEach(page.episodes) { hit in episode(hit) }
            }
            if !page.comments.isEmpty, app.discussion != nil {
                heading("Discussion matches")
                ForEach(page.comments) { hit in
                    NavigationLink(value: DiscussionRoute(id: hit.post)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(app.shows[hit.showID]?.title ?? "Hacker News", systemImage: "text.bubble")
                                .font(.headline).foregroundStyle(Color.lagoon)
                            Text(hit.snippet).font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 17))
                    }
                    .multilineTextAlignment(.leading).buttonStyle(.plain)
                    .accessibilityIdentifier("comment." + hit.id)
                }
            }
            if app.searchFailed || failed {
                Button("Full search unavailable. Try again") {
                    if app.searchFailed { Task { await app.prepareSearch() } }
                    else { failed = false; loading = true }
                }
            } else if !term.isEmpty && (loading || app.search == nil) {
                ProgressView(app.search == nil ? "Preparing search…" : "Searching…")
            } else if page.next != nil {
                Button("More results") { loading = true }.frame(minHeight: 44)
            } else if matches.isEmpty && page.episodes.isEmpty && page.comments.isEmpty {
                ContentUnavailableView {
                    Label("No matches", systemImage: "magnifyingglass")
                } description: {
                    Text("Try a show name or a shorter phrase.")
                } actions: {
                    if topicID != nil { Button("Clear topic") { topicID = nil } }
                }
            }
        }
        .task(id: loading) {
            guard loading, !term.isEmpty, let repository = app.search else { return }
            do {
                if page.next == nil { try await Task.sleep(for: .milliseconds(160)) }
                let result = try await repository.search(term, topicID: topicID, after: page.next)
                try Task.checkCancellation()
                page.shows += result.shows
                page.episodes += result.episodes
                page.comments += result.comments
                page.next = result.next
                loading = false
            } catch is EpisodeRepository.ExpiredCursor {
                page = SearchRepository.Page()
                failed = true
                loading = false
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                loading = false
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
    }

    private func episode(_ hit: SearchRepository.EpisodeHit) -> some View {
        let item = hit.episode
        let local = app.downloads.localURL(for: item) != nil
        return NavigationLink(value: DetailRoute(item)) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.headline)
                    if let show = app.shows[item.showID] { Text(show.title).font(.subheadline).foregroundStyle(Color.mutedInk) }
                    if let snippet = hit.snippet { Text(snippet).font(.subheadline) }
                    Label(local ? "Audio on this device" : "Listing only", systemImage: local ? "checkmark.circle" : "doc.text")
                        .font(.footnote.weight(.medium)).foregroundStyle(local ? Color.lagoon : Color.mutedInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }.contentShape(Rectangle())
        }
        .multilineTextAlignment(.leading).buttonStyle(.plain)
        .accessibilityIdentifier("episode." + hit.id)
    }
}
