import SwiftUI

private enum LibraryRoute: Hashable {
    case saved, history, guests, playlists, playlist(String)
}

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var creating = false
    @State private var buildingMix = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var tileWidth = 98
    @ScaledMetric private var symbolWidth = 26

    var body: some View {
        let library = app.library
        let followed = library.following.compactMap { app.shows[$0] }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let history = library.history
        let unfinished = history.filter {
            let record = library.records[$0.id]
            return record?.finished != true && (record?.position ?? 0) > 0
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                HStack {
                    PostcardTitle(title: "Library")
                    Spacer()
                    Button { creating = true } label: { CircleIcon(name: "plus") }
                        .accessibilityLabel("New Playlist")
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Following").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    if followed.isEmpty {
                        Text("Follow a show in Discover to find it here.").foregroundStyle(Color.mutedInk)
                    } else {
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(followed) { show in
                                    NavigationLink(value: DetailRoute(show)) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Cover(show: show)
                                            Text(show.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                        }.frame(width: tileWidth, alignment: .leading)
                                    }.buttonStyle(.plain).accessibilityIdentifier("show." + show.id)
                                    .contextMenu { FollowButton(show: show) }
                                    .accessibilityAction(named: "Unfollow") { app.follow(show) }
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                }
                VStack(spacing: 0) {
                    collection("Up Next", "text.line.first.and.arrowtriangle.forward", library.queue.episodeIDs.count,
                               .playlist(library.queue.id))
                    Divider()
                    collection("Saved episodes", "bookmark", library.records.values.filter(\.saved).count, .saved)
                    Divider()
                    collection("History", "clock.arrow.circlepath", history.count, .history)
                    Divider()
                    collection("Guests", "person.2", nil, .guests)
                }
                VStack(alignment: .leading, spacing: 12) {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        NavigationLink(value: LibraryRoute.playlists) {
                            HStack {
                                Text("Playlists").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("Playlists")
                        if !typeSize.isAccessibilitySize { Spacer() }
                        Button { buildingMix = true } label: {
                            Label("Build a mix", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                        }
                    }
                    ForEach(library.playlists) { PlaylistLink(list: $0) }
                    Button { creating = true } label: {
                        Label("New playlist", systemImage: "plus.circle").frame(minHeight: 44)
                    }
                }
                if !unfinished.isEmpty {
                    Text("Continue listening").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    ForEach(unfinished.prefix(3)) { EpisodeRow(episode: $0) }
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20).frame(maxWidth: 780).frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .playlistNameAlert(isPresented: $creating) { app.createPlaylist($0) }
        .sheet(isPresented: $buildingMix) { MixView() }
        .navigationDestination(for: LibraryRoute.self) { route in
            switch route {
            case .saved: CollectionView(saved: true)
            case .history: CollectionView(saved: false)
            case .guests: GuestsView()
            case .playlists: PlaylistsView()
            case .playlist(let id): PlaylistView(id: id)
            }
        }
    }

    private func collection(_ title: String, _ symbol: String, _ count: Int?, _ route: LibraryRoute) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                Image(systemName: symbol).fixedSize().frame(minWidth: symbolWidth).foregroundStyle(Color.lagoon)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(title).fontWeight(.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let count { Text(count.formatted()).foregroundStyle(Color.mutedInk) }
                }
                .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
            }
            .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count?.formatted() ?? "")
    }
}

private struct CollectionView: View {
    @Environment(AppModel.self) private var app
    let saved: Bool
    var body: some View {
        let episodes = saved ? app.library.records.values.filter(\.saved).map(\.episode)
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) } : app.library.history
        List(episodes) { episode in
            EpisodeRow(episode: episode).padding(.vertical, 6).rowButtons().listRowBackground(Color.clear)
        }
        .overlay {
            if episodes.isEmpty {
                ContentUnavailableView(saved ? "No saved episodes" : "No listening history",
                                       systemImage: saved ? "bookmark" : "clock",
                                       description: Text(saved ? "Choose Save Episode in the episode menu." : "Episodes you play will appear here."))
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Color.sand.ignoresSafeArea())
        .navigationTitle(saved ? "Saved episodes" : "History").navigationBarTitleDisplayMode(.inline)
    }
}

