import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let followed = app.library.following.compactMap { app.shows[$0] }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let history = app.library.history
        let saved = app.library.records.values.filter(\.saved).map(\.episode)
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        List {
            PostcardTitle(title: "Library").listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section {
                NavigationLink { PlaylistView(id: app.library.queue.id) } label: {
                    LibraryLabel(title: "Up Next", symbol: "text.line.first.and.arrowtriangle.forward",
                                 count: app.library.queue.episodeIDs.count)
                }
                NavigationLink { PlaylistsView() } label: {
                    LibraryLabel(title: "Playlists", symbol: "music.note.list", count: app.library.playlists.count)
                }.accessibilityIdentifier("Playlists")
                NavigationLink { CollectionView(saved: true) } label: {
                    LibraryLabel(title: "Saved", symbol: "bookmark.fill", count: saved.count)
                }
                NavigationLink { CollectionView(saved: false) } label: {
                    LibraryLabel(title: "History", symbol: "clock.arrow.circlepath", count: history.count)
                }
            }.listRowBackground(Color.foam)
            let unfinished = history.filter {
                let record = app.library.records[$0.id]
                return record?.finished != true && (record?.position ?? 0) > 0
            }
            if !unfinished.isEmpty {
                Section("Continue listening") {
                    ForEach(unfinished.prefix(3)) { EpisodeRow(episode: $0).padding(.vertical, 6).rowButtons() }
                }.listRowBackground(Color.foam)
            }
            Section("Following") {
                if followed.isEmpty {
                    Text("Follow a show in Discover to find it here.").foregroundStyle(.secondary)
                } else {
                    ForEach(followed) { show in
                        ShowLink(show: show).padding(.vertical, 4).rowButtons()
                            .swipeActions {
                                Button("Unfollow", role: .destructive) { app.follow(show) }
                            }
                    }
                }
            }.listRowBackground(Color.foam)
        }
        .scrollContentBackground(.hidden).background(Color.sand)
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct LibraryLabel: View {
    let title: String
    let symbol: String
    let count: Int
    var body: some View {
        HStack {
            Label(title, systemImage: symbol).foregroundStyle(Color.ink)
            Spacer()
            Text(count.formatted()).foregroundStyle(.secondary)
        }.padding(.vertical, 5)
    }
}

private struct CollectionView: View {
    @Environment(AppModel.self) private var app
    let saved: Bool
    var body: some View {
        let episodes = saved ? app.library.records.values.filter(\.saved).map(\.episode)
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) } : app.library.history
        List(episodes) { episode in
            EpisodeRow(episode: episode).padding(.vertical, 6).rowButtons()
        }
        .overlay {
            if episodes.isEmpty {
                ContentUnavailableView(saved ? "No saved episodes" : "No listening history",
                                       systemImage: saved ? "bookmark" : "clock",
                                       description: Text(saved ? "Choose Save Episode in the episode menu." : "Episodes you play will appear here."))
            }
        }
        .navigationTitle(saved ? "Saved" : "History")
    }
}

struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let records = app.library.records.values.map(\.episode)
        let active = records.filter { app.downloads.progress(for: $0) != nil }.sorted { $0.title < $1.title }
        let local = records.filter { app.downloads.localURL(for: $0) != nil }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        List {
            PostcardTitle(title: "Offline").listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if !active.isEmpty {
                Section("Downloading") {
                    ForEach(active) { episode in
                        VStack {
                            EpisodeRow(episode: episode)
                            ProgressView(value: app.downloads.progress(for: episode) ?? 0)
                        }.padding(.vertical, 6).rowButtons()
                    }
                }.listRowBackground(Color.foam)
            }
            if !local.isEmpty {
                Section("On this device") {
                    ForEach(local) { episode in
                        EpisodeRow(episode: episode).padding(.vertical, 6).rowButtons()
                            .swipeActions {
                                Button("Remove", role: .destructive) { app.downloads.remove(episode) }
                            }
                    }
                }.listRowBackground(Color.foam)
            }
            if local.isEmpty && active.isEmpty {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle",
                    description: Text("Tap the download button on an episode to listen offline."))
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden).background(Color.sand)
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct PlaylistsView: View {
    @Environment(AppModel.self) private var app
    @State private var creating = false

    var body: some View {
        List {
            Section {
                Button { creating = true } label: { Label("New Playlist", systemImage: "plus.circle.fill").font(.headline) }
                    .padding(.vertical, 6)
            }
            Section {
                ForEach(app.library.playlists) { list in
                    NavigationLink {
                        PlaylistView(id: list.id)
                    } label: {
                        HStack(spacing: 14) {
                            if let first = app.library.episodes(in: list).first, let show = app.shows[first.showID] {
                                Cover(show: show, radius: 10).frame(width: 58)
                            } else {
                                Image(systemName: "music.note.list").font(.title2)
                                    .frame(width: 58, height: 58).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 10))
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(list.name).font(.headline)
                                Text(list.episodeIDs.count == 1 ? "1 episode" : "\(list.episodeIDs.count) episodes")
                                    .foregroundStyle(.secondary).font(.subheadline)
                            }
                        }.padding(.vertical, 5)
                    }
                }
                .onDelete { app.library.playlists.remove(atOffsets: $0) }
            }
        }
        .overlay {
            if app.library.playlists.isEmpty {
                ContentUnavailableView("Make a playlist", systemImage: "music.note.list",
                    description: Text("Group episodes for a drive or a quiet evening. Add them from any episode’s menu."))
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("Playlists")
        .playlistNameAlert(isPresented: $creating) { app.createPlaylist($0) }
    }
}

