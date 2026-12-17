import SwiftUI

// MARK: - Library

struct LibraryScreen: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Demo.self) private var demo
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text("Library").font(.beach(.largeTitle)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { name = ""; creating = true } label: {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(Color.seaGlass, in: Circle())
                    }
                    .accessibilityLabel("New playlist")
                }

                Button {
                    demo.budget = 90
                    demo.showMix = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Build a mix").font(.beach(.title3))
                            Text("Use your downloads").font(.reading(.subheadline)).foregroundStyle(Color.lagoon)
                        }
                        Spacer()
                        if !typeSize.isAccessibilitySize { Archie(width: 56) }
                        Image(systemName: "chevron.right").font(.footnote.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color.lagoon)
                    }
                    .padding(18).background(Color.foam, in: RoundedRectangle(cornerRadius: 22))
                }
                .buttonStyle(.plain).accessibilityLabel("Build a mix")
                OfflineLink()

                VStack(spacing: 0) {
                    StudyLink(route: .queue) {
                        collectionLink("Up Next", "text.line.first.and.arrowtriangle.forward", demo.queue.count)
                    }
                    Divider()
                    StudyLink(route: .saved) {
                        collectionLink("Saved episodes", "bookmark", demo.saved.count)
                    }
                    Divider()
                    StudyLink(route: .history) {
                        collectionLink("History", "clock.arrow.circlepath", demo.history.count)
                    }
                    Divider()
                    StudyLink(route: .guests(false)) {
                        collectionLink("Guests", "person.2")
                    }
                }.buttonStyle(.plain)

                VStack(spacing: 12) {
                    Text("Playlists").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(demo.playlists) { list in
                        StudyLink(route: .playlist(list.id)) {
                            PlaylistLabel(mix: list)
                        }.buttonStyle(.plain)
                    }
                    Button { name = ""; creating = true } label: {
                        Label("New playlist", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Following").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    if demo.follows.isEmpty {
                        Text("Shows you follow from Discover will appear here.")
                            .foregroundStyle(Color.mutedInk)
                    } else {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(demo.shows.filter { demo.follows.contains($0.show) }) { episode in
                                    StudyLink(route: .show(episode.show)) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Cover(episode: episode, size: 98)
                                            Text(episode.show).font(.reading(.subheadline))
                                                .frame(width: typeSize.isAccessibilitySize ? 220 : 98, alignment: .leading)
                                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                        }
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel(episode.show)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                }
            }
            .tripPage()
        }
        .background(Color.sand.ignoresSafeArea())
        .playlistNamePrompt("New playlist", presented: $creating, name: $name) {
            demo.playlists.insert(Mix(name: $0, episodes: []), at: 0)
        }
    }

    private func collectionLink(_ label: String, _ symbol: String, _ count: Int? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 26).foregroundStyle(Color.lagoon)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text(label).font(.beach(.headline))
                Spacer(minLength: 0)
                if let count { Text(count, format: .number).foregroundStyle(Color.mutedInk) }
            }
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
        }
        .padding(.vertical, 5).frame(minHeight: 48).contentShape(Rectangle())
    }
}

struct LibraryEpisodes: View {
    @Environment(Demo.self) private var demo
    let history: Bool

    var body: some View {
        let items = history ? demo.history : demo.episodes.filter { demo.saved.contains($0.id) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(items) { EpisodeRow(episode: $0) }
                if items.isEmpty {
                    ContentUnavailableView(
                        history ? "No listening history" : "No saved episodes",
                        systemImage: history ? "clock" : "bookmark",
                        description: Text(history ? "Episodes appear here after you listen." : "Use the episode menu to save one for later.")
                    )
                }
            }.tripPage()
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle(history ? "History" : "Saved episodes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PlaylistLabel: View {
    let mix: Mix
    var selected = false
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.seaGlass)
                if let first = mix.episodes.first {
                    if let second = mix.episodes.dropFirst().first {
                        Cover(episode: second, size: 44).offset(x: 6, y: -6)
                    }
                    Cover(episode: first, size: 44).offset(x: -5, y: 5)
                } else {
                    Image(systemName: "music.note.list").foregroundStyle(Color.lagoon)
                }
            }.frame(width: 60, height: 60).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(mix.name).font(.beach(.headline)).lineLimit(2)
                Text(mix.episodes.count == 1 ? "1 episode" : "\(mix.episodes.count) episodes")
                    .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
            }
            Spacer()
            Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
                .font(selected ? .title3 : .footnote.bold())
                .foregroundStyle(selected ? Color.lagoon : Color.mutedInk)
        }
        .padding(.vertical, 4).contentShape(Rectangle())
    }
}

