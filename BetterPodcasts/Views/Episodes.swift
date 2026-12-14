import SwiftUI

struct FollowButton: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    var body: some View {
        let following = app.library.following.contains(show.id)
        Button { app.follow(show) } label: {
            Label(following ? "Following" : "Follow", systemImage: following ? "checkmark" : "plus")
        }.accessibilityHint(following ? "Stop following this podcast" : "Add this podcast to your library")
    }
}

struct ShowView: View {
    @Environment(AppModel.self) private var app
    let show: Podcast
    @State private var episodes: [Episode] = []
    @State private var query = ""
    @State private var oldestFirst = false
    @State private var unplayed = false
    @State private var loading = false
    @State private var failure: String?
    @State private var source: String?
    @State private var next: EpisodeRepository.Cursor?
    @State private var request = UUID()
    @Environment(\.dynamicTypeSize) private var typeSize

    private var results: [Episode] {
        var matches = episodes
        if unplayed { matches.removeAll { app.library.records[$0.id]?.finished == true } }
        if !query.isEmpty { matches = matches.filter { $0.title.localizedStandardContains(query) } }
        if oldestFirst { matches.reverse() }
        return matches
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                let header = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                    : AnyLayout(HStackLayout(spacing: 18))
                header {
                    Cover(show: show, radius: 17).frame(width: 122)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(show.category.uppercased()).font(.caption.bold()).tracking(1.1).foregroundStyle(Color.lagoon)
                        Text(show.title).font(.beach(.title2)).tracking(-0.4)
                        Text(show.author).font(.subheadline).foregroundStyle(.secondary)
                        FollowButton(show: show).font(.subheadline.bold())
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.action)
                            .padding(.top, 3)
                    }
                }
                Link(destination: show.discussion) {
                    HStack(spacing: 8) {
                        Text("Y").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                            .frame(width: 21, height: 21).background(.orange, in: RoundedRectangle(cornerRadius: 4))
                        Text("Read the Hacker News discussion").font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.footnote)
                    }.padding(12).foregroundStyle(.primary)
                        .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 13))
                }
                HStack {
                    Text("Episodes").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    if loading { ProgressView().controlSize(.small).accessibilityLabel("Refreshing episodes") }
                    Spacer()
                    Menu {
                        Picker("Sort", selection: $oldestFirst) {
                            Text("Newest first").tag(false)
                            Text("Oldest first").tag(true)
                        }
                        Toggle("Unplayed only", isOn: $unplayed)
                    } label: {
                        Label(oldestFirst ? "Oldest first" : "Newest first", systemImage: "arrow.up.arrow.down")
                            .font(.subheadline.weight(.medium))
                    }
                }
                if let source {
                    Text(source).font(.subheadline).foregroundStyle(.secondary)
                }
                if app.preparingSnapshot && app.snapshot == nil {
                    ProgressView("Preparing episode listings…")
                } else if episodes.isEmpty && source == nil {
                    ContentUnavailableView("No cached episodes", systemImage: "tray",
                        description: Text("Connect to the internet to check this publisher’s feed."))
                }
                if let failure {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(failure).font(.subheadline).foregroundStyle(.secondary)
                        Button("Try again") { Task { await refresh() } }
                    }
                }
                if !episodes.isEmpty {
                    SearchField(text: $query, prompt: "Search episodes")
                    let matches = results
                    if matches.isEmpty {
                        ContentUnavailableView("No matching episodes", systemImage: "magnifyingglass")
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { episode in
                            EpisodeRow(episode: episode, displayCover: false)
                            Divider().padding(.vertical, 16)
                        }
                    }
                    if let next {
                        Button("More episodes") { Task { await loadMore(after: next) } }
                    }
                }
            }
            .padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.sand.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: show.feed, subject: Text(show.title))
        }
        .refreshable { await refresh() }
        .task(id: app.snapshot?.id ?? (app.preparingSnapshot ? "preparing" : "empty")) {
            if app.snapshot != nil || !app.preparingSnapshot {
                await refresh(readLocal: true)
            }
        }
    }

    private func loadMore(after cursor: EpisodeRepository.Cursor) async {
        do {
            guard let page = try await app.episodes?.page(showID: show.id, after: cursor),
                  next?.id == cursor.id, next?.revision == cursor.revision else { return }
            episodes += page.episodes
            next = page.next
        } catch {
            failure = error.localizedDescription
        }
    }

    private func refresh(readLocal: Bool = false) async {
        guard !loading || readLocal else { return }
        let token = UUID()
        request = token
        loading = true
        failure = nil
        defer { if request == token { loading = false } }
        if readLocal || episodes.isEmpty {
            do {
                if let page = try await app.episodes?.page(showID: show.id) {
                    guard request == token, !Task.isCancelled else { return }
                    episodes = page.episodes
                    next = page.next
                    if let revision = page.revision, !episodes.isEmpty {
                        source = "Snapshot · \(revision.captured)"
                    } else {
                        episodes = app.library.records.values.map(\.episode).filter { $0.showID == show.id }
                            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
                        source = episodes.isEmpty ? nil : "From your library"
                    }
                }
            } catch {
                guard request == token, !Task.isCancelled else { return }
                failure = "Couldn’t read the local episode list."
            }
        }
        do {
            let feed = try await FeedClient().episodes(for: show)
            guard request == token, !Task.isCancelled else { return }
            episodes = feed
            next = nil
            source = "Publisher · \(Date.now.formatted(date: .abbreviated, time: .omitted))"
            failure = nil
        } catch {
            guard request == token, !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
    }
}

