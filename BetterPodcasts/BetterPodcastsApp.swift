import SwiftUI

@main
struct RelatedPodcastsApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var app = DownloadAppDelegate.model
    @Environment(\.openURL) private var systemOpenURL

    private var openURL: OpenURLAction {
        #if DEBUG
        if let fixtures = AppServices.current.fixtures { return fixtures.openURL }
        #endif
        return systemOpenURL
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(PostcardStyle())
                .environment(app)
                .defaultAppStorage(AppServices.current.preferences)
                .environment(\.openURL, app.authorizedLinks(using: openURL))
                .task { await app.load() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        app.answers.refresh()
                        app.downloads.refreshVerifiedCount()
                    }
                    if phase == .background {
                        app.answers.cancel()
                        app.cancelSpeech()
                        Task { await app.checkpoint() }
                    }
                }
        }
    }
}

extension AppModel {
    func authorizedLinks(using openURL: OpenURLAction) -> OpenURLAction {
        OpenURLAction { url in
            guard self.policy.allowsNetwork else {
                self.error = "Turn off Offline mode to open this website. You can still read the saved discussion."
                return .discarded
            }
            openURL(url)
            return .handled
        }
    }
}

enum Destination: String, CaseIterable, Identifiable {
    case home = "Home", discover = "Discover", library = "Library", search = "Search"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .home: "house"
        case .discover: "safari"
        case .library: "books.vertical"
        case .search: "magnifyingglass"
        }
    }
}

@MainActor @Observable
final class ListeningNavigation {
    var selection = Destination.home
    private var paths: [Destination: NavigationPath] = [:]
    var settings = false
    var mix: MixDraft?
    var filters: SearchSession?
    let search = SearchSession()
    let catalog = CatalogSession()
    let discover = DiscoverSession()
    var shelves: [Destination: String] = [:]

    struct MixDraft: Identifiable {
        let id = UUID()
        var minutes = 90
        var query = SearchRepository.Query(unfinished: true)
    }

    subscript(path tab: Destination) -> NavigationPath {
        get { paths[tab] ?? NavigationPath() }
        set { paths[tab] = newValue }
    }

    func push<Value: Hashable>(_ value: Value) {
        var path = self[path: selection]
        if !path.isEmpty {
            var replacement = path
            replacement.removeLast()
            replacement.append(value)
            if replacement == path { return }
        }
        path.append(value)
        self[path: selection] = path
    }
}

extension EnvironmentValues {
    @Entry var detailSelection: Binding<NavigationPath>?
    @Entry var activeDestination = true
}

// A new selection in the middle column replaces the detail stack. Inside
// a detail, a sheet or a compact tab, keep the native push and Back behavior.
struct DestinationLink<Value: Hashable, Label: View>: View {
    @Environment(\.detailSelection) private var selection
    let value: Value
    @ViewBuilder let label: Label

    var body: some View {
        if let selection {
            Button {
                var path = NavigationPath()
                path.append(value)
                selection.wrappedValue = path
            } label: { label }
        } else {
            NavigationLink(value: value) { label }
        }
    }
}

struct RootView: View {
    @State private var navigation = ListeningNavigation()
    @State private var columns = NavigationSplitViewVisibility.all
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var foreground: Bool {
        !app.showingPlayer && !navigation.settings && navigation.mix == nil && navigation.filters == nil &&
            app.error == nil && app.missingDownload == nil && app.playbackError == nil && !app.saveFailed
    }

