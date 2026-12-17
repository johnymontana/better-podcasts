import SwiftUI

enum BrowseRoute: Hashable {
    case catalog, mentions
    case evidence(seed: String, other: String)
}

// Share the loaded pages with both projections of Discover. A filter or
// publication change invalidates the cursor and its reading position together.
@MainActor @Observable
final class DiscoverSession {
    struct Query: Hashable {
        let topicID: String?
        let verified: Set<String>?
        let version: LibraryStore.Revision?
    }

    var topicID: String?
    var localOnly = false
    var position: String?
    var loaded: Query?
    var episodes: [Episode] = []
    var next: EpisodeRepository.Cursor?
}

struct BrowseView: View {
    @Environment(AppModel.self) private var app
    @Environment(ListeningNavigation.self) private var navigation

    var body: some View {
        @Bindable var session = navigation.discover
        let query = DiscoverSession.Query(topicID: session.topicID,
                                          verified: session.localOnly ? app.downloads.verifiedEpisodeIDs : nil,
                                          version: app.listingVersion)
        GeometryReader { proxy in
            let inset = max(20, (proxy.size.width - 760) / 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        PostcardTitle(title: "Discover").lineLimit(1).minimumScaleFactor(0.7)
                        Spacer()
                        Button { navigation.settings = true } label: { CircleIcon(name: "gearshape") }
                            .accessibilityLabel("Settings")
                    }
                    .padding(.horizontal, inset).padding(.top, 16)
                    Horizon().padding(.horizontal, inset).padding(.top, 8).padding(.bottom, 20)
                    if let seed = app.featuredCatalog.first {
                        RecommendationResults(seed: seed.id, quiet: true) { rows in
                            if let first = rows.first, let other = app.shows[first.id] {
                                ConnectedShows(show: seed, other: other, count: first.supporters.count)
                                    .padding(.horizontal, inset).padding(.bottom, 20)
                            }
                        }
                    }
                    ShowShelf(origin: .discover, inset: inset, width: proxy.size.width)
                    DestinationLink(value: BrowseRoute.mentions) {
                        HStack {
                            Label("Episodes mentioned on HN", systemImage: "bubble.left.and.bubble.right.fill")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                        }
                        .font(.beach(.subheadline)).foregroundStyle(Color.lagoon).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 48)
                        .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Episodes mentioned on HN")
                    .accessibilityIdentifier("Episodes mentioned on HN")
                    .padding(.horizontal, inset).padding(.bottom, 16)
                    VStack(alignment: .leading, spacing: 10) {
                        ShelfHeading(title: "New episodes") {
                            TopicMenu(topicID: $session.topicID, subject: "episodes")
                        }
                        AvailabilityPicker(localOnly: $session.localOnly)
                        if let message = app.snapshotError {
                            Text(message).font(.reading(.subheadline))
                            Button("Try again") { Task { await app.prepareSnapshot() } }
                        }
                        if let snapshot = app.snapshot {
                            Text("Episode snapshot · \(snapshot.captured)")
                                .font(.reading(.caption)).foregroundStyle(Color.mutedInk)
                        } else if app.preparingSnapshot {
                            ProgressView("Preparing episode listings…")
                        }
                        if app.snapshot != nil || !app.preparingSnapshot {
                            NewEpisodes(session: session, query: query).id(query)
                        }
                    }.padding(.horizontal, inset)
                }.padding(.bottom, 32)
            }
            .scrollPosition(id: Binding(
                get: { session.loaded == query ? session.position : nil },
                set: { if let id = $0, session.loaded == query { session.position = id } }
            ), anchor: .top)
            .accessibilityIdentifier("discover.scroll")
        }
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
        .onChange(of: session.localOnly, initial: true) { _, localOnly in
            if localOnly { app.downloads.refreshVerifiedCount() }
        }
    }
}