struct OfflineModeSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(get: { !app.policy.allowsNetwork }, set: { app.setOffline($0) })) {
                    Label("Offline mode", systemImage: "airplane").font(.headline)
                }
                .disabled(app.policy.state == .stopping)
                .tint(Color.lagoon)
                Text(status).font(.subheadline).foregroundStyle(Color.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
        }.listRowBackground(Color.foam)
    }

    private var status: String {
        switch app.policy.state {
        case .online: "Turn on to prevent streaming and pause downloads."
        case .stopping: "Stopping network activity…"
        case .offline: "Only downloads can play. Network activity is paused."
        }
    }
}

private struct PlaylistLink: View {
    @Environment(AppModel.self) private var app
    let list: Playlist

    var body: some View {
        NavigationLink(value: LibraryRoute.playlist(list.id)) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.seaGlass)
                    let shows = list.episodeIDs.prefix(2).compactMap { id in
                        app.library.records[id].flatMap { app.shows[$0.episode.showID] }
                    }
                    if let first = shows.first {
                        if shows.count > 1 { Cover(show: shows[1], radius: 8).frame(width: 44).offset(x: 6, y: -6) }
                        Cover(show: first, radius: 8).frame(width: 44).offset(x: -5, y: 5)
                    } else {
                        Image(systemName: "music.note.list").foregroundStyle(Color.lagoon)
                    }
                }.frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(list.name).font(.headline)
                    Text(list.episodeIDs.count == 1 ? "1 episode" : "\(list.episodeIDs.count) episodes")
                        .foregroundStyle(Color.mutedInk).font(.subheadline)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct PlaylistsView: View {
    @Environment(AppModel.self) private var app
    @State private var creating = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Button { creating = true } label: {
                    Label("New Playlist", systemImage: "plus.circle").frame(minHeight: 44)
                }
                if app.library.playlists.isEmpty {
                    ContentUnavailableView("Make a playlist", systemImage: "music.note.list",
                        description: Text("Group episodes for a drive or a quiet evening."))
                }
                ForEach(app.library.playlists) { PlaylistLink(list: $0) }
            }
            .padding(20).frame(maxWidth: 780).frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Playlists")
        .playlistNameAlert(isPresented: $creating) { app.createPlaylist($0) }
    }
}

struct PlaylistPlaybackControls: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let list: Playlist
    @State private var replacement: Order?

    private enum Order: String { case play = "Play", shuffle = "Shuffle" }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        layout {
            Button { request(.play) } label: {
                Label("Play", systemImage: "play.fill").foregroundStyle(.white).frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).tint(.action)
            Button { request(.shuffle) } label: {
                Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
        }
        .controlSize(.large).buttonBorderShape(.capsule)
        .alert("Replace Up Next?", isPresented: Binding(
            get: { replacement != nil }, set: { if !$0 { replacement = nil } }
        ), presenting: replacement) { order in
            Button("Cancel", role: .cancel) {}
            Button(order.rawValue, role: .destructive) { app.playList(list, shuffle: order == .shuffle) }
        } message: { order in
            Text("\(order.rawValue) “\(list.name)” and replace your queue when playback starts? Files pinned only to removed entries will be released.")
        }
    }

    private func request(_ order: Order) {
        if list.id == app.library.queue.id, order == .play {
            app.playNext()
        } else if app.library.queue.episodeIDs.isEmpty {
            app.playList(list, shuffle: order == .shuffle)
        } else {
            replacement = order
        }
    }
}