struct EpisodeRow: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    var displayCover = true

    var body: some View {
        let show = app.shows[episode.showID]
        let record = app.library.records[episode.id]
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: episode) {
                HStack(alignment: .top, spacing: 12) {
                    if displayCover, let show { Cover(show: show, radius: 9).frame(width: 56) }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            if record?.finished == true {
                                Image(systemName: "checkmark.circle.fill").accessibilityLabel("Played")
                            }
                            if record?.saved == true {
                                Image(systemName: "bookmark.fill").foregroundStyle(Color.lagoon).accessibilityLabel("Saved")
                            }
                            if displayCover, let show { Text(show.title).lineLimit(1) }
                            else if let date = episode.published { Text(date, style: .date) }
                        }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Text(episode.title).font(.headline).lineLimit(3).multilineTextAlignment(.leading)
                        if !displayCover, !episode.summary.isEmpty {
                            Text(episode.summary).font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing: 14) {
                PlayButton(episode: episode)
                Spacer(minLength: 0)
                if !displayCover, app.downloads.localURL(for: episode) != nil {
                    Text("Downloaded").font(.caption).foregroundStyle(.secondary)
                }
                DownloadButton(episode: episode)
                EpisodeMenu(episode: episode)
            }
        }
    }
}

struct PlayButton: View {
    @Environment(AppModel.self) private var app
    let episode: Episode

    var body: some View {
        let current = app.player.episode?.id == episode.id
        let playing = current && app.player.isPlaying
        let record = app.library.records[episode.id]
        let elapsed = record?.resumeAt ?? 0
        let length = (record?.duration ?? 0) > 0 ? record?.duration ?? 0 : episode.duration
        Button { app.toggle(episode) } label: {
            HStack(spacing: 7) {
                if current && app.player.isBuffering {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.caption)
                }
                if length > elapsed {
                    Text((length - elapsed).listeningTime + (elapsed > 0 ? " left" : ""))
                } else { Text(playing ? "Pause" : "Play") }
            }.font(.subheadline.bold()).foregroundStyle(Color.lagoon)
                .padding(.horizontal, 13).frame(minHeight: 34)
                .background(Color.lagoon.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Pause \(episode.title)" : "Play \(episode.title)")
    }
}

struct DownloadButton: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    @State private var confirm = false

