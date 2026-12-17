import SwiftUI

@main
struct RelatedPodcastsDesignApp: App {
    @State private var demo = Demo()
    private let preferences = ProcessInfo.processInfo.environment["BP_TEST_LIBRARY"]
        .flatMap(UserDefaults.init(suiteName:)) ?? .standard
    var body: some Scene {
        WindowGroup {
            Shell()
                .modifier(PostcardStyle())
                .environment(demo)
                .defaultAppStorage(preferences)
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
        .environment(\.showsArchie, !settings && !demo.showPlayer && !demo.showMix)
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
            case "settings": settings = true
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
                        Text(demo.current.title).font(.beach(.subheadline)).lineLimit(1)
                        if !typeSize.isAccessibilitySize {
                            Text(demo.current.show).font(.reading(.caption)).foregroundStyle(.secondary).lineLimit(1)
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
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        @Bindable var demo = demo
        NavigationStack {
            Form {
                Section {
                    AppearancePicker()
                    NavigationLink("Colors and typography") { ThemeGuide() }
                }
                Section {
                    Toggle("Offline mode", systemImage: "airplane", isOn: $demo.offline).tint(nil)
                    Toggle("On-device answers", systemImage: "sparkles", isOn: $demo.intelligence).tint(nil)
                } footer: {
                    Text("Turn off answers to try search without Apple Intelligence. Offline mode limits playback to downloaded episodes.")
                        .font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
                }
                Section("About") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Related Podcasts • Design").font(.beach(.title2))
                        Text("Version \(version)").foregroundStyle(Color.mutedInk)
                    }
                    Text("Postcard previews 12 shows from Ask HN. Listings, playback, downloads, transcripts and answers use sample data. Relaunching resets this sample library and keeps your appearance.")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Powered by Relate").font(.beach(.headline))
                        Text("Relate connects shows, episodes and recommendations on this device.")
                    }
                }
                .font(.reading()).foregroundStyle(Color.ink)
            }.scrollContentBackground(.hidden).background(Color.sand)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ThemeGuide: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Postcard").font(.beach(.largeTitle)).accessibilityAddTraits(.isHeader)
                Text("Public Sans Bold").font(.beach(.title2))
                Text("Public Sans Regular scales with your text size. Café 東京 مرحبا 🎧")
                    .font(.reading())
                Text("Fira Code Regular").font(.code(.subheadline))
                ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                    sample(scheme == .light ? "Light" : "Dark")
                        .environment(\.colorScheme, scheme)
                }
            }
            .foregroundStyle(Color.ink).frame(maxWidth: 670, alignment: .leading).padding(20)
        }
        .frame(maxWidth: .infinity).background(Color.sand)
        .navigationTitle("Colors and typography").navigationBarTitleDisplayMode(.inline)
    }

    private func sample(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(name).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
            Horizon()
            VStack(alignment: .leading, spacing: 12) {
                Text("HN 50877348").font(.code()).foregroundStyle(Color.lagoon)
                Text("12:40").font(.code(.subheadline)).foregroundStyle(Color.mutedInk)
                    .accessibilityLabel("12 minutes and 40 seconds")
                Label("Downloaded", systemImage: "checkmark.circle.fill")
                    .font(.reading()).foregroundStyle(Color.verified)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.foam, in: RoundedRectangle(cornerRadius: 16))
            PrimaryLabel("Play", icon: "play.fill")
                .accessibilityLabel("Primary action example, Play")
        }
        .foregroundStyle(Color.ink)
        .padding(16)
        .background(Color.sand, in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).stroke(Color.mutedInk).allowsHitTesting(false) }
    }
}