struct PlaylistView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var renaming = false
    @State private var confirming = false
    @State private var choosing = false
    @State private var mode = EditMode.inactive

    private var isQueue: Bool { id == app.library.queue.id }
    private var list: Playlist? {
        app.library.playlist(id)
    }

    var body: some View {
        if let list {
            let episodes = app.library.episodes(in: list)
            List {
                if isQueue, let current = app.player.episode, current.id == app.library.currentID {
                    Section("Now playing") {
                        HStack(spacing: 14) {
                            if let show = app.shows[current.showID] {
                                Cover(show: show, radius: 9).frame(width: 54)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(current.title).font(.headline).foregroundStyle(Color.ink)
                                if let show = app.shows[current.showID] {
                                    Text(show.title).font(.subheadline).foregroundStyle(Color.mutedInk)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: app.player.isPlaying ? "waveform" : "pause.fill")
                                .foregroundStyle(Color.lagoon)
                                .accessibilityLabel(app.player.isPlaying ? "Playing" : "Paused")
                        }
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("Current episode")
                        .listRowBackground(Color.seaGlass)
                    }
                }
                if episodes.isEmpty {
                    ContentUnavailableView(isQueue ? "Your queue is empty" : "No episodes yet",
                        systemImage: isQueue ? "text.line.first.and.arrowtriangle.forward" : "music.note.list",
                        description: Text(isQueue ? "Choose Play Next or Play Last from an episode’s menu." :
                            "Add episodes here or from an episode’s menu."))
                        .listRowBackground(Color.clear)
                } else {
                    if !mode.isEditing {
                        PlaylistPlaybackControls(list: list).listRowBackground(Color.clear)
                    }
                    if isQueue {
                        Text("\(episodes.count) queued").font(.subheadline.bold()).foregroundStyle(Color.mutedInk)
                            .accessibilityAddTraits(.isHeader).listRowBackground(Color.clear)
                    }
                    ForEach(episodes) { episode in
                        if mode.isEditing, let index = list.episodeIDs.firstIndex(of: episode.id) {
                            VStack(alignment: .leading) {
                                Text(episode.title).font(.headline)
                                HStack {
                                    Button { move(list, from: [index], to: index - 1) } label: {
                                        Image(systemName: "arrow.up").frame(width: 44, height: 44)
                                    }.disabled(index == 0).accessibilityLabel("Move \(episode.title) up")
                                    Button { move(list, from: [index], to: index + 2) } label: {
                                        Image(systemName: "arrow.down").frame(width: 44, height: 44)
                                    }.disabled(index + 1 == list.episodeIDs.count)
                                    .accessibilityLabel("Move \(episode.title) down")
                                }.rowButtons()
                            }
                        } else {
                            EpisodeRow(episode: episode).padding(.vertical, 6).rowButtons()
                        }
                    }
                    .onDelete { offsets in
                        var ids = list.episodeIDs
                        ids.remove(atOffsets: offsets)
                        app.replaceEpisodes(in: id, with: ids)
                        if ids.isEmpty { mode = .inactive }
                    }
                    .onMove { move(list, from: $0, to: $1) }
                    .listRowBackground(Color.clear)
                }
                if !mode.isEditing {
                    TripButton(pin: .playlist(id)).listRowBackground(Color.clear)
                }
                if !isQueue {
                    Button { choosing = true } label: {
                        Label("Add episodes", systemImage: "plus.circle").foregroundStyle(Color.lagoon).frame(minHeight: 44)
                    }.listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.sand.ignoresSafeArea())
            .environment(\.editMode, $mode)
            .navigationTitle(list.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !episodes.isEmpty {
                    Button(mode.isEditing ? "Done" : "Edit") { mode = mode.isEditing ? .inactive : .active }
                }
                Menu {
                    if !isQueue {
                        Button("Add episodes", systemImage: "plus") { choosing = true }
                        Button("Rename", systemImage: "pencil") { renaming = true }
                    }
                    Button(isQueue ? "Clear Queue" : "Delete Playlist", systemImage: "trash",
                           role: .destructive) { confirming = true }
                } label: { Label(isQueue ? "Queue options" : "Playlist options", systemImage: "ellipsis.circle") }
            }
            .playlistNameAlert(isPresented: $renaming, initialName: list.name) { app.renamePlaylist(id, to: $0) }
            .alert(isQueue ? "Clear this queue?" : "Delete “\(list.name)”?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button(isQueue ? "Clear Queue" : "Delete Playlist", role: .destructive) {
                    if isQueue {
                        app.replaceEpisodes(in: id, with: [])
                        mode = .inactive
                    } else {
                        dismiss()
                        app.deletePlaylist(id)
                    }
                }
            } message: {
                Text("Manual downloads and shared files stay. Other files pinned only here are removed. Your history, follows and saved episodes are unchanged.")
            }
            .sheet(isPresented: $choosing) { EpisodePicker(list: list) }
        }
    }

    private func move(_ list: Playlist, from offsets: IndexSet, to destination: Int) {
        var ids = list.episodeIDs
        ids.move(fromOffsets: offsets, toOffset: destination)
        app.replaceEpisodes(in: id, with: ids)
    }
}

