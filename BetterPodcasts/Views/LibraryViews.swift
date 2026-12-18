import SwiftUI

enum LibraryRoute: Hashable {
    case offline, saved, history, guests, playlists, playlist(DetailRoute<PlaylistEditor>)

    @MainActor static func playlist(_ id: String) -> Self {
        .playlist(DetailRoute(PlaylistEditor(id)))
    }
}

// Mounted above the adaptive navigation, and once inside each independent
// sheet. SwiftUI keeps the native text fields and staged picker selections alive.
@MainActor @Observable
final class LibraryPresentation {
    struct MixDraft {
        var minutes = 90
        var query = SearchRepository.Query(unfinished: true)
    }

    struct Review {
        let title: String
        let message: String
        let action: String
        var role: ButtonRole? = .destructive
        let confirm: () -> Void
    }

    enum Name {
        case create(Episode?)
        case rename(Playlist)

        var initial: String {
            if case .rename(let list) = self { return list.name }
            return ""
        }
    }

    enum Route {
        case name(Name), review(Review), sheet(Sheet)
    }

    enum Sheet {
        case adding(Playlist), choosingShow, trip(TripDraft), mix(MixDraft), filters(SearchSession)
    }

    struct SheetRequest: Identifiable {
        let id: UUID
        let destination: Sheet
    }

    private(set) var route: Route?
    private var requestID = UUID()
    var active: Bool { route != nil }
    var name: Name? {
        if case .name(let name) = route { name } else { nil }
    }
    var review: Review? {
        if case .review(let review) = route { review } else { nil }
    }
    var naming: Binding<Bool> { presented(name != nil) }
    var reviewing: Binding<Bool> { presented(review != nil) }

    var sheet: Binding<SheetRequest?> {
        let id = requestID
        return Binding(get: {
            guard self.requestID == id, case .sheet(let destination) = self.route else { return nil }
            return SheetRequest(id: id, destination: destination)
        }, set: { item in
            if item == nil, self.requestID == id, case .sheet = self.route { self.route = nil }
        })
    }

    func present(_ route: Route) {
        guard !active else { return }
        requestID = UUID()
        self.route = route
    }

    // Native dismissal may arrive after a new request of the same kind.
    private func presented(_ matches: Bool) -> Binding<Bool> {
        guard matches else { return .constant(false) }
        let id = requestID
        return Binding(get: { self.requestID == id && self.active }, set: { shown in
            if !shown, self.requestID == id { self.route = nil }
        })
    }
}

struct LibraryPresenter: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var presentation = LibraryPresentation()

    func body(content: Content) -> some View {
        let name = presentation.name
        let review = presentation.review
        content
            .environment(presentation)
            .transformEnvironment(\.showsArchie) { $0 = $0 && !presentation.active }
            .playlistNameAlert(isPresented: presentation.naming, initialName: name?.initial ?? "") {
                switch name {
                case .create(let episode): app.createPlaylist($0, episode: episode)
                case .rename(let list): app.renamePlaylist(list.id, to: $0)
                case nil: break
                }
            }
            .alert(review?.title ?? "", isPresented: presentation.reviewing, presenting: review) { review in
                Button("Cancel", role: .cancel) {}
                Button(review.action, role: review.role, action: review.confirm)
            } message: { Text($0.message) }
            .sheet(item: presentation.sheet) { request in
                switch request.destination {
                case .adding(let list):
                    EpisodePicker(list: list).environment(\.cachedArtworkOnly, true)
                case .choosingShow:
                    let selectedID: String? = if case .show(let id) = app.tripDraft.choice { id } else { nil }
                    ShowPicker(selectedID: selectedID, allowsNone: false) { id in
                        if let id { app.tripDraft.choice = .show(id) }
                    }
                case .trip(let draft):
                    TripSheet(draft: draft).modifier(LibraryPresenter())
                case .mix(let draft):
                    MixView(minutes: draft.minutes, query: draft.query).modifier(LibraryPresenter())
                case .filters(let session):
                    @Bindable var session = session
                    EpisodeFilters(query: $session.query)
                }
            }
    }
}

struct LibraryView: View {
    @Environment(LibraryPresentation.self) private var presentation
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var tileWidth = 98

