import SwiftUI

struct MixView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var minutes = 90
    @State var query = SearchRepository.Query(unfinished: true)
    @State private var preview: MixPreview?
    @State private var excluded: [Episode] = []
    @State private var showingOffline = false
    @State private var pending: MixPreview?
    @State private var saving = false
    @State private var replacing = false
    @State private var issue: Issue?
    @State private var failed = false
    @State private var refresh = 0

    private struct Issue {
        let title: String
        let message: String

        static let changed = Issue(title: "Review your mix again",
                                   message: "The queue, listening state or available audio changed. Nothing was saved.")

        static func protectedDownload(_ episode: String) -> Issue {
            Issue(title: "Up Next unchanged", message: """
                Only Up Next keeps “\(episode)” downloaded. Add it to a playlist and make that playlist available in Offline before replacing Up Next. You can also save this mix as a playlist.
                """)
        }
    }

    private var inlineActions: Bool { typeSize.isAccessibilitySize || height == .compact }
    private var currentRequest: MixPreview.Request {
        app.mixRequest(minutes: minutes, query: query, excluding: Set(excluded.map(\.id)))
    }

    var body: some View {
        let request = currentRequest
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("How long have you got?").font(.beach(.title)).accessibilityAddTraits(.isHeader)
                    controls
                    if app.searchFailed {
                        Text("Couldn’t open the local index.")
                        Button("Try again") { Task { await app.prepareSearch() } }
                    } else if app.search != nil {
                        results(request)
                            .task(id: request) {
                                failed = false
                                do {
                                    let result = try await app.previewMix(request)
                                    if !Task.isCancelled, request == currentRequest { preview = result }
                                } catch {
                                    if !Task.isCancelled, request == currentRequest { failed = true }
                                }
                            }
                            .id(refresh)
                    } else {
                        ProgressView("Preparing local search…")
                    }
                    if inlineActions { actions(request) }
                }
                .frame(maxWidth: 760, alignment: .leading).padding(20).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.sand.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if !inlineActions {
                    actions(request).frame(maxWidth: 760).padding(.horizontal, 20).padding(.top, 12)
                        .background(Color.sand)
                }
            }
            .navigationTitle("Build a mix").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showingOffline) {
                DownloadsView().catalogDestinations(app).errorAlert(app)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .playlistNameAlert(isPresented: $saving) { confirm(.playlist($0)) }
            .alert("Replace Up Next?", isPresented: $replacing) {
                Button("Cancel", role: .cancel) {}
                Button("Replace Up Next", role: .destructive) { confirm(.queue) }
            } message: {
                Text("This changes the queue without starting playback. If an episode would lose its only download, Up Next will stay unchanged.")
            }
            .alert(issue?.title ?? "", isPresented: Binding(
                get: { issue != nil }, set: { if !$0 { issue = nil } }
            ), presenting: issue) { _ in
                Button("OK") {}
            } message: { issue in
                Text(issue.message)
            }
        }
        .foregroundStyle(Color.ink).tint(Color.lagoon)
    }

    private var controls: some View {
        VStack(spacing: 6) {
            Menu {
                Picker("Time limit", selection: $minutes) {
                    ForEach(SearchIntent.budgets, id: \.self) { length in
                        Text("\(length) minutes").tag(length)
                    }
                }
            } label: { menuLabel("Time limit", icon: "clock", value: "\(minutes) minutes") }
            Divider()
            MixTopicMenu(selection: $query.topicIDs) { names in
                menuLabel("Topics", icon: "square.grid.2x2", value: names ?? "All")
            }
            Divider()
            Toggle("Unfinished only", isOn: $query.unfinished).frame(minHeight: 44)
            Divider()
            if query.maxMinutes != nil || query.showID != nil {
                EpisodeChips(query: $query)
                Divider()
            }
            if !query.term.isEmpty { Text(verbatim: query.term).font(.reading(.subheadline)) }
            if query.requireShared { Text("Shared recommendation required").font(.reading(.subheadline)) }
            DisclosureGroup("Keyword and recommendations") {
                TextField("Episode keyword or phrase", text: $query.term)
                    .textFieldStyle(.roundedBorder).submitLabel(.done)
                SeedShowButton(query: $query)
                Text("Favor shows recommended by the same people on Hacker News.")
                    .font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
            }
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 18))
    }

    private func menuLabel(_ title: String, icon: String, value: String) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Label(title, systemImage: icon)
            HStack {
                Spacer(minLength: 0)
                Text(value).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.bold())
            }
        }
        .frame(minHeight: 44)
    }

    private func results(_ request: MixPreview.Request) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your mix").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let preview, preview.request == request, !preview.mix.items.isEmpty,
                   !failed, !saving, !replacing, issue == nil, !showingOffline {
                    Archie(width: 44)
                }
            }
            if let last = excluded.last {
                Button { _ = excluded.popLast() } label: {
                    Label("Undo exclusion of \(last.title)", systemImage: "arrow.uturn.backward")
                        .font(.beach(.subheadline)).foregroundStyle(Color.lagoon)
                        .multilineTextAlignment(.leading).frame(minHeight: 44)
                }
            }
            if failed {
                Text("Couldn’t check your downloads.")
                Button("Try again") { refresh += 1 }
            } else if let preview, preview.request == request {
                let mix = preview.mix
                if let reason = preview.emptyReason {
                    emptyMix(reason)
                } else {
                    budget(mix, rate: request.library.rate)
                    Text("Excluding an episode keeps its download.")
                        .font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
                    if mix.unknown > 0 { Text("Unknown or outdated timing · \(mix.unknown)").font(.reading(.footnote)) }
                    if mix.tooLong > 0 { Text("Over a time limit · \(mix.tooLong)").font(.reading(.footnote)) }
                }
                ForEach(mix.items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        let layout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                        layout {
                            Text(item.episode.title).font(.beach(.headline))
                            Spacer(minLength: 0)
                            Text(item.seconds.rounded(.up).clock).font(.code())
                                .accessibilityLabel("\(item.seconds.spokenDuration) remaining")
                        }
                        Text(app.shows[item.episode.showID]?.title ?? "").font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                        Button { excluded.append(item.episode) } label: {
                            Text("Exclude from this mix").font(.beach(.subheadline))
                                .foregroundStyle(Color.lagoon).multilineTextAlignment(.leading)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Exclude \(item.episode.title) from this mix")
                    }
                    Divider()
                }
            } else { ProgressView("Checking downloads…") }
        }
    }

    private func budget(_ mix: MixBuilder, rate: Float) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        let downloads = mix.items.count == 1 ? "1 download" : "\(mix.items.count) downloads"
        let unused = mix.unused.rounded(.down)
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                Text("\(mix.seconds.rounded(.up).clock) of \(minutes) min").font(.beach(.title2))
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Text("\(rate.formatted())×").font(.reading(.subheadline))
                    .accessibilityLabel("\(rate.formatted()) times speed")
            }
            ProgressView(value: mix.seconds, total: mix.budget).tint(PostcardColor.lightForest.color)
                .accessibilityLabel("Listening time")
                .accessibilityValue("\(mix.seconds.spokenDuration) of \(minutes) minutes")
                .animation(reduceMotion ? nil : .easeInOut, value: mix.seconds)
            Text("\(downloads) · \(unused.clock) unused")
                .font(.reading(.subheadline))
                .accessibilityLabel("\(downloads), \(unused.spokenDuration) unused")
        }
        .foregroundStyle(PostcardColor.lightGray.color)
        .padding(16).background(Color.navy, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func emptyMix(_ reason: MixPreview.EmptyReason) -> some View {
        switch reason {
        case .noDownloads:
            Text("No playable downloads").font(.beach(.headline))
            Text("Mixes need downloaded audio. While connected, prepare Up Next, a playlist or a show.")
            Button { showingOffline = true } label: {
                Label("Open Offline", systemImage: "arrow.down.circle")
            }
            .primaryAction().controlSize(.large)
        case .finished:
            Text("You’ve finished every download. Turn off Unfinished only to include replays.")
        case .filtered:
            Text("No downloads match. Try changing your filters.")
        case .tooLong:
            Text("No episodes fit. Allow more time or download shorter episodes.")
        case .unknown:
            Text("The listening time for these downloads couldn’t be verified. Try another episode.")
        case .excluded:
            Text("You’ve excluded every episode that fits. Undo an exclusion to add one back.")
        }
    }

    @ViewBuilder
    private func actions(_ request: MixPreview.Request) -> some View {
        if let preview, preview.request == request, !failed, !preview.mix.items.isEmpty {
            VStack(spacing: 0) {
                Button { pending = preview; saving = true } label: {
                    Label("Save as playlist", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .primaryAction().controlSize(.large)
                Button("Replace Up Next") { pending = preview; replacing = true }
                    .foregroundStyle(Color.lagoon).frame(minHeight: 48)
            }
            .font(.beach(.headline))
        }
    }

    private func confirm(_ destination: MixPreview.Destination) {
        let request = currentRequest
        let result: MixPreview.Confirmation
        if let pending, !failed, pending.request == request, pending.mix.items == preview?.mix.items {
            result = app.confirmMix(pending, into: destination, excluding: request.excluded)
        } else {
            result = .changed
        }
        switch result {
        case .saved:
            dismiss()
        case .wouldRemoveDownload(let title):
            issue = .protectedDownload(title)
        case .changed:
            preview = nil
            refresh += 1
            issue = .changed
        }
    }
}

struct MixTopicMenu<Title: View>: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: Set<String>
    let title: (String?) -> Title

    var body: some View {
        Menu {
            Button("All topics") { selection.removeAll() }
            ForEach(app.selectableTopics) { topic in
                Button {
                    if !selection.insert(topic.id).inserted { selection.remove(topic.id) }
                } label: {
                    Label(topic.label, systemImage: selection.contains(topic.id) ? "checkmark" : "circle")
                }
            }
        } label: {
            let topics = app.selectableTopics.filter { selection.contains($0.id) }.map(\.label)
            title(selection.isEmpty ? nil : topics.count == selection.count ? topics.joined(separator: ", ") : "Topic unavailable")
        }
    }
}
