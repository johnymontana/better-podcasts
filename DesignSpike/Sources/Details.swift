import SwiftUI

struct ShowScreen: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    @State private var localOnly = false

    private var following: Bool { demo.follows.contains(name) }
    private var episodes: [Episode] { demo.showEpisodes(name) }
    private var visible: [Episode] { episodes.filter { !localOnly || demo.isLocal($0) } }

    var body: some View {
        DetailPage(title: "Show") {
            if let first = episodes.first {
                let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) :
                    AnyLayout(HStackLayout(alignment: .center, spacing: 18))
                layout {
                    Cover(episode: first, size: 116).shadow(color: .black.opacity(0.1), radius: 9, y: 5)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(first.category.uppercased()).font(.beach(.caption)).tracking(1.2).foregroundStyle(Color.lagoon)
                        Text(name).font(.beach(.title)).accessibilityAddTraits(.isHeader)
                        Text(first.author).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                    }.fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { demo.toggleFollow(name) }
                } label: {
                    PrimaryLabel(following ? "Following" : "Follow show", icon: following ? "checkmark" : "plus")
                }.accessibilityHint(following ? "Unfollow this show" : "Add this show to Library")
            }
            if let source = Sources.forShow(name) { SourceLink(source: source) }
            VStack(alignment: .leading, spacing: 14) {
                Text("Episodes").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                Picker("Available episodes", selection: $localOnly) {
                    Text("All episodes").tag(false)
                    Text("On this device").tag(true)
                }.pickerStyle(.segmented)
                ForEach(visible) { EpisodeRow(episode: $0) }
                if visible.isEmpty {
                    Text("No downloads yet. Switch to All episodes to choose what to take with you.")
                        .foregroundStyle(Color.mutedInk)
                }
            }
            if let other = partner {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Also recommended").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    RelatedShow(episode: other)
                    StudyLink(route: .evidence) {
                        Label("See who recommended both", systemImage: "person.2")
                            .font(.beach(.subheadline)).frame(minHeight: 44)
                    }.foregroundStyle(Color.lagoon)
                }
            }
        }
    }

    private var partner: Episode? {
        guard Sources.forShow(name)?.post == 50876509 else { return nil }
        return demo.shows.first { $0.show != name && Sources.forShow($0.show)?.post == 50876509 }
    }
}

struct EpisodeScreen: View {
    @Environment(Demo.self) private var demo
    let episode: Episode
    @State private var localOnly = false
    private var active: Bool { demo.current == episode && demo.playing }
    private var local: Bool { demo.isLocal(episode) }
    private var saved: Bool { demo.saved.contains(episode.id) }
    private var playLabel: String {
        if active { return "Pause" }
        if demo.offline && !local { return "Unavailable offline" }
        let progress = demo.progress[episode.id] ?? 0
        return progress > 0 && progress < 1 ? "Resume" : "Play"
    }

    var body: some View {
        DetailPage(title: "Episode") {
            VStack(spacing: 12) {
                Cover(episode: episode, size: 156).shadow(color: .black.opacity(0.14), radius: 12, y: 6)
                Text(episode.title).font(.beach(.title)).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                StudyLink(route: .show(episode.show)) {
                    HStack(spacing: 5) {
                        Text(episode.show)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                }.font(.beach(.headline)).foregroundStyle(Color.lagoon).frame(minHeight: 44).padding(.vertical, -8)
                Text("\(episode.date)  ·  \(episode.minutes) min  ·  \(local ? "Downloaded" : "\(episode.mb) MB")")
                    .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
            }.frame(maxWidth: .infinity)
            HStack(spacing: 10) {
                Button {
                    if active { demo.togglePlayback() } else { demo.play(episode) }
                } label: { PrimaryLabel(playLabel, icon: active ? "pause.fill" : "play.fill") }
                action(saved ? "Remove bookmark" : "Bookmark", saved ? "bookmark.fill" : "bookmark") {
                    demo.toggleSave(episode)
                }
                action(local ? "Remove download" : "Download", local ? "checkmark.circle.fill" : "arrow.down.circle") {
                    demo.toggleDownload(episode)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(episode.summary).lineSpacing(3)
                StudyLink(route: .transcript(episode, "")) {
                    Label("Transcript", systemImage: "text.alignleft").font(.beach(.headline)).frame(minHeight: 44)
                }.foregroundStyle(Color.lagoon)
            }
            if let source = Sources.forShow(episode.show) { SourceLink(source: source) }
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("More like this").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    Text(reason).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                    Toggle("On this device", isOn: $localOnly).tint(nil)
                    let matches = suggestions.filter { !localOnly || demo.isLocal($0) }
                    ForEach(matches) { EpisodeRow(episode: $0) }
                    if matches.isEmpty { Text("No matching downloads.").foregroundStyle(Color.mutedInk) }
                }
            }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EpisodeMenu(episode: episode) } }
    }

    private func action(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).font(.title3).frame(width: 48, height: 48)
                .foregroundStyle(Color.lagoon).background(Color.seaGlass, in: Circle())
        }.accessibilityLabel(title)
    }

    private var sea: Set<String> { ["beach", "tide", "maps", "port", "sea"] }
    private var reason: String {
        sea.contains(episode.id) ? "Shared theme · Life along the coast" : "More in \(episode.category)"
    }
    private var suggestions: [Episode] {
        Array(demo.episodes.filter {
            $0 != episode && (sea.contains(episode.id) ? sea.contains($0.id) : $0.category == episode.category)
        }.prefix(3))
    }
}

