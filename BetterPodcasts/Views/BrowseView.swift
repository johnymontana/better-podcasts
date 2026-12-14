import SwiftUI

struct BrowseView: View {
    @Environment(AppModel.self) private var app
    @State private var category = "All"
    @State private var settings = false
    @State private var alphabetical = false
    @State private var listMode = false
    @State private var page = 0
    @ScaledMetric(relativeTo: .subheadline) private var cardHeight = 210.0
    @Environment(\.dynamicTypeSize) private var typeSize

    private var categories: [String] {
        let preferred = ["All", "Technology", "History", "Science", "Business"]
        return preferred + Set(app.catalog.map(\.category)).subtracting(preferred).sorted()
    }

    private var filtered: [Podcast] {
        let result = app.catalog.filter { category == "All" || $0.category == category }
        if alphabetical { return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
        // Rotate between topics in the initial rows, then follow the discussion.
        let picks = ["Acquired", "Hard Fork", "Radiolab", "Darknet Diaries", "The Rest Is History",
                     "Search Engine", "Planet Money", "The Vergecast", "Philosophize This!",
                     "Dwarkesh Podcast", "Strong Songs", "Fall of Civilizations", "Hacked", "Odd Lots", "Cheeky Pint"]
        return result.sorted { a, b in
            let first = picks.firstIndex(of: a.title) ?? picks.count
            let second = picks.firstIndex(of: b.title) ?? picks.count
            if first == second { return a.commentID < b.commentID }
            return first < second
        }
    }

    private var highlights: [Podcast] {
        ["99% Invisible", "Acquired", "Darknet Diaries", "The Rest Is History", "Odd Lots"].compactMap { title in
            app.catalog.first { $0.title == title }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
                if let message = app.snapshotError {
                    Text(message).font(.subheadline)
                    Button("Try again") { Task { await app.prepareSnapshot() } }.padding(.bottom, 12)
                } else if let snapshot = app.snapshot {
                    Text("Episode snapshot · \(snapshot.captured)")
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom, 12)
                } else if app.preparingSnapshot {
                    ProgressView("Preparing episode listings…").padding(.bottom, 12)
                }
                if !highlights.isEmpty {
                    TabView(selection: $page) {
                        ForEach(Array(highlights.enumerated()), id: \.element.id) { index, show in
                            Spotlight(show: show).padding(.horizontal, 20).tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: max(210, cardHeight))
                    HStack(spacing: 6) {
                        ForEach(highlights.indices, id: \.self) { index in
                            Capsule().fill(index == page ? Color.lagoon : Color.primary.opacity(0.16))
                                .frame(width: index == page ? 19 : 6, height: 6)
                        }
                    }.padding(.top, 13).padding(.bottom, 18).accessibilityHidden(true)
                }
                results
            }
            .frame(maxWidth: 850)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $settings) { SettingsView() }
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        HStack(alignment: .top) {
            Text("Better\n*Podcasts*").font(.beach(.largeTitle))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { settings = true } label: {
                CircleIcon(name: "gearshape")
            }.buttonStyle(.plain).accessibilityLabel("Settings")
        }
    }

    private var results: some View {
        let shows = filtered
        return VStack(spacing: 16) {
            HStack(alignment: .center, spacing: 8) {
                Text("Explore shows").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                Text(shows.count.formatted()).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Menu {
                    Picker("Sort by", selection: $alphabetical) {
                        Text("Featured").tag(false)
                        Text("Title").tag(true)
                    }
                    Picker("Layout", selection: $listMode) {
                        Label("Grid", systemImage: "square.grid.2x2").tag(false)
                        Label("List", systemImage: "list.bullet").tag(true)
                    }
                    Divider()
                    Link("View Ask HN discussion", destination: URL(string: "https://news.ycombinator.com/item?id=50876124")!)
                } label: {
                    Image(systemName: "slider.horizontal.3").font(.headline)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                }.foregroundStyle(Color.ink).accessibilityLabel("Sort and layout")
            }.padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { topic in
                        let selected = category == topic
                        Button {
                            category = topic
                        } label: {
                            Text(topic).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).frame(minHeight: 44)
                                .foregroundStyle(selected ? Color.white : Color.ink)
                                .background(selected ? Color.action : Color.seaGlass, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.horizontal, 20)
            }
            if shows.isEmpty {
                ContentUnavailableView("No shows in this topic", systemImage: "square.grid.2x2")
            } else if listMode || typeSize.isAccessibilitySize {
                LazyVStack(spacing: 15) {
                    ForEach(shows) { ShowLink(show: $0) }
                }.padding(.horizontal, 20)
            } else {
                ShowGrid(shows: shows).padding(.horizontal, 20)
            }
        }.padding(.bottom, 24)
    }
}

private struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("About") {
                    Text("Better Podcasts").font(.beach(.title2))
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        LabeledContent("Version", value: version)
                    }
                }
                Section("Catalog") {
                    Text("\(app.catalog.count) shows")
                    Text("The catalog comes from Ask HN. Open a show for saved listings and publisher updates.")
                        .foregroundStyle(Color.mutedInk)
                }
            }
            .scrollContentBackground(.hidden).background(Color.sand)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""

    private var matches: [Podcast] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return app.catalog.filter {
            term.isEmpty || $0.title.localizedStandardContains(term) || $0.author.localizedStandardContains(term)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostcardTitle(title: "Search")
                SearchField(text: $query, prompt: "Shows or creators")
                let shows = matches
                if shows.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    LazyVStack(spacing: 16) {
                        ForEach(shows) { ShowLink(show: $0) }
                    }
                }
            }
            .padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct ShowGrid: View {
    let shows: [Podcast]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 14, alignment: .top)], alignment: .leading, spacing: 21) {
            ForEach(shows) { show in
                NavigationLink(value: show) {
                    VStack(alignment: .leading, spacing: 0) {
                        Cover(show: show).padding(.bottom, 8)
                        Text(show.title).font(.subheadline.weight(.semibold)).tracking(-0.25)
                            .lineLimit(1)
                        Text(show.category).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .padding(.top, 2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).contextMenu { FollowButton(show: show) }
            }
        }
    }
}

struct ShowLink: View {
    let show: Podcast

    var body: some View {
        NavigationLink(value: show) {
            HStack(spacing: 14) {
                Cover(show: show, radius: 10).frame(width: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(show.title).font(.headline)
                    Text(show.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).contextMenu { FollowButton(show: show) }
    }
}

private struct Spotlight: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var app
    let show: Podcast

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width * 0.38, 158)
            ZStack(alignment: .leading) {
                Color.foam
                Canvas { context, bounds in
                    let center = CGPoint(x: bounds.width - size * 0.53, y: bounds.height * 0.5)
                    for i in 0..<45 {
                        let radius = size * 0.51 + CGFloat(i) * 4.8
                        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                        context.stroke(Path(ellipseIn: rect),
                                       with: .color(Color.lagoon.opacity(max(0, 0.24 - Double(i) * 0.007))), lineWidth: 0.75)
                    }
                }
                NavigationLink(value: show) {
                    HStack {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkle").font(.system(size: 13, weight: .bold))
                                Text("ASK HN PICK").font(.caption2.bold()).tracking(1.35)
                            }.foregroundStyle(Color.coral)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(show.title).font(.beach(.title2))
                                    .tracking(-0.75).lineLimit(2).minimumScaleFactor(0.72)
                                Text(show.author).font(.subheadline).foregroundStyle(Color.mutedInk)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.bottom, 58)
                        Spacer(minLength: 5)
                        if !typeSize.isAccessibilitySize {
                            Cover(show: show, radius: 12).frame(width: size)
                                .rotationEffect(.degrees(7))
                                .shadow(color: .black.opacity(0.2), radius: 10, x: -4, y: 10)
                        }
                    }.foregroundStyle(Color.ink).padding(.horizontal, 21)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { app.playLatest(show) } label: {
                    HStack(spacing: 8) {
                        if app.fetchingLatest == show.id {
                            ProgressView().tint(.white).controlSize(.small)
                            Text("Cancel")
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 12))
                            Text("Play latest")
                        }
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 17).frame(minHeight: 44).background(Color.action, in: Capsule())
                }
                .padding(.leading, 21).padding(.bottom, 23)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        }
    }
}