private struct ConnectedShows: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let show: Podcast
    let other: Podcast
    let count: Int

    var body: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        VStack(alignment: .leading, spacing: 16) {
            Text("Recommended together")
                .font(.beach(.title2)).minimumScaleFactor(0.65).lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            layout {
                cover(show)
                if !stacked {
                    HStack(spacing: 0) {
                        Circle().fill(PostcardColor.lightBaltic.color).frame(width: 9)
                        Rectangle().fill(Color.lagoon).frame(height: 2)
                        Circle().fill(PostcardColor.lightForest.color).frame(width: 9)
                    }
                    .frame(width: 44, height: 105).accessibilityHidden(true).allowsHitTesting(false)
                }
                cover(other)
            }
            Text(SupporterEvidence.reason(count))
                .font(.reading(typeSize.isAccessibilitySize ? .footnote : .body))
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            DestinationLink(value: BrowseRoute.evidence(seed: show.id, other: other.id)) {
                Group {
                    if typeSize.isAccessibilitySize {
                        Text("See who recommended both")
                            .font(.beach(.footnote)).lineLimit(3).minimumScaleFactor(0.8)
                    } else {
                        Label("See who recommended both", systemImage: "person.2")
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonBorderShape(typeSize.isAccessibilitySize ? .roundedRectangle(radius: 18) : .capsule)
            .primaryAction()
            .accessibilityLabel("See who recommended both")
        }
        .padding(16)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 22))
        .environment(\.cachedArtworkOnly, true)
    }

    private func cover(_ podcast: Podcast) -> some View {
        DestinationLink(value: DetailRoute(ShowSession(podcast))) {
            VStack(spacing: 8) {
                Cover(show: podcast).frame(width: 105)
                Text(podcast.title).font(.beach(.subheadline)).multilineTextAlignment(.center)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(podcast.title)
        .accessibilityIdentifier("pair." + podcast.id)
    }
}

struct ShowShelf: View {
    @Environment(ListeningNavigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var accessibleTileWidth: CGFloat = 150
    let origin: Destination
    let inset: CGFloat
    let width: CGFloat

    var body: some View {
        @Bindable var navigation = navigation
        let tile = typeSize.isAccessibilitySize
            ? min(accessibleTileWidth, max(0, width - 2 * inset))
            : min(148, max(110, width * 0.323))
        ShelfHeading(title: "From Hacker News") {
            Button {
                navigation.selection = .discover
                navigation.push(BrowseRoute.catalog)
            } label: {
                HStack(spacing: 4) {
                    Text("See all")
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("See all shows")
        }.padding(.horizontal, inset)
        FeaturedShelf(tile: tile, inset: inset)
            .scrollPosition(id: $navigation.shelves[origin], anchor: .leading)
            .padding(.bottom, 14)
    }
}

private struct ShelfHeading<Action: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout())
        return layout {
            Text(title).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            action().font(.beach(.subheadline)).frame(minHeight: 44).foregroundStyle(Color.lagoon)
        }.padding(.bottom, 6)
    }

}

struct FeaturedShelf: View {
    @Environment(AppModel.self) private var app
    let tile: CGFloat
    let inset: CGFloat

    var body: some View {
        ScrollView(.horizontal) {
            // Size the shelf to its tallest title, including offscreen shows at large text sizes.
            HStack(alignment: .top, spacing: 14) {
                ForEach(app.featuredCatalog.prefix(15)) { show in
                    ShowTile(show: show, cover: ShelfCover(show: show)).frame(width: tile)
                }
            }.scrollTargetLayout()
        }
        .contentMargins(.horizontal, inset, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
    }
}

private struct ShelfCover: View {
    let show: Podcast
    @State private var revealed = false

    var body: some View {
        if revealed {
            Cover(show: show)
        } else {
            // Reserve the cover's exact space until it first enters the shelf's viewport.
            Color.clear.aspectRatio(1, contentMode: .fit)
                .onGeometryChange(for: Bool.self) { proxy in
                    guard let viewport = proxy.bounds(of: .scrollView(axis: .horizontal)) else { return false }
                    return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
                } action: { visible in
                    if visible { revealed = true }
                }
        }
    }
}

private struct NewEpisodes: View {
    @Environment(AppModel.self) private var app
    let session: DiscoverSession
    let query: DiscoverSession.Query
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        let current = session.loaded == query
        LazyVStack(spacing: 12) {
            ForEach(current ? session.episodes : []) { episode in
                EpisodeRow(episode: episode).id(episode.id)
                Divider()
            }
            if loading || (!current && !failed) {
                ProgressView().task { await load() }
            } else if failed {
                Text("Couldn’t read the local episode list.")
                Button("Try again") { loading = true }
            } else if session.next != nil {
                Button("More episodes") { loading = true }.frame(minHeight: 44)
            } else if session.episodes.isEmpty {
                ContentUnavailableView {
                    Label(session.localOnly ? "No matching downloads" : session.topicID == nil ? "No cached episodes" : "No episodes match", systemImage: "tray")
                } description: {
                    if !session.localOnly && session.topicID == nil { Text("Open a show to check its publisher’s feed.") }
                } actions: {
                    if session.localOnly || session.topicID != nil {
                        Button("Show all episodes") { session.topicID = nil; session.localOnly = false }
                    }
                }
            }
        }
        .scrollTargetLayout()
    }

    private func load() async {
        let cursor = session.loaded == query ? session.next : nil
        do {
            let page = try await app.readListings {
                try await $0.discover(topicID: query.topicID, verified: query.verified, after: cursor)
            }
            if cursor == nil {
                session.position = nil
                session.episodes = page.episodes
            } else {
                guard session.loaded == query, session.next == cursor else { return }
                session.episodes += page.episodes
            }
            session.loaded = query
            session.next = page.next
            failed = false
        } catch is EpisodeRepository.ExpiredCursor {
            guard !Task.isCancelled else { return }
            session.loaded = nil
            await load()
            return
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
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
            }.font(.beach(.subheadline)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
        }.accessibilityLabel("Filter \(subject), \(selection)")
    }
}

extension Podcast {
    func matchesTitleOrCreator(_ term: String) -> Bool {
        term.isEmpty || title.localizedStandardContains(term) || author.localizedStandardContains(term)
    }
}

struct ShowPicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State var selectedID: String?
    let allowsNone: Bool
    let onSelect: (String?) -> Void

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let followed = term.isEmpty ? app.catalog.filter { app.library.following.contains($0.id) } : []
        let others = app.catalog.filter {
            $0.matchesTitleOrCreator(term) && (!term.isEmpty || !app.library.following.contains($0.id))
        }
        NavigationStack {
            VStack(spacing: 0) {
                SearchField(text: $query, prompt: "Title or creator").padding(.horizontal, 16)
                List {
                    if allowsNone { row(nil) }
                    if !followed.isEmpty {
                        Section("Following") { ForEach(followed) { row($0) } }
                    }
                    if !others.isEmpty {
                        Section(followed.isEmpty ? "Shows" : "Other shows") {
                            ForEach(others) { row($0) }
                        }
                    } else if followed.isEmpty {
                        ContentUnavailableView.search(text: term)
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Color.sand.ignoresSafeArea())
            .navigationTitle(allowsNone ? "Seed show" : "Shows").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSelect(selectedID)
                        dismiss()
                    }.disabled(!allowsNone && selectedID == nil)
                }
            }
        }
        .tint(Color.lagoon)
    }

    private func row(_ show: Podcast?) -> some View {
        let selected = selectedID == show?.id
        let title = show?.title ?? "None"
        return Button { selectedID = show?.id } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.beach(.headline)).foregroundStyle(Color.ink)
                    if let show { Text(show.author).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk) }
                }
                .multilineTextAlignment(.leading)
                Spacer()
                if selected { Image(systemName: "checkmark").bold().foregroundStyle(Color.lagoon) }
            }
            .frame(minHeight: 44)
        }
        .listRowBackground(selected ? Color.seaGlass : Color.foam)
        .accessibilityLabel(title)
        .accessibilityValue(show?.author ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor @Observable
final class CatalogSession {
    var query = ""
    var alphabetical = false
    var listMode = false
    var topicID: String?
    var position: String?
}

struct CatalogGrid: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(ListeningNavigation.self) private var navigation
    private var session: CatalogSession { navigation.catalog }

    private var filtered: [Podcast] {
        let result = (session.alphabetical ? app.catalog : app.featuredCatalog).filter {
            let topic = app.topic(for: $0)
            return (session.topicID == nil || session.topicID == topic?.id) &&
                ($0.matchesTitleOrCreator(session.query) ||
                 topic?.terms.contains(where: { $0.localizedStandardContains(session.query) }) == true)
        }
        return session.alphabetical ? result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                            : result
    }

    var body: some View {
        @Bindable var session = session
        ScrollView {
            let shows = filtered
            VStack(alignment: .leading, spacing: 20) {
                ShelfHeading(title: "\(shows.count) shows") {
                    TopicMenu(topicID: $session.topicID, subject: "shows")
                }
                if shows.isEmpty {
                    ContentUnavailableView {
                        Label("No matching shows", systemImage: "magnifyingglass")
                    } actions: {
                        Button("Show all shows") { session.query = ""; session.topicID = nil }
                    }
                } else if session.listMode || typeSize.isAccessibilitySize {
                    LazyVStack(spacing: 15) {
                        ForEach(shows) { ShowLink(show: $0).id($0.id) }
                    }.scrollTargetLayout()
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 137), spacing: 14, alignment: .top)], spacing: 22) {
                        ForEach(shows) { show in
                            ShowTile(show: show, cover: Cover(show: show)).id(show.id)
                        }
                    }.scrollTargetLayout()
                }
            }.padding(20).frame(maxWidth: 920).frame(maxWidth: .infinity)
        }
        .scrollPosition(id: $session.position, anchor: .top)
        .foregroundStyle(Color.ink).background(Color.sand)
        .navigationTitle("From Hacker News").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $session.query, prompt: "Shows, creators and topics")
        .toolbar {
            Menu {
                Picker("Sort by", selection: $session.alphabetical) {
                    Text("Featured").tag(false)
                    Text("Title").tag(true)
                }
                Picker("Layout", selection: $session.listMode) {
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

private struct ShowTile<Artwork: View>: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    let cover: Artwork

    var body: some View {
        DestinationLink(value: DetailRoute(ShowSession(show))) {
            VStack(alignment: .leading, spacing: 2) {
                cover.padding(.bottom, 7)
                Text(show.title).font(.beach(.subheadline))
                if let topic = app.topic(for: show) {
                    Text(topic.label).font(.reading(.caption)).foregroundStyle(Color.mutedInk)
                }
                if app.library.following.contains(show.id) {
                    Label("Following", systemImage: "checkmark").font(.beach(.caption)).foregroundStyle(Color.lagoon)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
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

struct SettingsView: View {
    @State private var summaryMessage: String?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { AppearancePicker() }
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
                    .foregroundStyle(Color.lagoon)
                    if let summaryMessage {
                        Text(summaryMessage).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                    }
                }.listRowBackground(Color.foam)
                Section("About") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Related Podcasts").font(.beach(.title2))
                        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                            Text("Version \(version)").foregroundStyle(Color.mutedInk)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Powered by Relate").font(.beach(.headline))
                        Text("Relate connects shows, episodes and recommendations on this device.")
                    }
                }
                Section("Catalog") {
                    Text("\(app.catalog.count) shows")
                    Text("The catalog comes from Ask HN. Open a show for saved listings and publisher updates.")
                        .foregroundStyle(Color.mutedInk)
                }
            }
            .font(.reading()).foregroundStyle(Color.ink)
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
        DestinationLink(value: DetailRoute(ShowSession(show))) {
            HStack(spacing: 14) {
                Cover(show: show, radius: 10).frame(width: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(show.title).font(.beach(.headline))
                    Text(show.author).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk).lineLimit(2)
                    if app.library.following.contains(show.id) {
                        Label("Following", systemImage: "checkmark").font(.beach(.caption)).foregroundStyle(Color.lagoon)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("show." + show.id)
            .contextMenu { FollowButton(show: show) }
    }
}