struct PlaylistView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var renaming = false
    @State private var confirming = false

    private var isQueue: Bool { id == app.library.queue.id }
    private var index: Int? { app.library.playlists.firstIndex { $0.id == id } }
    private var list: Playlist? {
        if isQueue { return app.library.queue }
        if let index { return app.library.playlists[index] }
        return nil
    }

    private func replace(_ ids: [String]) {
        if isQueue { app.library.queue.episodeIDs = ids }
        else if let index { app.library.playlists[index].episodeIDs = ids }
    }

    var body: some View {
        if let list {
            let episodes = app.library.episodes(in: list)
            List {
                if !episodes.isEmpty {
                    HStack(spacing: 12) {
                        Button { app.playList(list) } label: {
                            Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent)
                        Button { app.playList(list, shuffle: true) } label: {
                            Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                    }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()).controlSize(.large)
                    Section {
                        ForEach(episodes) { episode in
                            EpisodeRow(episode: episode).padding(.vertical, 6).rowButtons()
                        }
                        .onDelete { offsets in
                            var ids = list.episodeIDs
                            ids.remove(atOffsets: offsets)
                            replace(ids)
                        }
                        .onMove { offsets, destination in
                            var ids = list.episodeIDs
                            ids.move(fromOffsets: offsets, toOffset: destination)
                            replace(ids)
                        }
                    }
                }
            }
            .overlay {
                if episodes.isEmpty {
                    ContentUnavailableView(isQueue ? "Your queue is empty" : "No episodes yet",
                        systemImage: isQueue ? "text.line.first.and.arrowtriangle.forward" : "music.note.list",
                        description: Text(isQueue ? "Choose Play Next or Play Last from an episode’s menu." :
                            "Choose Add to Playlist from an episode’s menu, then select \(list.name)."))
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle(list.name)
            .toolbar {
                if !episodes.isEmpty { EditButton() }
                Menu {
                    if !isQueue {
                        Button { renaming = true } label: { Label("Rename", systemImage: "pencil") }
                    }
                    Button(role: .destructive) { confirming = true } label: {
                        Label(isQueue ? "Clear Queue" : "Delete Playlist", systemImage: "trash")
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
            .playlistNameAlert(isPresented: $renaming, initialName: list.name) { name in
                if let index { app.library.playlists[index].name = name }
            }
            .confirmationDialog(isQueue ? "Clear this queue?" : "Delete this playlist?", isPresented: $confirming) {
                Button(isQueue ? "Clear Queue" : "Delete Playlist", role: .destructive) {
                    if isQueue { replace([]) }
                    else if let index {
                        dismiss()
                        app.library.playlists.remove(at: index)
                    }
                }
            }
        }
    }
}

private struct PlaylistNameModifier: ViewModifier {
    @Binding var isPresented: Bool
    let initialName: String
    let submit: (String) -> Void
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, shown in if shown { name = initialName } }
            .alert(initialName.isEmpty ? "New Playlist" : "Rename Playlist", isPresented: $isPresented) {
                TextField("Playlist name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button(initialName.isEmpty ? "Create" : "Save") {
                    submit(name.trimmingCharacters(in: .whitespacesAndNewlines))
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
    }
}

extension View {
    func playlistNameAlert(isPresented: Binding<Bool>, initialName: String = "", submit: @escaping (String) -> Void) -> some View {
        modifier(PlaylistNameModifier(isPresented: isPresented, initialName: initialName, submit: submit))
    }

    // Keep individual controls interactive inside a native List row.
    func rowButtons() -> some View { buttonStyle(.borderless) }
}