    var body: some View {
        let library = app.library
        let followed = library.following.compactMap { app.shows[$0] }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let history = library.history
        let unfinished = library.unfinished
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                HStack {
                    PostcardTitle(title: "Library")
                    Spacer()
                    Button { presentation.present(.name(.create(nil))) } label: { CircleIcon(name: "plus") }
                        .accessibilityLabel("New Playlist")
                }
                Button { presentation.present(.sheet(.mix(.init()))) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Build a mix").font(.beach(.title3))
                            Text("Use your downloads").font(.reading(.subheadline)).foregroundStyle(Color.lagoon)
                        }
                        Spacer()
                        if !typeSize.isAccessibilitySize { Archie(width: 56) }
                        Image(systemName: "chevron.right").font(.footnote.bold())
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color.lagoon)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(18).background(Color.foam, in: RoundedRectangle(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Build a mix")
                .accessibilityHint("Use your downloads")
                OfflineShortcut()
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
                    DestinationLink(value: LibraryRoute.playlists) {
                        HStack {
                            Text("Playlists").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("Playlists")
                    ForEach(library.playlists) { PlaylistLink(list: $0) }
                    Button { presentation.present(.name(.create(nil))) } label: {
                        Label("New playlist", systemImage: "plus.circle").frame(minHeight: 44)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Following").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    if followed.isEmpty {
                        Text("Follow a show in Discover to find it here.").foregroundStyle(Color.mutedInk)
                    } else {
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(followed) { show in
                                    DestinationLink(value: DetailRoute(ShowSession(show))) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Cover(show: show)
                                            Text(show.title).font(.reading(.subheadline))
                                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                        }.frame(width: tileWidth, alignment: .leading)
                                    }.buttonStyle(.plain).accessibilityIdentifier("show." + show.id)
                                    .contextMenu { FollowButton(show: show) }
                                    .accessibilityAction(named: "Unfollow") { app.follow(show) }
                                }
                            }
                        }.scrollIndicators(.hidden)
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
    }

    private func collection(_ title: String, _ symbol: String, _ count: Int?, _ route: LibraryRoute) -> some View {
        DestinationLink(value: route) {
            HStack(spacing: 12) {
                Image(systemName: symbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .fixedSize().frame(minWidth: 26).foregroundStyle(Color.lagoon)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(title).font(.beach(.headline))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let count { Text(count.formatted()).foregroundStyle(Color.mutedInk) }
                }
                .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right").font(.footnote.bold())
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color.mutedInk)
            }
            .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count?.formatted() ?? "")
    }
}

struct CollectionView: View {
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
                    Label("Offline mode", systemImage: "airplane").font(.beach(.headline))
                }
                .disabled(app.policy.state == .stopping)
                .tint(nil)
                Text(status).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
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
        DestinationLink(value: LibraryRoute.playlist(list.id)) {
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
                    Text(list.name).font(.beach(.headline))
                    Text(list.episodeIDs.count == 1 ? "1 episode" : "\(list.episodeIDs.count) episodes")
                        .foregroundStyle(Color.mutedInk).font(.reading(.subheadline))
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct PlaylistsView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryPresentation.self) private var presentation

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Button { presentation.present(.name(.create(nil))) } label: {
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
        .accessibilityIdentifier("playlists.scroll")
        .navigationTitle("Playlists")
    }
}

struct PlaylistPlaybackControls: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(LibraryPresentation.self) private var presentation
    let list: Playlist

    private enum Order: String { case play = "Play", shuffle = "Shuffle" }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        layout {
            Button { request(.play) } label: {
                Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity)
            }.primaryAction()
            Button { request(.shuffle) } label: {
                Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
        }
        .controlSize(.large).buttonBorderShape(.capsule)
    }

    private func request(_ order: Order) {
        if list.id == app.library.queue.id, order == .play {
            app.playNext()
        } else if app.library.queue.episodeIDs.isEmpty {
            app.playList(list, shuffle: order == .shuffle)
        } else {
            let queue = app.library.queue.episodeIDs
            presentation.present(.review(.init(
                title: "Replace Up Next?",
                message: "\(order.rawValue) “\(list.name)” and replace your queue when playback starts? Files pinned only to removed entries will be released.",
                action: order.rawValue
            ) { [app, list] in
                guard app.library.playlist(list.id) == list, app.library.queue.episodeIDs == queue else {
                    app.error = "The playlist or queue changed. Review it before replacing Up Next."
                    return
                }
                app.playList(list, shuffle: order == .shuffle)
            }))
        }
    }
}

