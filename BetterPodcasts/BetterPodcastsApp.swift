import SwiftUI

@main
struct BetterPodcastsApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var app = AppModel()
    #if DEBUG
    @Environment(\.openURL) private var systemOpenURL
    #endif

    var body: some Scene {
        WindowGroup {
            RootView().environment(app).tint(.signal)
                #if DEBUG
                .defaultAppStorage(AppServices.current.preferences)
                .environment(\.openURL, AppServices.current.fixtures?.openURL ?? systemOpenURL)
                #endif
                .task { await app.load() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { Task { await app.checkpoint() } }
                }
        }
    }
}

struct RootView: View {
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
            TabView {
                tab { BrowseView() }
                    .tabItem { Label("Browse", systemImage: "square.grid.2x2.fill") }
                tab { LibraryView() }
                    .tabItem { Label("Library", systemImage: "books.vertical.fill") }
                tab { PlaylistsView() }
                    .tabItem { Label("Playlists", systemImage: "music.note.list") }
                tab { DownloadsView() }
                    .tabItem { Label("Downloads", systemImage: "arrow.down.circle.fill") }
            }
            .sheet(isPresented: $app.showingPlayer) {
                PlayerView().errorAlert(app)
            }
            .errorAlert(app)
        }
    }

    private func tab<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationDestination(for: Podcast.self) { ShowView(show: $0) }
                .navigationDestination(for: Episode.self) { EpisodeView(episode: $0) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let episode = app.player.episode, let show = app.shows[episode.showID] {
                MiniPlayer(episode: episode, show: show)
            }
        }
    }
}

extension View {
    func errorAlert(_ app: AppModel) -> some View {
        alert("Better Podcasts", isPresented: Binding(
            get: { app.error != nil }, set: { if !$0 { app.error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(app.error ?? "") }
    }
}
