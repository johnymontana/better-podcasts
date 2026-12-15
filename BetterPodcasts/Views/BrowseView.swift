import SwiftUI

struct BrowseView: View {
    private enum Route: Hashable { case catalog, mentions }

    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var topicID: String?
    @State private var settings = false
    @State private var localOnly = false

    var body: some View {
        GeometryReader { proxy in
            let wide = widthClass == .regular && proxy.size.width > 630
            let inset = max(20, (proxy.size.width - 870) / 2)
            let height: CGFloat = wide ? 338 : min(306, max(238, proxy.size.width * 0.68))
            let tile: CGFloat = wide ? 148 : min(140, max(110, proxy.size.width * 0.323))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CoastHeader(settings: $settings, height: height, inset: inset, wide: wide)
                    section("From Hacker News") {
                        NavigationLink(value: Route.catalog) {
                            HStack(spacing: 4) {
                                Text("See all")
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }
                        }.accessibilityLabel("See all shows")
                    }.padding(.horizontal, inset)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(app.catalog.featured.prefix(15)) { show in
                                ShowTile(show: show).frame(width: tile)
                            }
                        }.scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, inset, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                    .padding(.bottom, 14)
                    NavigationLink(value: Route.mentions) {
                        HStack {
                            Label("Episodes mentioned on HN", systemImage: "bubble.left.and.bubble.right.fill")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                        }
                        .font(.subheadline.bold()).foregroundStyle(Color.lagoon).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 48)
                        .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Episodes mentioned on HN")
                    .accessibilityIdentifier("Episodes mentioned on HN")
                    .padding(.horizontal, inset).padding(.bottom, 16)
                    VStack(alignment: .leading, spacing: 10) {
                        section("New episodes") {
                            TopicMenu(topicID: $topicID, subject: "episodes")
                        }
                        AvailabilityPicker(localOnly: $localOnly)
                        if let message = app.snapshotError {
                            Text(message).font(.subheadline)
                            Button("Try again") { Task { await app.prepareSnapshot() } }
                        }
                        if let snapshot = app.snapshot {
                            Text("Episode snapshot · \(snapshot.captured)")
                                .font(.caption).foregroundStyle(Color.mutedInk)
                        } else if app.preparingSnapshot {
                            ProgressView("Preparing episode listings…")
                        }
                        if app.snapshot != nil || !app.preparingSnapshot {
                            let verified = localOnly ? Set(app.verifiedEpisodes.map(\.id)) : nil
                            NewEpisodes(topicID: $topicID, localOnly: $localOnly, verified: verified)
                                .id(verified)
                                .id(topicID).id(app.snapshot?.id).id(app.feedRevision)
                        }
                    }.padding(.horizontal, inset)
                }.padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top)
        }
        .navigationDestination(for: Route.self) { route in
            switch route {
            case .catalog: CatalogGrid()
            case .mentions: EpisodeMentions().id(app.discussionVersion)
            }
        }
        .sheet(isPresented: $settings) { SettingsView() }
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func section(_ title: String, @ViewBuilder action: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout())
        return layout {
            Text(title).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            action().font(.subheadline.weight(.semibold)).frame(minHeight: 44).foregroundStyle(Color.lagoon)
        }.padding(.bottom, 6)
    }

}