struct AddToPlaylist: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var name = ""
    let episode: Episode

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(episode.title).font(.beach(.title2))
                    Button { creating = true } label: {
                        Label("New playlist", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    ForEach(demo.playlists) { list in
                        let selected = list.episodes.contains(episode)
                        Button {
                            if let i = demo.playlists.firstIndex(where: { $0.id == list.id }), !selected {
                                demo.playlists[i].episodes.append(episode)
                            }
                            dismiss()
                        } label: {
                            PlaylistLabel(mix: list, selected: selected)
                        }.buttonStyle(.plain)
                        .accessibilityValue(selected ? "Already added" : "")
                    }
                }.tripPage()
            }
            .background(Color.sand.ignoresSafeArea())
            .navigationTitle("Add to playlist").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .playlistNamePrompt("New playlist", presented: $creating, name: $name) {
                demo.playlists.insert(Mix(name: $0, episodes: [episode]), at: 0)
                dismiss()
            }
        }
    }
}

struct PlaylistDetail: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var renaming = false
    @State private var name = ""
    @State private var deleting = false
    @State private var choosing = false

    private var index: Int? { demo.playlists.firstIndex { $0.id == id } }

    var body: some View {
        if let index {
            let list = demo.playlists[index]
            List {
                if !list.episodes.isEmpty {
                    Section {
                        PrepareList(items: list.episodes, offersPlayback: true)
                            .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 16, trailing: 20))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                ForEach(list.episodes) { episode in
                    EpisodeRow(episode: episode)
                        .listRowBackground(Color.clear)
                }
                .onMove { from, to in demo.playlists[index].episodes.move(fromOffsets: from, toOffset: to) }
                .onDelete { offsets in demo.playlists[index].episodes.remove(atOffsets: offsets) }
                Button { choosing = true } label: {
                    Label("Add episodes", systemImage: "plus.circle").frame(minHeight: 44)
                }.listRowBackground(Color.clear)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .background(Color.sand.ignoresSafeArea())
            .navigationTitle(list.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !list.episodes.isEmpty { EditButton() }
                    Menu {
                        Button("Add episodes", systemImage: "plus") { choosing = true }
                        Button("Rename", systemImage: "pencil") { name = list.name; renaming = true }
                        Button("Delete playlist", systemImage: "trash", role: .destructive) { deleting = true }
                    } label: { Label("Playlist options", systemImage: "ellipsis") }
                }
            }
            .confirmationDialog("Delete playlist?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete playlist", role: .destructive) {
                    if demo.chosenTrip == id { demo.chosenTrip = nil }
                    demo.playlists.removeAll { $0.id == id }
                    dismiss()
                }
            } message: { Text("Downloaded episodes will stay on your device.") }
            .playlistNamePrompt("Rename playlist", presented: $renaming, name: $name) {
                demo.playlists[index].name = $0
            }
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    List(demo.episodes) { episode in
                        let added = demo.playlists[index].episodes.contains(episode)
                        Button {
                            if !added { demo.playlists[index].episodes.append(episode) }
                        } label: {
                            HStack(spacing: 12) {
                                Cover(episode: episode, size: 48)
                                Text(episode.title).foregroundStyle(Color.ink)
                                Spacer()
                                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                            }
                        }
                        .accessibilityValue(added ? "Added" : "")
                        .disabled(added)
                    }
                    .navigationTitle("Add episodes").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { choosing = false } } }
                }
            }
        }
    }
}

// MARK: - Offline

struct OfflineLink: View {
    @Environment(Demo.self) private var demo

    var body: some View {
        StudyLink(route: .offline) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle").font(.title2).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color.lagoon)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Offline").font(.beach(.headline))
                    Text(demo.downloadSummary).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color.lagoon)
            }
            .padding(16).background(Color.foam, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain).accessibilityLabel("Offline").accessibilityValue(demo.downloadSummary)
        .accessibilityIdentifier("offline.open")
    }
}