    var body: some View {
        @Bindable var app = app
        if let failure = app.startupError {
            LibraryUnavailable(category: failure.category, repeated: failure.repeated)
        } else if app.catalog.isEmpty {
            let opening = String(localized: "Opening library…")
            ProgressView(opening)
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.sand.ignoresSafeArea())
                .onAppear { AccessibilityNotification.Announcement(opening).post() }
        } else {
            GeometryReader { proxy in
                if widthClass == .regular && proxy.size.width >= 760 {
                    split(navigation.selection)
                        .onChange(of: proxy.size.width >= 1050 && !typeSize.isAccessibilitySize, initial: true) { _, wide in
                            columns = wide ? .all : .doubleColumn
                        }
                        .safeAreaInset(edge: .bottom, spacing: 0) { insetPlayer }
                } else {
                    TabView(selection: $navigation.selection) {
                        ForEach(Destination.allCases) { tab in
                            NavigationStack(path: $navigation[path: tab]) {
                                root(tab).toolbar(.hidden, for: .navigationBar)
                                    .catalogDestinations(app)
                            }
                            .safeAreaInset(edge: .bottom, spacing: 0) {
                                if #unavailable(iOS 26), navigation.selection == tab { insetPlayer }
                            }
                            .environment(\.activeDestination, navigation.selection == tab)
                            .tabItem { Label(tab.rawValue, systemImage: tab.symbol) }
                            .tag(tab)
                        }
                    }
                    .modifier(PlayerAccessory(player: miniPlayer))
                }
            }
            .modifier(LibraryPresenter())
            .environment(\.showsArchie, foreground)
            .sheet(isPresented: $app.showingPlayer) { PlayerView().modifier(LibraryPresenter()).errorAlert(app) }
            .sheet(isPresented: $navigation.settings) { SettingsView() }
            .sheet(item: $navigation.mix) {
                MixView(minutes: $0.minutes, query: $0.query).modifier(LibraryPresenter())
            }
            .sheet(item: $navigation.filters) { session in
                @Bindable var session = session
                EpisodeFilters(query: $session.query)
            }
            .errorAlert(app)
            .environment(navigation)
        }
    }

    private var miniPlayer: MiniPlayer? {
        guard let episode = app.player.episode, let show = app.shows[episode.showID] else { return nil }
        return MiniPlayer(episode: episode, show: show)
    }

    @ViewBuilder private var insetPlayer: some View {
        if let miniPlayer {
            miniPlayer.frame(maxWidth: .infinity).padding(.vertical, 6).background(.regularMaterial)
        }
    }

    private func split(_ tab: Destination) -> some View {
        NavigationSplitView(columnVisibility: $columns) {
            List {
                ForEach(Destination.allCases) { item in
                    Button { navigation.selection = item } label: {
                        Label(item.rawValue, systemImage: item.symbol).frame(minHeight: 44)
                    }
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                    .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(tab == item ? Color.foam : Color.clear))
                }
                Section("Shortcuts") {
                    Button("Offline", systemImage: "arrow.down.circle") { navigation.push(LibraryRoute.offline) }
                        .frame(minHeight: 44).accessibilityIdentifier("sidebar.offline")
                    Button("Up Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        navigation.push(LibraryRoute.playlist(app.library.queue.id))
                    }
                    .frame(minHeight: 44).accessibilityIdentifier("sidebar.queue")
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: typeSize.isAccessibilitySize ? 360 : 235, max: 380)
        } content: {
            root(tab)
                .id(tab)
                .environment(\.detailSelection, $navigation[path: tab])
                .navigationSplitViewColumnWidth(min: 330, ideal: 406, max: 520)
        } detail: {
            NavigationStack(path: $navigation[path: tab]) {
                ContentUnavailableView("Choose an item in \(tab.rawValue)", systemImage: tab.symbol)
                    .background(Color.sand.ignoresSafeArea())
                    .catalogDestinations(app)
            }
            .id(tab)
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func root(_ tab: Destination) -> some View {
        Group {
            switch tab {
            case .home: HomeView()
            case .discover: BrowseView()
            case .library: LibraryView()
            case .search: SearchView(session: navigation.search)
            }
        }
        .padding(.top, tab == .home ? 0 : 4)
        .background(Color.sand.ignoresSafeArea())
        .transformEnvironment(\.showsArchie) { $0 = $0 && navigation[path: tab].isEmpty }
    }
}

// A publisher can change every field of a listing without changing its destination.
// Carry the value for a freshly checked feed whose rows are not yet persisted.
struct DetailRoute<Item: Identifiable>: Hashable {
    let item: Item

    init(_ item: Item) { self.item = item }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.item.id == rhs.item.id }
    func hash(into hasher: inout Hasher) { hasher.combine(item.id) }
}

