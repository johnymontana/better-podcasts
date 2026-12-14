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
    @State private var pending: MixPreview?
    @State private var saving = false
    @State private var replacing = false
    @State private var changed = false
    @State private var failed = false
    @State private var refresh = 0

    private var inlineActions: Bool { typeSize.isAccessibilitySize || height == .compact }

    var body: some View {
        let request = app.mixRequest(minutes: minutes, query: query)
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
                                    if !Task.isCancelled { preview = result }
                                } catch {
                                    if !Task.isCancelled { failed = true }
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
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .playlistNameAlert(isPresented: $saving) { confirm(.playlist($0)) }
            .alert("Replace Up Next?", isPresented: $replacing) {
                Button("Cancel", role: .cancel) {}
                Button("Replace Up Next", role: .destructive) { confirm(.queue) }
            } message: {
                Text("This replaces the current queue and releases its pins for removed episodes. Playback won’t start.")
            }
            .alert("Review your mix again", isPresented: $changed) {
                Button("OK") {}
            } message: {
                Text("The queue, listening state or available audio changed. Nothing was saved.")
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
            if !query.term.isEmpty { Text(verbatim: query.term).font(.subheadline) }
            if query.requireShared { Text("Shared recommendation required").font(.subheadline) }
            DisclosureGroup("Keyword and recommendations") {
                TextField("Episode keyword or phrase", text: $query.term)
                    .textFieldStyle(.roundedBorder).submitLabel(.done)
                Picker("Seed show", selection: $query.seedShowID) {
                    Text("None").tag(String?.none)
                    ForEach(app.catalog) { Text($0.title).tag(Optional($0.id)) }
                }
                .pickerStyle(.navigationLink)
                .onChange(of: query.seedShowID) { if query.seedShowID == nil { query.requireShared = false } }
                Text("Favor shows recommended by the same people on Hacker News.")
                    .font(.footnote).foregroundStyle(Color.mutedInk)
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
            Text("Your mix").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
            if failed {
                Text("Couldn’t check your downloads.")
                Button("Try again") { refresh += 1 }
            } else if let preview, preview.request == request {
                let mix = preview.mix
                ProgressView(value: mix.seconds, total: mix.budget).tint(Color.lagoon)
                    .accessibilityLabel("Listening time")
                    .accessibilityValue("\(mix.seconds.rounded(.up).clock) of \(minutes) minutes")
                    .animation(reduceMotion ? nil : .easeInOut, value: mix.seconds)
                Text("\(mix.seconds.rounded(.up).clock) at \(request.library.rate.formatted())× · \(Int(mix.unused / 60)) min \(Int(mix.unused) % 60) sec unused")
                    .monospacedDigit().font(.subheadline)
                Text("Downloads only. Missing audio and episodes outside your filters are skipped.")
                    .font(.footnote).foregroundStyle(Color.mutedInk)
                if mix.unknown > 0 { Text("Unknown or outdated timing · \(mix.unknown)").font(.footnote) }
                if mix.tooLong > 0 { Text("Over a time limit · \(mix.tooLong)").font(.footnote) }
                if mix.items.isEmpty {
                    ContentUnavailableView("No episodes fit", systemImage: "headphones",
                        description: Text("Change the filters, allow more time or download shorter episodes."))
                }
                ForEach(mix.items) { item in
                    HStack(spacing: 12) {
                        if let show = app.shows[item.episode.showID], !typeSize.isAccessibilitySize {
                            Cover(show: show).frame(width: 54)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.episode.title).font(.headline)
                            Text(app.shows[item.episode.showID]?.title ?? "").font(.subheadline).foregroundStyle(Color.mutedInk)
                            if typeSize.isAccessibilitySize { Text(item.seconds.rounded(.up).clock) }
                        }
                        Spacer()
                        if !typeSize.isAccessibilitySize { Text(item.seconds.rounded(.up).clock).font(.footnote.monospacedDigit()) }
                        DownloadButton(episode: item.episode)
                    }
                    .padding(.vertical, 4)
                }
            } else { ProgressView("Checking downloads…") }
        }
    }

    private func actions(_ request: MixPreview.Request) -> some View {
        VStack(spacing: 0) {
            Button { pending = preview; saving = true } label: {
                Label("Save as playlist", systemImage: "plus").foregroundStyle(.white).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule).tint(.action)
            Button("Replace Up Next") { pending = preview; replacing = true }.frame(minHeight: 48)
        }
        .font(.headline)
        .disabled(failed || preview?.request != request || preview?.mix.items.isEmpty != false)
    }

    private func confirm(_ destination: MixPreview.Destination) {
        if let pending, app.confirmMix(pending, into: destination) {
            dismiss()
        } else {
            preview = nil
            refresh += 1
            changed = true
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