struct OfflineScreen: View {
    @Environment(Demo.self) private var demo
    private var downloads: [Episode] { demo.episodes.filter { demo.isLocal($0) } }
    private var selection: Mix? { demo.playlists.first { $0.id == demo.chosenTrip } }

    var body: some View {
        @Bindable var demo = demo
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 0) {
                    Horizon()
                    VStack(alignment: .leading, spacing: 7) {
                        if downloads.isEmpty {
                            Text(demo.downloadSummary).font(.beach(.headline))
                        } else {
                            Label("Ready to play", systemImage: "checkmark.circle.fill")
                                .font(.beach(.subheadline)).foregroundStyle(Color.verified)
                        }
                        Text(timeText(downloads.reduce(0) { $0 + demo.remaining($1) }))
                            .font(.beach(.largeTitle)).monospacedDigit()
                        Text("\(downloads.count) downloaded · \(downloads.reduce(0) { $0 + $1.mb }) MB · \(speedText(demo.rate))")
                            .foregroundStyle(Color.mutedInk).font(.reading(.subheadline))
                        Divider().padding(.vertical, 4)
                        Toggle(isOn: $demo.offline) {
                            Label("Offline mode", systemImage: "airplane").font(.beach(.headline))
                        }.tint(nil)
                        Text(demo.offline ? "Only downloads can play. All network activity is paused." : "Turn on to prevent streaming and pause downloads.")
                            .foregroundStyle(Color.mutedInk).font(.reading(.subheadline))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.foam)
                }
                .clipShape(RoundedRectangle(cornerRadius: 24))
                VStack(alignment: .leading, spacing: 8) {
                    let heading = Text("Prepare for a trip").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    let picker = Menu {
                        Picker("Playlist", selection: $demo.chosenTrip) {
                            Text("Up Next").tag(nil as UUID?)
                            ForEach(demo.playlists) { item in
                                Text(item.name).tag(Optional(item.id))
                            }
                        }
                    } label: {
                        HStack {
                            Label(selection?.name ?? "Up Next", systemImage: "music.note.list")
                                .font(.beach(.headline))
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.bold())
                        }
                        .frame(minHeight: 44)
                    }.accessibilityLabel("Prepare \(selection?.name ?? "Up Next")")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            heading.fixedSize()
                            Spacer(minLength: 0)
                            picker.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            heading
                            picker
                        }
                    }
                    PrepareList(items: selection?.episodes ?? demo.queue, offersPlayback: false)
                        .id(selection?.id)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("On this device").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                    if downloads.isEmpty {
                        Text("Download an episode from its menu to listen here.")
                            .foregroundStyle(Color.mutedInk)
                    }
                    ForEach(downloads) { EpisodeRow(episode: $0) }
                }
            }.tripPage()
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Offline").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PrepareList: View {
    @Environment(Demo.self) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let items: [Episode]
    let offersPlayback: Bool
    @State private var preparing = false
    @State private var replace = false
    @State private var statusVisible = false

    private var pending: [Episode] { items.filter { !demo.isLocal($0) } }
    private var ready: [Episode] { items.filter { demo.isLocal($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if items.isEmpty {
                Text("Add an episode or choose another playlist.").foregroundStyle(Color.mutedInk)
            } else {
                HStack {
                    Text("\(ready.count) of \(items.count) ready").font(.beach(.subheadline))
                    Spacer()
                    Text("\(timeText(ready.reduce(0) { $0 + demo.remaining($1) })) at \(speedText(demo.rate))")
                        .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                ProgressView(value: Double(ready.count), total: Double(items.count))
                    .tint(Color.lagoon).accessibilityLabel("Trip readiness")
                    .animation(reduceMotion ? nil : .easeInOut, value: ready.count)
                HStack {
                    if pending.isEmpty {
                        Label("Available offline", systemImage: "checkmark.circle.fill")
                            .font(.beach(.headline)).foregroundStyle(Color.verified)
                    } else {
                        Label("Missing audio", systemImage: "exclamationmark.circle")
                            .font(.beach(.headline))
                    }
                    Spacer()
                    if !offersPlayback && statusVisible {
                        TripFlair(selection: items.map(\.id), ready: pending.isEmpty)
                    }
                }
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.bounds(of: .scrollView)?.intersects(CGRect(origin: .zero, size: proxy.size)) == true
                } action: { statusVisible = $0 }
                if !pending.isEmpty {
                    let total = pending.reduce(0) { $0 + $1.mb }
                    Text("\(total) MB left · \(pending.map(\.title).joined(separator: ", "))")
                        .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                    if demo.offline {
                        Button("Turn off offline mode") { demo.offline = false }
                            .frame(minHeight: 44)
                    } else {
                        Button { preparing.toggle() } label: {
                            PrimaryLabel(preparing ? "Cancel preparation" : "Make available offline",
                                         icon: preparing ? "stop.fill" : "arrow.down.circle")
                        }
                    }
                }
                if offersPlayback {
                    Button { replace = true } label: {
                        Label("Play playlist", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .font(.beach(.headline)).background(Color.seaGlass, in: Capsule())
                    }
                    .confirmationDialog("Replace Up Next?", isPresented: $replace, titleVisibility: .visible) {
                        Button("Play and replace Up Next") {
                            guard let first = items.first else { return }
                            if !demo.offline || demo.isLocal(first) { demo.queue = Array(items.dropFirst()) }
                            demo.play(first)
                        }
                    }
                }
            }
        }
        .buttonStyle(.borderless)
        .onChange(of: demo.offline) { _, strict in if strict { preparing = false } }
        .onDisappear { preparing = false }
        .task(id: preparing) {
            guard preparing else { return }
            while let next = pending.first, !demo.offline {
                do { try await Task.sleep(for: .milliseconds(1100)) } catch { return }
                guard !Task.isCancelled, !demo.offline else { return }
                if !demo.isLocal(next) { demo.toggleDownload(next) }
            }
            preparing = false
        }
    }
}

// MARK: - Smart playlist

struct MixBuilder: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Demo.self) private var demo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var topics = Set<String>()
    @State private var saving = false
    @State private var name = ""
    @State private var replacing = false
    @State private var exclusions = [String]()
    @State private var reviewed = [Episode]()

    private var categories: [String] { Set(demo.episodes.map(\.category)).sorted() }
    private var selected: [Episode] {
        // A tiny bounded knapsack makes the sample respect duration, progress and speed.
        var choices: [Int: [Episode]] = [0: []]
        for item in demo.episodes where demo.isLocal(item) && !exclusions.contains(item.id) && (topics.isEmpty || topics.contains(item.category)) {
            let minutes = demo.remaining(item)
            guard minutes > 0, minutes <= demo.budget else { continue }
            for total in stride(from: demo.budget, through: minutes, by: -1) {
                guard let partial = choices[total - minutes] else { continue }
                let option = partial + [item]
                if let prior = choices[total], Set(prior.map(\.show)).count >= Set(option.map(\.show)).count { continue }
                choices[total] = option
            }
        }
        return choices[choices.keys.max() ?? 0] ?? []
    }

    private func actions(_ result: [Episode]) -> some View {
        VStack(spacing: 0) {
            Button { reviewed = result; name = "\(demo.budget)-minute mix"; saving = true } label: {
                PrimaryLabel("Save as playlist", icon: "plus")
            }
            Button("Replace Up Next") { reviewed = result; replacing = true }
                .font(.beach(.headline)).frame(minHeight: 48)
        }
        .frame(maxWidth: 760).padding(.horizontal, 20).padding(.top, 12)
        .disabled(result.isEmpty).background(Color.sand)
    }

    var body: some View {
        @Bindable var demo = demo
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
        let result = selected
        let minutes = result.reduce(0) { $0 + demo.remaining($1) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("How long have you got?").font(.beach(.title)).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 6) {
                        Menu {
                            Picker("Time limit", selection: $demo.budget) {
                                ForEach([30, 45, 60, 90, 120, 180], id: \.self) { length in
                                    Text("\(length) minutes").tag(length)
                                }
                            }
                        } label: {
                            layout {
                                Label("Time limit", systemImage: "clock")
                                Spacer(minLength: 0)
                                Text("\(demo.budget) minutes")
                                if !typeSize.isAccessibilitySize { Image(systemName: "chevron.up.chevron.down").font(.footnote.bold()) }
                            }.frame(minHeight: 44)
                        }
                        Divider()
                        Menu {
                            Button {
                                topics.removeAll()
                            } label: { Label("All topics", systemImage: topics.isEmpty ? "checkmark" : "circle") }
                            ForEach(categories, id: \.self) { category in
                                Button {
                                    if !topics.insert(category).inserted { topics.remove(category) }
                                } label: { Label(category, systemImage: topics.contains(category) ? "checkmark" : "circle") }
                            }
                        } label: {
                            layout {
                                Label("Topics", systemImage: "square.grid.2x2")
                                Spacer(minLength: 0)
                                Text(topics.isEmpty ? "All" : topics.sorted().joined(separator: ", "))
                                    .multilineTextAlignment(.trailing)
                                if !typeSize.isAccessibilitySize { Image(systemName: "chevron.up.chevron.down").font(.footnote.bold()) }
                            }.frame(minHeight: 44)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.foam, in: RoundedRectangle(cornerRadius: 18))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Your mix").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                            Spacer()
                            if !result.isEmpty { Archie(width: 44) }
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            layout {
                                Text("\(minutes) of \(demo.budget) min").font(.beach(.title2))
                                Spacer(minLength: 0)
                                Text(speedText(demo.rate)).font(.reading(.subheadline))
                            }
                            ProgressView(value: Double(minutes), total: Double(demo.budget))
                                .tint(PostcardColor.lightForest.color)
                                .accessibilityLabel("Listening time")
                                .animation(reduceMotion ? nil : .easeInOut, value: minutes)
                            Text("\(result.count) \(result.count == 1 ? "download" : "downloads") · \(demo.budget - minutes) min unused")
                                .font(.reading(.subheadline))
                        }
                        .foregroundStyle(PostcardColor.lightGray.color)
                        .padding(16).background(Color.navy, in: RoundedRectangle(cornerRadius: 18))
                        if !exclusions.isEmpty {
                            Button("Undo exclusion", systemImage: "arrow.uturn.backward") {
                                exclusions.removeLast()
                            }.frame(minHeight: 44)
                        }
                        if demo.downloads.isEmpty {
                            Text("No playable downloads").font(.beach(.headline))
                            NavigationLink("Open Offline") { OfflineScreen().demoDestinations() }
                                .frame(minHeight: 44)
                        } else if result.isEmpty {
                            ContentUnavailableView("No episodes fit", systemImage: "headphones",
                                description: Text("Choose another topic, allow more time or download shorter episodes."))
                        }
                        ForEach(result) { episode in
                            VStack(alignment: .leading, spacing: 4) {
                                layout {
                                    Text(episode.title).font(.beach(.headline))
                                    Spacer(minLength: 0)
                                    Text("\(demo.remaining(episode)) min").font(.code())
                                }
                                Text(episode.show).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                                Button("Exclude from this mix") { exclusions.append(episode.id) }
                                    .font(.beach(.subheadline)).frame(minHeight: 44)
                                    .accessibilityLabel("Exclude \(episode.title) from this mix")
                            }
                            Divider()
                        }
                    }
                    if typeSize.isAccessibilitySize { actions(result) }
                }.tripPage()
            }
            .background(Color.sand.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if !typeSize.isAccessibilitySize { actions(result) }
            }
            .navigationTitle("Build a mix").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .playlistNamePrompt("Save playlist", presented: $saving, name: $name) {
                guard !reviewed.isEmpty, reviewed == selected else { return }
                demo.playlists.insert(Mix(name: $0, episodes: reviewed), at: 0)
                dismiss()
            }
            .alert("Replace your current queue?", isPresented: $replacing) {
                Button("Cancel", role: .cancel) {}
                Button("Replace Up Next") {
                    guard !reviewed.isEmpty, reviewed == selected else { return }
                    demo.queue = reviewed
                    dismiss()
                }
            }
        }
    }
}

extension View {
    func tripPage() -> some View {
        self.foregroundStyle(Color.ink)
            .tint(Color.lagoon)
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
    }

    func playlistNamePrompt(_ title: String, presented: Binding<Bool>, name: Binding<String>,
                            save: @escaping (String) -> Void) -> some View {
        return alert(title, isPresented: presented) {
            TextField("Playlist name", text: name)
            Button("Save") {
                let trimmed = name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { save(trimmed) }
            }.disabled(name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }
}

private func timeText(_ minutes: Int) -> String {
    let hours = minutes / 60
    let rest = minutes % 60
    return hours == 0 ? "\(rest) min" : "\(hours) hr" + (rest == 0 ? "" : " \(rest) min")
}

private func speedText(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2))) + "×"
}
