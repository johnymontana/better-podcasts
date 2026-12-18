import SwiftUI

extension Library {
    var unfinished: [Episode] {
        history.filter { (records[$0.id]?.resumeAt ?? 0) > 0 }
    }

    var continueListening: [Episode] {
        let current = currentID.flatMap { records[$0]?.episode }
        var recent = current.map { [$0] } ?? []
        recent += unfinished.filter { $0.id != currentID }.prefix(3 - recent.count)
        return recent
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(ListeningNavigation.self) private var navigation

    var body: some View {
        @Bindable var navigation = navigation
        let recent = app.library.continueListening
        let pending = app.library.episodes(in: app.library.queue)
        GeometryReader { proxy in
            let inset = max(20, (proxy.size.width - 760) / 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HomeHeader(settings: $navigation.settings, inset: inset)
                        .background(Color.navy.ignoresSafeArea(edges: .top))
                        .padding(.bottom, 12)
                    if recent.isEmpty {
                        ShowShelf(origin: .home, inset: inset, width: proxy.size.width)
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Continue listening").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                            ForEach(recent) { EpisodeRow(episode: $0, onHome: true) }
                        }.padding(.horizontal, inset).padding(.bottom, 18)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        OfflineShortcut()
                        DestinationLink(value: LibraryRoute.playlist(app.library.queue.id)) {
                            HStack {
                                Text("Up Next").font(.beach(.title2))
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.bold())
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Up Next")
                        .accessibilityValue(pending.count.formatted())
                        if pending.isEmpty {
                            Text("Add an episode to start your queue.").foregroundStyle(Color.mutedInk)
                        }
                        ForEach(pending.prefix(3)) { EpisodeRow(episode: $0, onHome: true) }
                    }
                    .padding(.horizontal, inset)
                }
                .padding(.bottom, 32)
            }
            .accessibilityIdentifier("home.scroll")
        }
        .foregroundStyle(Color.ink)
        .buttonStyle(.plain)
        .background(Color.sand.ignoresSafeArea())
        .environment(\.cachedArtworkOnly, true)
    }
}

struct OfflineShortcut: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let count = app.downloads.verifiedCount
        let status = count == 0 ? "No audio downloaded" : "\(count) downloaded"
        DestinationLink(value: LibraryRoute.offline) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(Color.lagoon)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Offline").font(.beach(.headline))
                    Text(status).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.lagoon)
            }
            .multilineTextAlignment(.leading)
            .padding(16).background(Color.foam, in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Offline")
        .accessibilityValue(status)
        .accessibilityIdentifier("offline.open")
    }
}