private struct EpisodePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let list: Playlist
    private struct Search: Equatable {
        let query: String
        let version: LibraryStore.Revision?
    }
    private var search: Search { Search(query: query, version: app.listingVersion) }
    @State private var loaded: Search?
    @State private var selected: [Episode] = []
    @State private var query = ""
    @State private var episodes: [Episode] = []
    @State private var next: EpisodeRepository.Cursor?
    @State private var loading = true
    @State private var failed = false
    @State private var request = UUID()

    var body: some View {
        NavigationStack {
            List {
                SearchField(text: $query, prompt: "Episode or show").listRowBackground(Color.clear).rowButtons()
                ForEach(loaded == search ? episodes : []) { episode in
                    let added = list.episodeIDs.contains(episode.id)
                    let checked = selected.contains { $0.id == episode.id }
                    let show = app.shows[episode.showID]
                    Button {
                        guard loaded == search, episodes.contains(where: { $0.id == episode.id }) else { return }
                        if checked { selected.removeAll { $0.id == episode.id } }
                        else { selected.append(episode) }
                    } label: {
                        HStack(spacing: 12) {
                            if let show { Cover(show: show, radius: 8).frame(width: 48) }
                            VStack(alignment: .leading, spacing: 4) {
                                if let show { Text(show.title).font(.subheadline).foregroundStyle(Color.mutedInk) }
                                Text(episode.title).foregroundStyle(Color.ink)
                            }
                            Spacer()
                            Image(systemName: checked || added ? "checkmark.circle.fill" : "plus.circle")
                                .foregroundStyle(Color.lagoon)
                        }.frame(minHeight: 44)
                    }
                    .disabled(added)
                    .accessibilityLabel(episode.title)
                    .accessibilityValue([show?.title, added ? "Already added" : checked ? "Selected" : nil]
                        .compactMap { $0 }.joined(separator: ", "))
                }.listRowBackground(Color.clear)
                if loading {
                    ProgressView("Loading episodes…")
                } else if failed {
                    Button("Couldn’t read episodes. Try again") { Task { await load(after: next) } }
                } else if episodes.isEmpty {
                    ContentUnavailableView("No matching episodes", systemImage: "magnifyingglass",
                        description: Text("Try another title or open a show in Discover."))
                } else if let next {
                    Button("More episodes") { Task { await load(after: next) } }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.sand.ignoresSafeArea())
            .navigationTitle("Add episodes").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard loaded?.version == app.listingVersion else { return }
                        app.add(selected, to: list.id)
                        dismiss()
                    }.disabled(selected.isEmpty || loaded?.version != app.listingVersion)
                }
            }
            .task(id: search) { await load() }
        }
    }

    private func load(after cursor: EpisodeRepository.Cursor? = nil) async {
        let input = search
        guard cursor == nil || (loaded == input && cursor == next) else { return }
        let token = UUID()
        request = token
        loading = true
        failed = false
        if cursor == nil {
            episodes = []
            next = nil
        }
        defer { if request == token { loading = false } }
        do {
            let (page, retained) = try await app.readListings { repository in
                let page = try await repository.playlistPage(matching: input.query, after: cursor)
                let retained = loaded?.version == input.version ? nil :
                    try await repository.playlistSelection(ids: selected.map(\.id))
                return (page, retained)
            }
            guard token == request, input == search else { return }
            if let retained { selected = retained }
            loaded = input
            episodes += page.episodes
            next = page.next
        } catch is EpisodeRepository.ExpiredCursor {
            if token == request, !Task.isCancelled { await load() }
        } catch {
            if token == request, !Task.isCancelled { failed = true }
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
