import SwiftUI

@main
struct BetterPodcastsApp: App {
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
            RootView().environment(app).tint(.lagoon)
                #if DEBUG
                .defaultAppStorage(AppServices.current.preferences)
                #endif
                .environment(\.openURL, app.authorizedLinks(using: openURL))
                .task { await app.load() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { app.answers.refresh() }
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

struct RootView: View {
    private enum Tab { case discover, library, offline, search }

    @State private var selection = Tab.discover
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        if let message = app.startupError {
            ContentUnavailableView {
                Label("Can’t open your library", systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await app.load() } }
            }
        } else if app.catalog.isEmpty {
            ProgressView("Opening library…")
        } else {
            TabView(selection: $selection) {
                tab(.discover) { BrowseView() }
                    .tabItem { Label("Discover", systemImage: "safari") }
                tab(.library) { LibraryView() }
                    .tabItem { Label("Library", systemImage: "books.vertical") }
                tab(.offline) { DownloadsView() }
                    .tabItem { Label("Offline", systemImage: "arrow.down.circle") }
                tab(.search) { SearchView() }
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
            }
            .modifier(PlayerAccessory(player: miniPlayer))
            .sheet(isPresented: $app.showingPlayer) {
                PlayerView().errorAlert(app)
            }
            .errorAlert(app)
        }
    }

    private var miniPlayer: MiniPlayer? {
        guard let episode = app.player.episode, let show = app.shows[episode.showID] else { return nil }
        return MiniPlayer(episode: episode, show: show)
    }

    private func tab<Content: View>(_ id: Tab, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .catalogDestinations(app)
        }
        // Inset the selected stack so the player sits above the system tab bar.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if #unavailable(iOS 26), selection == id, let miniPlayer {
                miniPlayer.padding(.vertical, 6).background(.regularMaterial)
            }
        }
        .tag(id)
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
        navigationDestination(for: DetailRoute<Podcast>.self) { route in
            ShowView(show: app.shows[route.item.id] ?? route.item)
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
        .navigationDestination(for: SimilarRoute.self) { route in
            SearchView(seed: route.episode)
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
                Button("Turn off and download") {
                    app.dismissPlaybackFailure()
                    app.setOffline(false)
                    app.download(episode)
                }.disabled(app.policy.state == .stopping)
            }
            Button(app.missingDownload == nil ? "Cancel" : "Stay offline", role: .cancel) {
                app.dismissPlaybackFailure()
            }
        } message: { episode in
            if let error = app.playbackError {
                Text("“\(episode.title)” couldn’t play. Your place is saved. \(error)")
            } else {
                Text("“\(episode.title)” needs a connection. Your place is saved. Turn off Offline mode to download it.")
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
        .alert("Better Podcasts", isPresented: Binding(
            get: { app.error != nil }, set: { if !$0 { app.error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(app.error ?? "") }
    }
}
