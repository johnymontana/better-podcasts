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
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var columns = NavigationSplitViewVisibility.all

    private var foreground: Bool {
        !demo.showSettings && !demo.showPlayer && !demo.showMix && demo.missing == nil
    }

    var body: some View {
        @Bindable var demo = demo
        GeometryReader { proxy in
            if sizeClass == .regular && proxy.size.width >= 760 {
                split
                    .onChange(of: proxy.size.width >= 1050 && !typeSize.isAccessibilitySize, initial: true) { _, wide in
                        columns = wide ? .all : .doubleColumn
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if demo.hasPlayer { InsetPlayer() }
                    }
            } else {
                TabView(selection: $demo.destination) {
                    ForEach(Destination.allCases) { tab in
                        NavigationStack(path: $demo[path: tab]) {
                            root(tab).toolbar(.hidden, for: .navigationBar).demoDestinations()
                        }
                        .tabItem { Label(tab.rawValue, systemImage: tab.symbol) }.tag(tab)
                    }
                }
                .modifier(PlayerAccessory())
            }
        }
        .environment(\.showsArchie, foreground)
        .accessibilityHidden(!foreground)
        .sheet(isPresented: $demo.showPlayer) { PlayerScreen() }
        .sheet(isPresented: $demo.showMix) { MixBuilder() }
        .sheet(isPresented: $demo.showSettings) { SettingsScreen() }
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
    }

    private var split: some View {
        @Bindable var demo = demo
        let tab = demo.destination
        return NavigationSplitView(columnVisibility: $columns) {
            List {
                ForEach(Destination.allCases) { item in
                    Button { demo.destination = item } label: {
                        Label(item.rawValue, systemImage: item.symbol).frame(minHeight: 44)
                    }
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 16).fill(tab == item ? Color.foam : Color.clear)
                    )
                }
                Section("Shortcuts") {
                    Button("Offline", systemImage: "arrow.down.circle") { demo.push(.offline) }
                        .frame(minHeight: 44)
                    Button("Up Next", systemImage: "text.line.first.and.arrowtriangle.forward") { demo.push(.queue) }
                        .frame(minHeight: 44)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: typeSize.isAccessibilitySize ? 360 : 235, max: 380)
        } content: {
            root(tab)
                .id(tab)
                .environment(\.detailOrigin, tab)
                .navigationSplitViewColumnWidth(min: 330, ideal: 406, max: 520)
        } detail: {
            NavigationStack(path: $demo[path: tab]) {
                ContentUnavailableView("Choose an item in \(tab.rawValue)", systemImage: tab.symbol)
                    .background(Color.sand.ignoresSafeArea())
                    .demoDestinations()
            }
            .id(tab)
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func root(_ tab: Destination) -> some View {
        @Bindable var demo = demo
        return Group {
            switch tab {
            case .home: HomeScreen(settings: $demo.showSettings)
            case .discover: DiscoverScreen(settings: $demo.showSettings)
            case .library: LibraryScreen()
            case .search: SearchScreen()
            }
        }
        .environment(\.showsArchie, foreground && demo.paths[tab, default: []].isEmpty)
    }
}

extension EnvironmentValues {
    @Entry var detailOrigin: Destination?
}

// A tap in the middle column replaces the selection. Descendants and compact
// tabs use native pushes on the same per-destination path.
struct StudyLink<Label: View>: View {
    @Environment(\.detailOrigin) private var origin
    @Environment(Demo.self) private var demo
    let route: Route
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let origin {
            Button { demo.paths[origin] = [route] } label: { label() }
        } else {
            NavigationLink(value: route, label: label)
        }
    }
}

extension View {
    func demoDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .catalog: CatalogGrid()
            case .mentions: MentionedEpisodes()
            case let .episode(item): EpisodeScreen(episode: item)
            case let .show(name): ShowScreen(name: name)
            case .evidence: PairEvidence()
            case let .thread(name): DiscussionScreen(name: name)
            case let .post(id): PostScreen(id: id)
            case let .transcript(item, query): TranscriptScreen(episode: item, query: query)
            case .offline: OfflineScreen()
            case .queue: QueueScreen()
            case .history: LibraryEpisodes(history: true)
            case .saved: LibraryEpisodes(history: false)
            case let .playlist(id): PlaylistDetail(id: id)
            case let .guests(local): GuestScreen(localOnly: local)
            }
        }
    }
}

private struct PlayerAccessory: ViewModifier {
    @Environment(Demo.self) private var demo

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: demo.hasPlayer) { MiniPlayer() }
        } else if #available(iOS 26, *) {
            content.tabViewBottomAccessory { if demo.hasPlayer { MiniPlayer() } }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if demo.hasPlayer { InsetPlayer() }
            }
        }
    }
}

private struct InsetPlayer: View {
    var body: some View {
        MiniPlayer().frame(maxWidth: .infinity).padding(.vertical, 6).background(.regularMaterial)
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
                }.frame(minHeight: 44).contentShape(Rectangle())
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
                    Text("Answers are optional examples. Search works with answers off. Offline mode limits playback to downloaded episodes.")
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
