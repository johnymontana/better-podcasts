import SwiftUI

@main
struct RelatedPodcastsDesignApp: App {
    @State private var demo = Demo()
    var body: some Scene {
        WindowGroup {
            Shell()
                .tint(.lagoon)
                .environment(demo)
        }
    }
}

private struct Shell: View {
    @Environment(Demo.self) private var demo
    @State private var tab = 0
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings = false
    @State private var previewPath = NavigationPath()

    var body: some View {
        @Bindable var demo = demo
        TabView(selection: $tab) {
            NavigationStack(path: $previewPath) {
                DiscoverScreen(settings: $settings).demoDestinations()
            }.tabItem { Label("Discover", systemImage: "safari") }.tag(0)
            NavigationStack { LibraryScreen().demoDestinations() }
                .tabItem { Label("Library", systemImage: "books.vertical") }.tag(1)
            NavigationStack { OfflineScreen().demoDestinations() }
                .tabItem { Label("Offline", systemImage: "arrow.down.circle") }.tag(2)
            NavigationStack { SearchScreen().demoDestinations() }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(3)
        }
        .modifier(PlayerAccessory())
        .sheet(isPresented: $demo.showPlayer) { PlayerScreen() }
        .sheet(isPresented: $demo.showMix) { MixBuilder() }
        .sheet(isPresented: $settings) { SettingsScreen() }
        .alert(item: $demo.missing) { episode in
            Alert(title: Text("Not downloaded"), message: Text("“\(episode.title)” needs a connection. Your place is saved. Turn off Offline mode to download it."),
                  primaryButton: .default(Text("Turn off and download")) {
                    demo.offline = false
                    demo.downloads.insert(episode.id)
                  }, secondaryButton: .cancel(Text("Stay offline")))
        }
        .onChange(of: demo.offline) {
            if demo.offline && !demo.isLocal(demo.current) { demo.playing = false }
        }
        .task(id: demo.playing && phase == .active) {
            while !Task.isCancelled && demo.playing && phase == .active {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                demo.tick()
            }
        }
        .onAppear {
            // Stable entry points for design review and screenshots.
            switch UserDefaults.standard.string(forKey: "preview") {
            case "library": tab = 1
            case "offline": tab = 2
            case "search": tab = 3
            case "player": demo.showPlayer = true
            case "mix": demo.showMix = true
            case "show": previewPath.append(ShowLink(name: "Acquired"))
            case "episode": previewPath.append(demo.current)
            case "thread": previewPath.append(Preview.thread)
            case "transcript": previewPath.append(Preview.transcript)
            default: break
            }
        }
    }
}

private enum Preview: Hashable { case thread, transcript }

extension View {
    func demoDestinations() -> some View {
        self.navigationDestination(for: Episode.self) { EpisodeScreen(episode: $0) }
            .navigationDestination(for: ShowLink.self) { ShowScreen(name: $0.name) }
            .navigationDestination(for: Preview.self) { route in
                switch route {
                case .thread: DiscussionScreen(name: "Acquired")
                case .transcript: TranscriptScreen(episode: Episode.samples[0])
                }
            }
    }
}

private struct PlayerAccessory: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.tabViewBottomAccessory { MiniPlayer() }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayer().padding(.vertical, 6).background(.regularMaterial)
            }
        }
    }
}

private struct MiniPlayer: View {
    @Environment(Demo.self) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 3) {
            Button { demo.showPlayer = true } label: {
                HStack(spacing: 11) {
                    Cover(episode: demo.current, size: 37)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(demo.current.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if !typeSize.isAccessibilitySize {
                            Text(demo.current.show).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle()).frame(minHeight: 44)
            }.accessibilityLabel("Now playing, \(demo.current.title), \(demo.current.show)")
                .accessibilityIdentifier("mini.open")
            Button { demo.togglePlayback() } label: {
                Image(systemName: demo.playing ? "pause.fill" : "play.fill")
                    .font(.title3).contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(demo.playing ? "Pause" : "Play")
            Button {
                demo.seek((demo.progress[demo.current.id] ?? 0) + 30 / Double(demo.current.minutes * 60))
            } label: {
                Image(systemName: "goforward.30").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("Forward 30 seconds")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(maxWidth: 720)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: demo.playing)
    }
}

struct SettingsScreen: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        @Bindable var demo = demo
        NavigationStack {
            Form {
                Section {
                    Toggle("Offline mode", systemImage: "airplane", isOn: $demo.offline)
                    Toggle("On-device answers", systemImage: "sparkles", isOn: $demo.intelligence)
                } footer: {
                    Text("Turn off answers to try search without Apple Intelligence. Offline mode limits playback to downloaded episodes.")
                }
                Section("About this preview") {
                    Text("Better Podcasts").font(.beach(.title2))
                    Text("A design study with 12 shows from Ask HN. Listings, playback, downloads, transcripts and local answers use sample data. Changes reset on relaunch.")
                    NavigationLink("Colors and typography") { ThemeGuide() }
                }
            }.scrollContentBackground(.hidden).background(Color.sand)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ThemeGuide: View {
    private let colors: [(String, Color)] = [
        ("Deep sea",.ink),("Lagoon",.lagoon),("Sea glass",.seaGlass),("Coral",.coral),
        ("Sunset",.sun),("Sand",.sand),("Foam",.foam),("Driftwood",.mutedInk)
    ]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CoastArt().frame(height: 148).clipShape(RoundedRectangle(cornerRadius: 20))
                Text("Postcard").font(.beach(.largeTitle))
                Text("New York · Titles and section headings").font(.headline)
                Text("San Francisco · Descriptions, controls and captions use the system text styles.").font(.body)
                Text("01:25  /  02:58").font(.caption.monospacedDigit())
                LazyVGrid(columns: [.init(.adaptive(minimum: 120))], spacing: 14) {
                    ForEach(colors, id: \.0) { name, color in
                        VStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 14).fill(color).frame(height: 66)
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.ink.opacity(0.15)))
                            Text(name).font(.subheadline.bold())
                        }
                    }
                }
            }.foregroundStyle(Color.ink).frame(maxWidth: 670).padding(20)
        }.frame(maxWidth: .infinity).background(Color.sand).navigationTitle("Design theme")
    }
}