    var body: some View {
        Group {
            if app.downloads.localURL(for: episode) != nil {
                Button { confirm = true } label: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.lagoon)
                }
                .confirmationDialog("Remove this download?", isPresented: $confirm) {
                    Button("Remove Download", role: .destructive) { app.downloads.remove(episode) }
                }.accessibilityLabel("Remove download")
            } else if let progress = app.downloads.progress(for: episode) {
                Button { app.downloads.cancel(episode) } label: {
                    ZStack {
                        Circle().stroke(Color.seaGlass, lineWidth: 2)
                        Circle().trim(from: 0, to: max(0.03, progress)).stroke(Color.lagoon, lineWidth: 2)
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "stop.fill").font(.caption2)
                    }.frame(width: 21, height: 21)
                }.accessibilityLabel("Cancel download").accessibilityValue(progress.formatted(.percent))
            } else {
                Button { app.download(episode) } label: { Image(systemName: "arrow.down.circle") }
                    .accessibilityLabel("Download episode")
            }
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).font(.title3)
        .frame(minWidth: 32, minHeight: 34)
    }
}

struct EpisodeMenu: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    @State private var creating = false

    var body: some View {
        let record = app.library.records[episode.id]
        Menu {
            Button { app.bookmark(episode) } label: {
                if record?.saved == true { Label("Remove from Saved", systemImage: "bookmark.slash") }
                else { Label("Save Episode", systemImage: "bookmark") }
            }
            Menu {
                Button { creating = true } label: { Label("New Playlist", systemImage: "plus") }
                ForEach(app.library.playlists) { list in
                    let added = list.episodeIDs.contains(episode.id)
                    Button { app.add(episode, to: list) } label: {
                        Label(list.name, systemImage: added ? "checkmark" : "music.note.list")
                    }.disabled(added)
                }
            } label: { Label("Add to Playlist", systemImage: "text.badge.plus") }
            if app.library.queue.episodeIDs.contains(episode.id) {
                Button { app.library.queue.episodeIDs.removeAll { $0 == episode.id } } label: {
                    Label("Remove from Queue", systemImage: "text.badge.minus")
                }
            } else if app.player.episode?.id != episode.id {
                Button { app.enqueue(episode, next: true) } label: { Label("Play Next", systemImage: "text.insert") }
                Button { app.enqueue(episode, next: false) } label: { Label("Play Last", systemImage: "text.append") }
            }
            Divider()
            Button { app.markPlayed(episode) } label: {
                if record?.finished == true { Label("Mark Unplayed", systemImage: "circle") }
                else { Label("Mark Played", systemImage: "checkmark.circle") }
            }
            ShareLink(item: episode.audioURL, subject: Text(episode.title))
        } label: {
            Image(systemName: "ellipsis").font(.headline).frame(width: 32, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Episode options")
        .playlistNameAlert(isPresented: $creating) { app.createPlaylist($0, episode: episode) }
    }
}

struct EpisodeView: View {
    @Environment(AppModel.self) private var app
    let episode: Episode

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let show = app.shows[episode.showID] { ShowLink(show: show) }
                Divider()
                if let date = episode.published { Text(date, style: .date).font(.subheadline).foregroundStyle(.secondary) }
                Text(episode.title).font(.beach(.title2))
                HStack(spacing: 14) {
                    PlayButton(episode: episode)
                    Spacer()
                    DownloadButton(episode: episode)
                    EpisodeMenu(episode: episode)
                }
                if !episode.summary.isEmpty {
                    Divider()
                    Text("Show notes").font(.headline)
                    Text(episode.summary).lineSpacing(4).textSelection(.enabled)
                }
            }
            .padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }.navigationTitle("Episode").navigationBarTitleDisplayMode(.inline)
            .background(Color.sand.ignoresSafeArea())
    }
}
