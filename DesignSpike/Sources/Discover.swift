import SwiftUI

struct DiscoverScreen: View {
    @Binding var settings: Bool
    @Environment(Demo.self) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var picks: [Episode] {
        demo.episodes.dropFirst().filter {
            (demo.topic == "All topics" || $0.category == demo.topic) && (!demo.downloadsOnly || demo.isLocal($0))
        }
    }

    var body: some View {
        @Bindable var demo = demo
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 8) {
                    HStack {
                        Text("Discover").font(.beach(.largeTitle)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { settings = true } label: {
                            Image(systemName: "gearshape").font(.title3).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Settings")
                    }
                    Horizon()
                }
                ConnectedShows()
                ShowShelf(origin: .discover)
                StudyLink(route: .mentions) {
                    Label("Episodes mentioned on HN", systemImage: "text.bubble")
                        .font(.beach(.headline)).frame(minHeight: 44)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("New episodes").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Menu {
                            Picker("Topic", selection: $demo.topic) {
                                ForEach(["All topics"] + Set(demo.episodes.map(\.category)).sorted(), id: \.self) { Text($0) }
                            }
                            Toggle("On this device", isOn: $demo.downloadsOnly)
                        } label: {
                            HStack(spacing: 5) {
                                Text(demo.topic).font(.beach(.subheadline))
                                Image(systemName: demo.downloadsOnly ? "arrow.down.circle.fill" : "chevron.down")
                                    .font(.caption.bold())
                            }.frame(minHeight: 44)
                        }.accessibilityLabel("Filter episodes, \(demo.topic)")
                    }.padding(.bottom, 4)
                    if picks.isEmpty {
                        ContentUnavailableView {
                            Label("No episodes match", systemImage: "line.3.horizontal.decrease.circle")
                        } actions: {
                            Button("Show all episodes") { demo.topic = "All topics"; demo.downloadsOnly = false }
                        }
                    }
                    LazyVStack(spacing: 12) {
                        ForEach(picks) { episode in
                            EpisodeRow(episode: episode)
                            Divider().padding(.leading, 83)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: demo.topic)
                }
            }
            .tripPage()
        }
        .background(Color.sand.ignoresSafeArea())
    }
}

struct HomeScreen: View {
    @Environment(Demo.self) private var demo
    @Binding var settings: Bool

    private var recent: [Episode] {
        let unfinished = demo.history.filter {
            let position = demo.progress[$0.id, default: 0]
            return position > 0 && position < 1 && $0 != demo.current
        }
        return Array(((demo.hasPlayer ? [demo.current] : []) + unfinished).prefix(3))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HomeHeader(settings: $settings)
                    .frame(maxWidth: 800).frame(maxWidth: .infinity)
                    .background(Color.navy.ignoresSafeArea(edges: .top))
                VStack(alignment: .leading, spacing: 18) {
                    if recent.isEmpty {
                        ShowShelf(origin: .home)
                    } else {
                        Text("Continue listening").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                        ForEach(recent) { EpisodeRow(episode: $0, resume: true) }
                    }
                    OfflineLink()
                    StudyLink(route: .queue) {
                        HStack {
                            Text("Up Next").font(.beach(.title2))
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.bold())
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if demo.queue.isEmpty {
                        Text("Add an episode to start your queue.").foregroundStyle(Color.mutedInk)
                    }
                    ForEach(demo.queue.prefix(3)) { EpisodeRow(episode: $0) }
                }.tripPage()
            }
        }
        .background(Color.sand.ignoresSafeArea())
    }
}

private struct ShowShelf: View {
    @Environment(Demo.self) private var demo
    let origin: Destination

    var body: some View {
        @Bindable var demo = demo
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("From Hacker News").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("See all") {
                    demo.destination = .discover
                    demo.push(.catalog)
                }.font(.beach(.subheadline)).frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("See all shows")
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(demo.shows) { item in
                        ShowTile(episode: item, size: 106)
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $demo.shelfPositions[origin], anchor: .leading)
            .scrollIndicators(.hidden)
        }
    }
}

