import SwiftUI

struct DiscoverScreen: View {
    @Binding var settings: Bool
    @Environment(Demo.self) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var topic = "All topics"
    @State private var downloadsOnly = false
    private var picks: [Episode] {
        demo.episodes.dropFirst().filter {
            (topic == "All topics" || $0.category == topic) && (!downloadsOnly || demo.isLocal($0))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = widthClass == .regular && proxy.size.width > 630
            let inset = max(20, (proxy.size.width - 870) / 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HomeHeader(settings: $settings, inset: inset).padding(.bottom, 12)
                    HStack {
                        Text("From Hacker News").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        NavigationLink {
                            CatalogGrid()
                        } label: {
                            HStack(spacing: 4) {
                                Text("See all")
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }
                            .font(.beach(.subheadline)).frame(minHeight: 44)
                        }.accessibilityLabel("See all shows")
                    }.padding(.horizontal, inset).padding(.bottom, 6)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(demo.shows) { item in
                                ShowTile(episode: item, size: wide ? 148 : min(140, max(110, proxy.size.width * 0.323)))
                            }
                        }.scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, inset, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                    .padding(.bottom, 19)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("New episodes").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                            Spacer()
                            Menu {
                                Picker("Topic", selection: $topic) {
                                    ForEach(["All topics"] + Set(demo.episodes.map(\.category)).sorted(), id: \.self) { Text($0) }
                                }
                                Toggle("On this device", isOn: $downloadsOnly)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(topic).font(.beach(.subheadline))
                                    Image(systemName: downloadsOnly ? "arrow.down.circle.fill" : "chevron.down")
                                        .font(.caption.bold())
                                }.frame(minHeight: 44)
                            }.accessibilityLabel("Filter episodes, \(topic)")
                        }.padding(.bottom, 4)
                        if picks.isEmpty {
                            ContentUnavailableView {
                                Label("No episodes match", systemImage: "line.3.horizontal.decrease.circle")
                            } actions: {
                                Button("Show all episodes") { topic = "All topics"; downloadsOnly = false }
                            }
                        }
                        LazyVStack(spacing: 12) {
                            ForEach(picks) { episode in
                                EpisodeRow(episode: episode)
                                Divider().padding(.leading, 83)
                            }
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: topic)
                    }.padding(.horizontal, inset)
                }.padding(.bottom, 32)
            }
            .foregroundStyle(Color.ink)
            .background(Color.sand.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

}

private struct ShowTile: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let episode: Episode
    let size: CGFloat
    var body: some View {
        NavigationLink(value: ShowLink(name: episode.show)) {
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

private struct CatalogGrid: View {
    @Environment(Demo.self) private var demo
    @State private var query = ""
    var body: some View {
        ScrollView {
            let shows = demo.shows.filter { query.isEmpty || $0.show.localizedCaseInsensitiveContains(query) || $0.category.localizedCaseInsensitiveContains(query) }
            if shows.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                LazyVGrid(columns: [.init(.adaptive(minimum: 137), spacing: 14)], alignment: .center, spacing: 22) {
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
    private var isPlaying: Bool { demo.current == episode && demo.playing }
    private var remaining: String {
        let mins = demo.remaining(episode)
        let length = mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins) min"
        return mins == 0 ? "Played" : length + ((demo.progress[episode.id] ?? 0) > 0 ? " left" : "")
    }

    var body: some View {
        HStack(spacing: 0) {
            NavigationLink(value: episode) {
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
                            Text("\(episode.date) · \(remaining)")
                        }.font(.reading(.caption)).foregroundStyle(Color.mutedInk)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.accessibilityIdentifier("episode." + episode.id)
            Button {
                if demo.current == episode { demo.togglePlayback() } else { demo.play(episode) }
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: 14,weight: .bold))
                    .foregroundStyle(Color.lagoon)
                    .frame(width: 36, height: 36).background(Color.seaGlass, in: Circle())
                    .frame(width: 44, height: 44)
            }.accessibilityLabel((isPlaying ? "Pause " : "Play ") + episode.title)
            EpisodeMenu(episode: episode).frame(width: 32)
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