private struct SourceLink: View {
    let source: Sources
    var body: some View {
        StudyLink(route: .thread(source.name)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("From Hacker News", systemImage: "bubble.left.and.bubble.right.fill").font(.beach(.subheadline))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }.foregroundStyle(Color.lagoon)
                Text(source.excerpt).foregroundStyle(Color.ink).lineSpacing(2)
                Text("HN \(String(source.post)) · Read discussion").font(.code())
                    .foregroundStyle(Color.mutedInk)
            }.padding(17).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(.plain)
    }
}

struct MentionedEpisodes: View {
    var body: some View {
        DetailPage(title: "Episodes mentioned on HN") {
            Label("Confirmed mention", systemImage: "quote.bubble").font(.beach(.title2))
            EpisodeRow(episode: Episode.samples[0])
            PostLink(id: 50877348, title: "Source")
            Label("Possible matches", systemImage: "questionmark.circle").font(.beach(.title2))
            Text("An uncertain reference stays separate from confirmed mentions. No possible listings in this sample.")
                .foregroundStyle(Color.mutedInk)
        }
    }
}

struct PairEvidence: View {
    var body: some View {
        DetailPage(title: "Recommended together") {
            Text("Acquired and Dan Carlin’s Hardcore History").font(.beach(.title))
                .accessibilityAddTraits(.isHeader)
            Text("2 people recommended both shows. Open their posts to see the discussion.")
            PostLink(id: 50877348, title: "Contributor 7")
            Divider()
            PostLink(id: 50876509, title: "Contributor 2")
        }
    }
}

private struct PostLink: View {
    let id: Int
    let title: String

    var body: some View {
        StudyLink(route: .post(id)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.beach(.headline))
                Text("HN \(String(id))").font(.code())
            }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }
        .accessibilityIdentifier("post.\(id)")
    }
}

// Only the two positive pairs contribute. A reply has its own position, never an inferred vote.
struct PostScreen: View {
    let id: Int

    var body: some View {
        DetailPage(title: "Hacker News") {
            Text("HN \(String(id))").font(.code(.headline)).accessibilityAddTraits(.isHeader)
            Text("Comment text withheld. These links use the local discussion snapshot.")
                .foregroundStyle(Color.mutedInk)
            if id == 50880627 {
                Text("Reply by contributor 8").font(.beach(.title2))
                PostLink(id: 50877348, title: "Parent post")
            } else {
                Text(id == 50877348 ? "Contributor 7 recommended" : "Contributor 2 recommended")
                    .font(.beach(.title2))
                RelatedShow(episode: Episode.samples[0])
                RelatedShow(episode: Episode.samples[7])
                if id == 50877348 {
                    PostLink(id: 50880627, title: "Reply by contributor 8")
                    PostLink(id: 50876509, title: "Parent post")
                    Text("Confirmed episode mention").font(.beach(.headline))
                    EpisodeRow(episode: Episode.samples[0])
                } else {
                    PostLink(id: 50877348, title: "Reply by contributor 7")
                }
            }
        }
    }
}

struct DiscussionScreen: View {
    @Environment(Demo.self) private var demo
    let name: String

    var body: some View {
        DetailPage(title: "Hacker News") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ask HN: Best podcasts of 2026?").font(.beach(.title)).accessibilityAddTraits(.isHeader)
                Text("Discussion highlights · Paraphrased").font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
            }
            if let source = Sources.forShow(name) {
                comment(source.handle, source.post, source.excerpt)
                if source.post == 50876509 {
                    PostLink(id: 50877348, title: "Open post and replies")
                    VStack(alignment: .leading, spacing: 16) {
                        comment("joebates", 50877348, "The Visa episode got this listener hooked on Acquired. For Hardcore History, it was the series about the Mongols.")
                        if let visa = demo.episodes.first(where: { $0.id == "visa" }) { EpisodeRow(episode: visa) }
                        Divider()
                        comment("wilkystyle", 50876656, "Highlights Blueprint for Armageddon, a long Hardcore History series on the First World War.")
                    }
                    .padding(.leading, 20)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.lagoon.opacity(0.28)).frame(width: 3)
                    }
                }
                VStack(alignment: .leading, spacing: 15) {
                    Text("Shows mentioned").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    ForEach(demo.shows.filter { Sources.forShow($0.show)?.post == source.post }) { item in
                        RelatedShow(episode: item)
                    }
                }
            }
        }
    }

    private func comment(_ author: String, _ id: Int, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("@\(author)").font(.beach(.subheadline)).foregroundStyle(Color.lagoon)
                Spacer()
                if let url = URL(string: "https://news.ycombinator.com/item?id=\(id)") {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }.accessibilityLabel("Share source link for \(author)")
                }
            }
            Text(text).lineSpacing(3)
        }
    }
}

private struct RelatedShow: View {
    let episode: Episode
    var body: some View {
        StudyLink(route: .show(episode.show)) {
            HStack(spacing: 14) {
                Cover(episode: episode, size: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.show).font(.beach(.headline))
                    Text(episode.author).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.mutedInk)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct DetailPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content }
                .foregroundStyle(Color.ink)
                .frame(maxWidth: 660, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 20)
                .frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
