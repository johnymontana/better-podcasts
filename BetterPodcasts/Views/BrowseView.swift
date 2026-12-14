import SwiftUI

struct BrowseView: View {
    @Environment(AppModel.self) private var app
    @State private var category = "All"
    @State private var query = ""
    @State private var searching = false
    @State private var alphabetical = false
    @State private var listMode = false
    @State private var page = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    private var categories: [String] {
        let preferred = ["All", "Technology", "History", "Science", "Business"]
        return preferred + Set(app.catalog.map(\.category)).subtracting(preferred).sorted()
    }

    private var filtered: [Podcast] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let result = app.catalog.filter {
            (category == "All" || $0.category == category) &&
            (text.isEmpty || $0.title.localizedStandardContains(text) || $0.author.localizedStandardContains(text))
        }
        if alphabetical || searching { return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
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
                if !searching, !highlights.isEmpty {
                    TabView(selection: $page) {
                        ForEach(Array(highlights.enumerated()), id: \.element.id) { index, show in
                            Spotlight(show: show).padding(.horizontal, 20).tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: typeSize.isAccessibilitySize ? 258 : 200)
                    HStack(spacing: 6) {
                        ForEach(highlights.indices, id: \.self) { index in
                            Capsule().fill(index == page ? Color.signal : Color.primary.opacity(0.16))
                                .frame(width: index == page ? 19 : 6, height: 6)
                        }
                    }.padding(.top, 13).padding(.bottom, 18).accessibilityHidden(true)
                }
                results
            }
            .frame(maxWidth: 850)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        HStack(spacing: 11) {
            if searching {
                SearchField(text: $query, prompt: "Shows or creators", focusOnAppear: true)
                Button("Cancel") { query = ""; searching = false }
            } else {
                SoundMark()
                Text("Better Podcasts")
                    .font(.system(size: 27, weight: .bold)).tracking(-1.1)
                    .lineLimit(1).minimumScaleFactor(0.72)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { searching = true; category = "All" } label: {
                    CircleIcon(name: "magnifyingglass")
                }.buttonStyle(.plain).accessibilityLabel("Search podcasts")
            }
        }
    }

    private var results: some View {
        let shows = filtered
        return VStack(spacing: 16) {
            HStack(alignment: .center, spacing: 8) {
                Text(searching ? "Search" : "Explore shows").font(.title2.bold()).tracking(-0.5)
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
                    Image(systemName: "slider.horizontal.3").font(.system(size: 18, weight: .semibold))
                        .frame(width: 34, height: 32, alignment: .trailing)
                }.foregroundStyle(.primary).accessibilityLabel("Sort and layout")
            }.padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { topic in
                        let selected = category == topic
                        Button {
                            category = topic
                        } label: {
                            Text(topic).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).frame(minHeight: 35)
                                .foregroundStyle(selected ? Color.paper : Color.primary)
                                .background(selected ? Color.primary : Color.chip, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.horizontal, 20)
            }
            if shows.isEmpty {
                ContentUnavailableView.search(text: query)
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
    @Environment(AppModel.self) private var app
    let show: Podcast

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width * 0.38, 158)
            ZStack(alignment: .leading) {
                Color(red: 0.095, green: 0.093, blue: 0.11)
                Canvas { context, bounds in
                    let center = CGPoint(x: bounds.width - size * 0.53, y: bounds.height * 0.5)
                    for i in 0..<45 {
                        let radius = size * 0.51 + CGFloat(i) * 4.8
                        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                        context.stroke(Path(ellipseIn: rect),
                                       with: .color(.white.opacity(max(0, 0.24 - Double(i) * 0.007))), lineWidth: 0.75)
                    }
                }
                NavigationLink(value: show) {
                    HStack {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkle").font(.system(size: 13, weight: .bold))
                                Text("ASK HN PICK").font(.system(size: 11, weight: .bold)).tracking(1.35)
                            }.foregroundStyle(Color(red: 1, green: 0.46, blue: 0.24))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(show.title).font(.system(size: 26, weight: .bold))
                                    .tracking(-0.75).lineLimit(2).minimumScaleFactor(0.72)
                                Text(show.author).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.bottom, 58)
                        Spacer(minLength: 5)
                        Cover(show: show, radius: 12).frame(width: size)
                            .rotationEffect(.degrees(7))
                            .shadow(color: .black.opacity(0.4), radius: 10, x: -4, y: 10)
                    }.foregroundStyle(.white).padding(.horizontal, 21)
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
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 17).frame(height: 40).background(Color.signal, in: Capsule())
                }
                .padding(.leading, 21).padding(.bottom, 23)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        }
    }
}