private struct ConnectedShows: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(typeSize.isAccessibilitySize ? "Recommended\ntogether" : "Recommended together")
                .font(.beach(.title2)).minimumScaleFactor(0.65).lineLimit(2)
                .accessibilityLabel("Recommended together").accessibilityAddTraits(.isHeader)
            let stacked = typeSize >= .xxLarge
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
            layout {
                show(Episode.samples[0], title: "Acquired")
                if !stacked {
                    HStack(spacing: 0) {
                        Circle().fill(PostcardColor.lightBaltic.color).frame(width: 9)
                        Rectangle().fill(Color.lagoon).frame(height: 2)
                        Circle().fill(PostcardColor.lightForest.color).frame(width: 9)
                    }.frame(width: 44, height: 105).accessibilityHidden(true).allowsHitTesting(false)
                }
                show(Episode.samples[7], title: "Dan Carlin’s Hardcore History")
            }
            Text("2 people recommended both shows")
                .font(.reading(typeSize.isAccessibilitySize ? .footnote : .body)).frame(maxWidth: .infinity)
            StudyLink(route: .evidence) {
                PrimaryLabel("See who recommended both", icon: "person.2")
            }
        }
        .padding(16)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 22))
    }

    private func show(_ episode: Episode, title: String) -> some View {
        StudyLink(route: .show(episode.show)) {
            VStack(spacing: 8) {
                Cover(episode: episode, size: 105)
                Text(title).font(.beach(.subheadline)).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("pair." + episode.id)
    }
}

private struct ShowTile: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let episode: Episode
    let size: CGFloat
    var body: some View {
        StudyLink(route: .show(episode.show)) {
            VStack(alignment: .leading, spacing: 0) {
                Cover(episode: episode, size: size)
                Text(episode.show).font(.beach(.subheadline))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).padding(.top, 9)
                Text(episode.category).font(.reading(.caption)).foregroundStyle(Color.mutedInk).padding(.top, 2)
            }.frame(width: typeSize.isAccessibilitySize ? max(size, 220) : size, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
        }.buttonStyle(.plain).accessibilityIdentifier("show." + episode.id)
    }
}

struct CatalogGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Demo.self) private var demo
    @State private var query = ""
    var body: some View {
        ScrollView {
            let shows = demo.shows.filter { query.isEmpty || $0.show.localizedCaseInsensitiveContains(query) || $0.category.localizedCaseInsensitiveContains(query) }
            if shows.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                LazyVGrid(columns: [.init(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 137), spacing: 14)], alignment: .center, spacing: 22) {
                    ForEach(shows) { episode in ShowTile(episode: episode, size: 137) }
                }.padding(18).frame(maxWidth: 920)
            }
        }.frame(maxWidth: .infinity).background(Color.sand).foregroundStyle(Color.ink)
            .navigationTitle("From Hacker News").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Shows and topics")
    }
}

struct EpisodeRow: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dynamicTypeSize) private var typeSize
    let episode: Episode
    var resume = false
    private var isPlaying: Bool { demo.current == episode && demo.playing }
    private var unavailable: Bool { demo.offline && !demo.isLocal(episode) }
    private var remaining: String {
        let mins = demo.remaining(episode)
        let length = mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins) min"
        return mins == 0 ? "Played" : length + ((demo.progress[episode.id] ?? 0) > 0 ? " left" : "")
    }

    var body: some View {
        HStack(spacing: 0) {
            StudyLink(route: .episode(episode)) {
                HStack(spacing: 13) {
                    if !typeSize.isAccessibilitySize { Cover(episode: episode, size: 70) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(episode.show).font(.beach(.caption)).foregroundStyle(Color.lagoon)
                        Text(episode.title).font(.beach(.headline)).foregroundStyle(Color.ink)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        HStack(spacing: 4) {
                            if demo.isLocal(episode) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.verified)
                                    .accessibilityLabel("Downloaded")
                            }
                            Text("\(demo.isLocal(episode) ? episode.date : "Listing only") · \(remaining)")
                        }.font(.reading(.caption)).foregroundStyle(Color.mutedInk)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.accessibilityIdentifier("episode." + episode.id)
            Button {
                if demo.current == episode { demo.togglePlayback() } else { demo.play(episode) }
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : unavailable ? "wifi.slash" : "play.fill").font(.system(size: 14,weight: .bold))
                    .foregroundStyle(Color.lagoon)
                    .frame(width: 36, height: 36).background(Color.seaGlass, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel((isPlaying ? "Pause " : unavailable ? "Download options for " : resume ? "Resume " : "Play ") + episode.title)
            EpisodeMenu(episode: episode)
        }.buttonStyle(.plain).foregroundStyle(Color.ink)
    }
}

struct EpisodeMenu: View {
    @Environment(Demo.self) private var demo
    let episode: Episode
    @State private var adding = false

    var body: some View {
        Menu {
            Button { demo.toggleSave(episode) } label: {
                Label(demo.saved.contains(episode.id) ? "Remove from Saved" : "Save episode", systemImage: demo.saved.contains(episode.id) ? "bookmark.slash" : "bookmark")
            }
            Button { adding = true } label: { Label("Add to playlist", systemImage: "text.badge.plus") }
            Button {
                demo.queue.removeAll { $0 == episode }; demo.queue.insert(episode, at: 0)
            } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button {
                demo.queue.removeAll { $0 == episode }; demo.queue.append(episode)
            } label: { Label("Play last", systemImage: "text.append") }
            Button { demo.progress[episode.id] = demo.progress[episode.id] == 1 ? 0 : 1 } label: {
                Label(demo.progress[episode.id] == 1 ? "Mark unplayed" : "Mark played", systemImage: "checkmark.circle")
            }
            Button { demo.toggleDownload(episode) } label: {
                Label(demo.isLocal(episode) ? "Remove download" : "Download episode", systemImage: demo.isLocal(episode) ? "trash" : "arrow.down.circle")
            }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("More actions for " + episode.title)
            .sheet(isPresented: $adding) { AddToPlaylist(episode: episode) }
    }
}