private struct NewEpisodes: View {
    @Environment(AppModel.self) private var app
    @Binding var topicID: String?
    @Binding var localOnly: Bool
    let verified: Set<String>?
    @State private var episodes: [Episode] = []
    @State private var next: EpisodeRepository.Cursor?
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        LazyVStack(spacing: 12) {
            ForEach(episodes) { episode in
                EpisodeRow(episode: episode)
                Divider()
            }
            if loading {
                ProgressView().task { await load() }
            } else if failed {
                Text("Couldn’t read the local episode list.")
                Button("Try again") { loading = true }
            } else if next != nil {
                Button("More episodes") { loading = true }.frame(minHeight: 44)
            } else if episodes.isEmpty {
                ContentUnavailableView {
                    Label(localOnly ? "No matching downloads" : topicID == nil ? "No cached episodes" : "No episodes match", systemImage: "tray")
                } description: {
                    if !localOnly && topicID == nil { Text("Open a show to check its publisher’s feed.") }
                } actions: {
                    if localOnly || topicID != nil { Button("Show all episodes") { topicID = nil; localOnly = false } }
                }
            }
        }
    }

    private func load() async {
        guard let repository = app.episodes else { return }
        do {
            let page = try await repository.discover(topicID: topicID, verified: verified, after: next)
            guard !Task.isCancelled else { return }
            episodes += page.episodes
            next = page.next
            failed = false
        } catch is EpisodeRepository.ExpiredCursor {
            guard !Task.isCancelled else { return }
            next = nil
            episodes = []
            await load()
            return
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}

extension Array where Element == Podcast {
    var featured: [Podcast] {
        // Rotate between topics in the initial rows, then follow the discussion.
        let picks = ["Acquired", "Hard Fork", "Radiolab", "Darknet Diaries", "The Rest Is History",
                     "Search Engine", "Planet Money", "The Vergecast", "Philosophize This!",
                     "Dwarkesh Podcast", "Strong Songs", "Fall of Civilizations", "Hacked", "Odd Lots", "Cheeky Pint"]
        return sorted { a, b in
            let first = picks.firstIndex(of: a.title) ?? picks.count
            let second = picks.firstIndex(of: b.title) ?? picks.count
            if first == second { return a.commentID < b.commentID }
            return first < second
        }
    }
}

private struct TopicMenu: View {
    @Environment(AppModel.self) private var app
    @Binding var topicID: String?
    let subject: String

    private var selection: String {
        guard let topicID else { return "All topics" }
        if let topic = app.selectableTopics.first(where: { $0.id == topicID }) { return topic.label }
        let old = TopicTaxonomy.reviewed.topics.first { $0.id == topicID }
        return "\(old?.label ?? topicID) (unavailable)"
    }

    var body: some View {
        Menu {
            Picker("Topic", selection: $topicID) {
                Text("All topics").tag(String?.none)
                ForEach(app.selectableTopics) { topic in
                    Text(topic.label).tag(Optional(topic.id))
                }
                if let topicID, !app.selectableTopics.contains(where: { $0.id == topicID }) {
                    Text(selection).tag(Optional(topicID)).disabled(true)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(selection)
                Image(systemName: "chevron.down").font(.caption.bold())
            }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
        }.accessibilityLabel("Filter \(subject), \(selection)")
    }
}

private struct CatalogGrid: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var alphabetical = false
    @State private var listMode = false
    @State private var topicID: String?

    private var filtered: [Podcast] {
        let result = app.catalog.filter {
            let topic = app.topic(for: $0)
            return (topicID == nil || topicID == topic?.id) &&
                (query.isEmpty || $0.title.localizedStandardContains(query) ||
                 $0.author.localizedStandardContains(query) ||
                 topic?.terms.contains(where: { $0.localizedStandardContains(query) }) == true)
        }
        return alphabetical ? result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                            : result.featured
    }

    var body: some View {
        ScrollView {
            let shows = filtered
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("\(shows.count) shows").font(.beach(.title2))
                    Spacer()
                    TopicMenu(topicID: $topicID, subject: "shows")
                }
                if shows.isEmpty {
                    ContentUnavailableView {
                        Label("No matching shows", systemImage: "magnifyingglass")
                    } actions: {
                        Button("Show all shows") { query = ""; topicID = nil }
                    }
                } else if listMode || typeSize.isAccessibilitySize {
                    LazyVStack(spacing: 15) {
                        ForEach(shows) { ShowLink(show: $0) }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 137), spacing: 14, alignment: .top)], spacing: 22) {
                        ForEach(shows) { ShowTile(show: $0) }
                    }
                }
            }.padding(20).frame(maxWidth: 920).frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.ink).background(Color.sand)
        .navigationTitle("From Hacker News").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Shows, creators and topics")
        .toolbar {
            Menu {
                Picker("Sort by", selection: $alphabetical) {
                    Text("Featured").tag(false)
                    Text("Title").tag(true)
                }
                Picker("Layout", selection: $listMode) {
                    Label("Grid", systemImage: "square.grid.2x2").tag(false)
                    Label("List", systemImage: "list.bullet").tag(true)
                }
                Divider()
                Link("View Ask HN discussion", destination: Podcast.discussionURL(DiscussionRepository.story))
            } label: {
                Image(systemName: "slider.horizontal.3")
            }.accessibilityLabel("Sort and layout")
        }
    }
}

struct ShowTile: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let show: Podcast

    var body: some View {
        NavigationLink(value: DetailRoute(show)) {
            VStack(alignment: .leading, spacing: 2) {
                Cover(show: show).padding(.bottom, 7)
                Text(show.title).font(.subheadline.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                if let topic = app.topic(for: show) {
                    Text(topic.label).font(.caption).foregroundStyle(Color.mutedInk)
                }
                if app.library.following.contains(show.id) {
                    Label("Following", systemImage: "checkmark").font(.caption.bold()).foregroundStyle(Color.lagoon)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("show." + show.id)
        .contextMenu {
            FollowButton(show: show)
            Button { app.playLatest(show) } label: {
                Label(app.fetchingLatest == show.id ? "Cancel" : "Play latest", systemImage: "play.fill")
            }
        }
    }
}

private struct SettingsView: View {
    @State private var summaryMessage: String?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                OfflineModeSection()
                Section {
                    AnswerPreference().padding(.vertical, 6)
                    Button("Clear summaries") {
                        Task {
                            let cleared = await app.answers.clearSummaries()
                            let message = cleared ? "Summaries cleared." : "Couldn’t clear summaries. Unlock the device and try again."
                            summaryMessage = message
                            AccessibilityNotification.Announcement(message).post()
                        }
                    }
                    if let summaryMessage {
                        Text(summaryMessage).font(.subheadline).foregroundStyle(Color.mutedInk)
                    }
                }.listRowBackground(Color.foam)
                Section("About") {
                    Text("Better Podcasts").font(.beach(.title2))
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        LabeledContent("Version", value: version)
                    }
                }
                Section("Catalog") {
                    Text("\(app.catalog.count) shows")
                    Text("The catalog comes from Ask HN. Open a show for saved listings and publisher updates.")
                        .foregroundStyle(Color.mutedInk)
                }
            }
            .scrollContentBackground(.hidden).background(Color.sand)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ShowLink: View {
    let show: Podcast
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationLink(value: DetailRoute(show)) {
            HStack(spacing: 14) {
                Cover(show: show, radius: 10).frame(width: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(show.title).font(.headline)
                    Text(show.author).font(.subheadline).foregroundStyle(Color.mutedInk).lineLimit(2)
                    if app.library.following.contains(show.id) {
                        Label("Following", systemImage: "checkmark").font(.caption.bold()).foregroundStyle(Color.lagoon)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("show." + show.id)
            .contextMenu { FollowButton(show: show) }
    }
}