extension View {
    func catalogDestinations(_ app: AppModel) -> some View {
        navigationDestination(for: LibraryRoute.self) { route in
            switch route {
            case .offline: DownloadsView()
            case .saved: CollectionView(saved: true)
            case .history: CollectionView(saved: false)
            case .guests: GuestsView()
            case .playlists: PlaylistsView()
            case .playlist(let entry): PlaylistView(id: entry.item.id, editor: entry.item).environment(\.cachedArtworkOnly, true)
            }
        }
        .navigationDestination(for: OfflineEpisode.self) { route in
            EpisodeView(id: route.id).id(app.listingVersion).environment(\.cachedArtworkOnly, true)
        }
        .navigationDestination(for: BrowseRoute.self) { route in
            switch route {
            case .catalog: CatalogGrid()
            case .mentions: EpisodeMentions().id(app.discussionVersion)
            case .evidence(let seed, let other): RecommendationEvidence(seed: seed, other: other)
            }
        }
        .navigationDestination(for: DetailRoute<ShowSession>.self) { route in
            ShowView(show: app.shows[route.item.id] ?? route.item.show, session: route.item)
        }
        .navigationDestination(for: DetailRoute<Episode>.self) { route in
            EpisodeView(id: route.item.id).id(app.listingVersion)
        }
        .navigationDestination(for: SourceRoute.self) { route in
            SourceReader(source: route.source, query: route.query)
                .id(app.discussionRevision).id(app.feedRevision).id(app.transcriptRevision).id(app.snapshot?.id)
                .environment(\.cachedArtworkOnly, true)
        }
        .navigationDestination(for: TranscriptRoute.self) { route in
            TranscriptReader(episode: route.episode, match: route.match)
        }
        .navigationDestination(for: DetailRoute<SearchSession>.self) { route in
            SearchView(session: route.item)
        }
        .navigationDestination(for: GuestRoute.self) { route in
            GuestsView(person: route.id, topicID: route.topicID)
        }
        .navigationDestination(for: DiscussionRoute.self) { route in
            DiscussionView(id: route.id).id(app.discussionVersion)
        }
    }

    func errorAlert(_ app: AppModel) -> some View {
        alert(app.playbackError == nil ? "Not downloaded" : "Playback stopped", isPresented: Binding(
            get: { app.missingDownload != nil || app.playbackError != nil }, set: { _ in }),
              presenting: app.missingDownload ?? app.failedStart?.episode) { episode in
            if app.failedStart != nil {
                Button("Retry") { app.retryPlayback() }
                if app.canSkipFailure {
                    Button("Skip") { app.skipFailedPlayback() }
                }
            }
            if app.missingDownload != nil {
                Button("Turn off and download") { app.confirmDownload(episode) }
                    .disabled(app.policy.state != .offline)
            }
            Button(app.missingDownload == nil ? "Cancel" : "Stay offline", role: .cancel) {
                app.dismissPlaybackFailure()
            }
        } message: { episode in
            if let error = app.playbackError {
                Text("“\(episode.title)” couldn’t play. Your place is saved. \(error)")
            } else {
                Text("Turn off Offline mode to reconnect and download “\(episode.title)”. Other pending downloads may resume. Your place is saved.")
            }
        }
        .alert("Changes weren’t saved", isPresented: Binding(
            get: { app.saveFailed }, set: { _ in })
        ) {
            Button("Retry") { app.resolveSaveFailure(retry: true) }
            Button("Discard changes", role: .cancel) { app.resolveSaveFailure(retry: false) }
        } message: {
            Text("The last saved library is still available. Check device storage and try again.")
        }
        .alert("Related Podcasts", isPresented: Binding(
            get: { app.error != nil }, set: { if !$0 { app.error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(app.error ?? "") }
    }
}