@MainActor @Observable
final class PlaylistEditor: Identifiable {
    nonisolated let id: String
    var mode = EditMode.inactive

    init(_ id: String) { self.id = id }
}

struct PlaylistView: View {
    @Environment(LibraryPresentation.self) private var presentation
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Bindable var editor: PlaylistEditor

    private var isQueue: Bool { editor.id == app.library.queue.id }

    var body: some View {
        if let list = app.library.playlist(editor.id) {
            let episodes = app.library.episodes(in: list)
            List {
                if isQueue, let current = app.player.episode, current.id == app.library.currentID {
                    Section("Now playing") {
                        HStack(spacing: 14) {
                            if let show = app.shows[current.showID] {
                                Cover(show: show, radius: 9).frame(width: 54)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(current.title).font(.beach(.headline)).foregroundStyle(Color.ink)
                                if let show = app.shows[current.showID] {
                                    Text(show.title).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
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
                    if !editor.mode.isEditing {
                        PlaylistPlaybackControls(list: list).listRowBackground(Color.clear)
                    }
                    if isQueue {
                        Text("\(episodes.count) queued").font(.beach(.subheadline)).foregroundStyle(Color.mutedInk)
                            .accessibilityAddTraits(.isHeader).listRowBackground(Color.clear)
                    }
                    ForEach(episodes) { episode in
                        if editor.mode.isEditing, let index = list.episodeIDs.firstIndex(of: episode.id) {
                            VStack(alignment: .leading) {
                                Text(episode.title).font(.beach(.headline))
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
                        app.replaceEpisodes(in: list.id, with: ids)
                        if ids.isEmpty { editor.mode = .inactive }
                    }
                    .onMove { move(list, from: $0, to: $1) }
                    .listRowBackground(Color.clear)
                }
                if !editor.mode.isEditing {
                    TripButton(pin: .playlist(list.id)).listRowBackground(Color.clear)
                }
                if !isQueue {
                    Button { presentation.present(.sheet(.adding(list))) } label: {
                        Label("Add episodes", systemImage: "plus.circle").foregroundStyle(Color.lagoon).frame(minHeight: 44)
                    }.listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.sand.ignoresSafeArea())
            .environment(\.editMode, $editor.mode)
            .navigationTitle(list.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !episodes.isEmpty {
                    Button(editor.mode.isEditing ? "Done" : "Edit") { editor.mode = editor.mode.isEditing ? .inactive : .active }
                }
                Menu {
                    if !isQueue {
                        Button("Add episodes", systemImage: "plus") { presentation.present(.sheet(.adding(list))) }
                        Button("Rename", systemImage: "pencil") { presentation.present(.name(.rename(list))) }
                    }
                    Button(isQueue ? "Clear Queue" : "Delete Playlist", systemImage: "trash",
                           role: .destructive) { confirmRemoval(list) }
                } label: { Label(isQueue ? "Queue options" : "Playlist options", systemImage: "ellipsis.circle") }
            }
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    private func confirmRemoval(_ list: Playlist) {
        let queue = isQueue
        presentation.present(.review(.init(
            title: queue ? "Clear this queue?" : "Delete “\(list.name)”?",
            message: "Manual downloads and shared files stay. Other files pinned only here are removed. Your history, follows and saved episodes are unchanged.",
            action: queue ? "Clear Queue" : "Delete Playlist"
        ) { [app, editor] in
            guard app.library.playlist(list.id) == list else {
                app.error = "The list changed. Review it before removing episodes."
                return
            }
            if queue {
                app.replaceEpisodes(in: list.id, with: [])
                editor.mode = .inactive
            } else {
                app.deletePlaylist(list.id)
            }
        }))
    }

    private func move(_ list: Playlist, from offsets: IndexSet, to destination: Int) {
        var ids = list.episodeIDs
        ids.move(fromOffsets: offsets, toOffset: destination)
        app.replaceEpisodes(in: list.id, with: ids)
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
                                if let show { Text(show.title).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk) }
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
