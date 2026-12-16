import SwiftUI

struct SimilarRoute: Hashable {
    let episode: Episode
}

struct LibrarySearchRoute: Hashable {
    let phrase: String
}

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let seed: Episode?
    private let isRoot: Bool
    @State private var query: SearchRepository.Query
    @State private var editing = false
    @State private var appliedTerm: String?
    @State private var ranking = AppModel.RankedSearch()

    init(seed: Episode? = nil, phrase: String? = nil) {
        self.seed = seed
        isRoot = seed == nil && phrase == nil
        _query = State(initialValue: .init(term: phrase ?? "", seedShowID: seed?.showID, seedEpisodeID: seed?.id))
        _appliedTerm = State(initialValue: phrase)
    }

    private var summary: String {
        var labels = query.topicIDs.sorted().map { id in
            app.selectableTopics.first(where: { $0.id == id })?.label ?? "Topic unavailable"
        }
        if let id = query.showID { labels.append(app.shows[id]?.title ?? "Show unavailable") }
        if let seed = query.seedShowID, let name = app.shows[seed]?.title {
            labels.append(query.requireShared ? "Also recommended with \(name)" : "Prefer recommendations with \(name)")
        }
        if query.unfinished { labels.append("Unfinished only") }
        if let minutes = query.maxMinutes { labels.append("Up to \(minutes) min each at \(app.library.rate.formatted())×") }
        if query.localOnly { labels.append("On this device") }
        return labels.joined(separator: " · ")
    }

    private var term: String { query.term.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var answerQuestion: AnswerQuestion? {
        guard seed == nil, !term.isEmpty, term.hasSuffix("?") || app.answers.enabled else { return nil }
        let scope: AnswerQuestion.Scope
        if episodeOnly { scope = .episodesOnly }
        else { scope = query == .init(term: query.term) ? .unfiltered : .filtered }
        return AnswerQuestion(term, catalog: app.catalog, scope: scope)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let seed {
                    Text(seed.title).font(.beach(.title)).accessibilityAddTraits(.isHeader)
                    SearchField(text: $query.term, prompt: "Filter similar episodes")
                } else {
                    PostcardTitle(title: "Search")
                    SearchField(text: $query.term, prompt: "Shows, episodes, comments")
                }
                if seed == nil, appliedTerm != term && SearchIntent.recognizes(term) {
                    IntentReview(controls: query) { filters in
                        appliedTerm = filters.term
                        query = filters
                    }
                    .id(query)
                    AnswerPreference()
                } else {
                    ordinarySearch
                }
            }
            .padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle(seed == nil ? "" : "More like this")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isRoot ? .hidden : .visible, for: .navigationBar)
        .onChange(of: term) { if appliedTerm != term { appliedTerm = nil } }
        .sheet(isPresented: $editing) { EpisodeFilters(query: $query) }
    }

    private func suggestion(_ phrase: String, icon: String) -> some View {
        Button { query.term = phrase } label: {
            HStack {
                Image(systemName: icon).foregroundStyle(Color.lagoon).accessibilityHidden(true)
                Text(phrase).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.up.left").font(.footnote).foregroundStyle(Color.mutedInk).accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
    }

    @ViewBuilder private var ordinarySearch: some View {
        AvailabilityPicker(localOnly: $query.localOnly)
        let controls = typeSize >= .xxLarge || term.hasSuffix("?")
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 18))
        controls {
            Button { editing = true } label: {
                Label("Filters", systemImage: "slider.horizontal.3")
                    .font(.subheadline.bold()).foregroundStyle(Color.lagoon).frame(minHeight: 44)
            }
            if seed == nil { AnswerPreference(searchTerm: term) }
        }
        if !summary.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack { activeFilters }
                VStack(alignment: .leading) { activeFilters }
            }
        }
        if seed == nil && term.isEmpty && summary.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Try a search").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
                if let show = app.featuredCatalog.first {
                    suggestion(AnswerQuestion.recommendation(show).text, icon: "bubble.left.and.bubble.right")
                    Divider()
                }
                suggestion("Build a 90-minute mix", icon: "timer")
            }
        }
        let question = answerQuestion
        if !episodeOnly, question?.show == nil, app.library.following.count > 1 {
            GuestResults(topicID: query.topicIDs.first) { directory in
                let guests = directory?.guests.filter { $0.matches(term) } ?? []
                ForEach(term.isEmpty ? Array(guests.prefix(1)) : guests) { guest in
                    GuestLink(guest: guest, spotlight: term.isEmpty, topicID: query.topicIDs.first)
                }
                results(question: question, hasGuests: !guests.isEmpty)
            }
        } else {
            results(question: question)
        }
    }

    private var episodeOnly: Bool {
        seed != nil || query.localOnly || query.unfinished || query.maxMinutes != nil || query.seedShowID != nil || query.showID != nil
            || query.topicIDs.count > 1 || (term.isEmpty && !query.topicIDs.isEmpty)
    }

    private func results(question: AnswerQuestion?, hasGuests: Bool = false) -> some View {
        let asking = question != nil
        let prefix = "Where do they discuss "
        let location = asking && term.hasSuffix("?") && term.lowercased().hasPrefix(prefix.lowercased())
        let phrase = location ? String(term.dropFirst(prefix.count).dropLast()) : term
        return SearchResults(query: $query, ranking: ranking, term: question?.show?.title ?? phrase,
                             question: question, episodeOnly: episodeOnly, hasGuests: hasGuests)
            .onDisappear { app.answers.cancel() }
            .id(query).id(asking).id(app.snapshot?.id).id(app.feedRevision)
            .id(app.transcriptRevision).id(app.discussionRevision).id(app.search != nil).id(app.indexWork != nil)
    }

    @ViewBuilder private var activeFilters: some View {
        Text(summary).font(.subheadline).foregroundStyle(Color.mutedInk)
        Button("Clear filters") { query = .init(term: query.term, seedEpisodeID: seed?.id) }
            .font(.subheadline.bold()).foregroundStyle(Color.lagoon).frame(minHeight: 44)
    }
}

struct AvailabilityPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var localOnly: Bool

    var body: some View {
        if typeSize.isAccessibilitySize {
            Toggle("On this device", isOn: $localOnly).tint(Color.lagoon)
        } else {
            Picker("Availability", selection: $localOnly) {
                Text("All results").tag(false)
                Text("On this device").tag(true)
            }
            .pickerStyle(.segmented)
        }
    }
}

struct SeedShowButton: View {
    @Environment(AppModel.self) private var app
    @Binding var query: SearchRepository.Query
    @State private var choosing = false

    var body: some View {
        let title = query.seedShowID.flatMap { app.shows[$0]?.title } ?? "None"
        Button { choosing = true } label: {
            LabeledContent("Seed show") {
                HStack {
                    Text(title)
                    Image(systemName: "chevron.right").font(.footnote.bold())
                }.foregroundStyle(Color.lagoon)
            }
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("seed.show")
        .accessibilityLabel("Seed show")
        .accessibilityValue(title)
        .sheet(isPresented: $choosing) {
            ShowPicker(selectedID: query.seedShowID, allowsNone: true) { id in
                query.seedShowID = id
                if id == nil { query.requireShared = false }
            }
        }
    }
}

private struct EpisodeFilters: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Binding var query: SearchRepository.Query

    private var topics: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                chip(nil, "All topics")
                ForEach(app.selectableTopics) { chip($0.id, $0.label) }
                ForEach(query.topicIDs.subtracting(app.selectableTopics.map(\.id)).sorted(), id: \.self) { id in
                    chip(id, "Topic unavailable")
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ id: String?, _ label: String) -> some View {
        let selected = id.map(query.topicIDs.contains) ?? query.topicIDs.isEmpty
        return Button {
            if let id {
                if selected { query.topicIDs.remove(id) } else { query.topicIDs.insert(id) }
            } else { query.topicIDs.removeAll() }
        } label: {
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                Text(label)
            }
            .font(.subheadline.bold()).padding(.horizontal, 15).frame(minHeight: 44)
            .foregroundStyle(selected ? .white : Color.ink)
            .background(selected ? Color.action : Color.seaGlass, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("topic." + (id ?? "all"))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Topics") { topics }
                Section {
                    SeedShowButton(query: $query)
                    Toggle("Require shared recommendation", isOn: $query.requireShared)
                        .disabled(query.seedShowID == nil)
                } header: {
                    Text("Hacker News")
                } footer: {
                    Text("Choose a show to favor others recommended by the same people. Require a match to exclude shows without a shared recommendation.")
                }
                Section {
                    Toggle("Unfinished only", isOn: $query.unfinished)
                    Toggle("Limit time per episode", isOn: Binding(
                        get: { query.maxMinutes != nil }, set: { query.maxMinutes = $0 ? 30 : nil }))
                    if let minutes = query.maxMinutes {
                        Stepper("\(minutes) min at \(app.library.rate.formatted())×", value: Binding(
                            get: { minutes }, set: { query.maxMinutes = $0 }), in: 1...360)
                    }
                } footer: {
                    Text("Time limits use remaining audio at your playback speed and exclude episodes of unknown length.")
                }
                #if DEBUG
                if ProcessInfo.processInfo.environment["BP_TEST_REQUEST_COUNTS"] == "1",
                   let fixtures = AppServices.current.fixtures {
                    Text("Fixture requests \(fixtures.dispatched.values.reduce(0, +)), blocked \(fixtures.blocked.values.reduce(0, +))")
                        .accessibilityValue("Transfers \(fixtures.dispatched[.backgroundTransfer, default: 0])")
                }
                #endif
            }
            .tint(Color.lagoon)
            .navigationTitle("Episode filters").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct VisibleSearchRows {
    let episodes: [SearchRepository.EpisodeHit]
    let passages: [SearchRepository.PassageHit]

    init(episodes: [SearchRepository.EpisodeHit], passages: [SearchRepository.PassageHit],
         localOnly: Bool, localIDs: Set<String>) {
        self.episodes = localOnly ? episodes.filter { localIDs.contains($0.id) } : episodes
        self.passages = localOnly ? passages.filter { localIDs.contains($0.episode.id) } : passages
    }
}

private struct SearchResults: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Binding var query: SearchRepository.Query
    let ranking: AppModel.RankedSearch
    let term: String
    let question: AnswerQuestion?
    private var topicID: String? { query.topicIDs.first }
    let episodeOnly: Bool
    let hasGuests: Bool
    @State private var request = 0
    @State private var hasMore = false
    @State private var size = 20
    @State private var passages: [SearchRepository.PassageHit] = []
    @State private var page = SearchRepository.Page()
    @State private var evidence = AnswerEvidence.idle
    @State private var loading = true
    @State private var failed = false

    private var wholeLibrary: some View {
        NavigationLink(value: LibrarySearchRoute(phrase: term)) {
            Label("Search whole library", systemImage: "magnifyingglass")
                .font(.headline).foregroundStyle(Color.lagoon).frame(minHeight: 44)
        }
        .accessibilityHint("Opens Search with this phrase and no filters.")
    }

    private func reload() {
        if question != nil { app.answers.cancel() }
        evidence = .idle
        failed = false
        loading = true
        request += 1
    }

    private var shows: [Podcast] {
        if episodeOnly { return [] }
        if !term.isEmpty, app.search != nil, page.next != nil || !(loading || failed) { return page.shows }
        // The small catalog is available even during first-run indexing.
        return app.catalog.filter {
            (topicID == nil || app.topic(for: $0)?.id == topicID)
                && $0.matchesTitleOrCreator(term)
        }
    }

    var body: some View {
        let matches = shows
        let ready = app.downloads.readyAudio(for: page.episodes.map(\.id) + passages.map(\.episode.id))
        let (local, checking) = ranking.availability(for: ready)
        let rows = VisibleSearchRows(episodes: page.episodes, passages: passages, localOnly: query.localOnly, localIDs: local)
        let noRelatedPassages = query.seedEpisodeID != nil && !term.isEmpty && rows.passages.isEmpty
            && !loading && !checking && !failed && app.search != nil
        LazyVStack(alignment: .leading, spacing: 16) {
            if case .failed = evidence {
                Button("Discussion excerpts unavailable. Try again") { evidence = .loading(UUID()) }
            } else if let question, !evidence.sources.isEmpty {
                AnswerPrompt(question: question, query: query, sources: $evidence.sources)
            }
            if !matches.isEmpty {
                heading("Shows")
                ForEach(matches) { show in
                    ShowLink(show: show)
                    if show.title.localizedStandardCompare(term) == .orderedSame,
                       !evidence.sources.contains(where: { $0.post?.id == show.commentID }) {
                        DiscussionSource(show: show, explainMissingText: show.id == question?.show?.id
                                         && evidence.missingText)
                    }
                }
            }
            if !rows.episodes.isEmpty {
                heading("Episodes")
                ForEach(rows.episodes) { hit in
                    let available = local.contains(hit.id)
                    result(for: hit) {
                        HStack {
                            episode(hit, local: available)
                            if query.seedEpisodeID != nil && available {
                                PlayButton(episode: hit.episode, localOnly: true)
                            }
                        }
                    }
                }
            }
            if !rows.passages.isEmpty {
                heading("Transcripts")
                ForEach(rows.passages) { hit in
                    result(for: hit.parent) {
                        passage(hit, local: local.contains(hit.episode.id))
                    }
                }
            }
            if !page.comments.isEmpty, app.discussion != nil {
                heading("Discussion matches")
                ForEach(page.comments) { hit in
                    NavigationLink(value: DiscussionRoute(id: hit.post)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(app.shows[hit.showID]?.title ?? "Hacker News", systemImage: "text.bubble")
                                .font(.headline).foregroundStyle(Color.lagoon)
                            Text(hit.snippet).font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 17))
                    }
                    .multilineTextAlignment(.leading).buttonStyle(.plain)
                    .accessibilityIdentifier("comment." + hit.id)
                }
            }
            if app.searchFailed || failed {
                Button("Full search unavailable. Try again") {
                    if app.searchFailed { Task { await app.prepareSearch() } }
                    else { reload() }
                }
            } else if (episodeOnly || !term.isEmpty) && (loading || checking || app.search == nil) {
                ProgressView(app.search == nil ? "Preparing search…" : "Searching…")
            } else if page.next != nil || hasMore {
                Button("More results") {
                    size += 20
                    reload()
                }.frame(minHeight: 44)
            } else if !hasGuests && matches.isEmpty && rows.episodes.isEmpty && rows.passages.isEmpty && page.comments.isEmpty {
                ContentUnavailableView {
                    Label("No matches", systemImage: "magnifyingglass")
                } description: {
                    if noRelatedPassages {
                        Text("No related episodes or transcripts match this phrase and your filters.")
                    } else if topicID != nil && !episodeOnly {
                        Text("No results match this topic. Clear it to search all topics.")
                    } else {
                        Text(episodeOnly ? "No episode matches these filters. Try changing the time, topic or availability." : "Try a show name or a shorter phrase.")
                    }
                } actions: {
                    if topicID != nil { Button("Clear topic") { query.topicIDs.removeAll() } }
                    if query.localOnly { Button("Search all results") { query.localOnly = false } }
                    if noRelatedPassages { wholeLibrary }
                }
            }
        }
        .task(id: phase == .active ? ready : nil) {
            guard phase == .active else { return }
            await ranking.checkAudio(ready, using: app.downloads)
        }
        .onChange(of: phase) {
            if phase == .active && (query.localOnly || question != nil) {
                page = .init()
                size = 20
                reload()
            }
        }
        .onChange(of: app.library) { if episodeOnly { reload() } }
        .task(id: request) { await loadResults() }
        .task(id: evidence.request) { await loadEvidence() }
        // Keep this destination outside the lazy rows. Expanding evidence or
        // opening the mini player can move the footer across the visible edge.
        if noRelatedPassages && !rows.episodes.isEmpty {
            heading("Transcripts")
            Text("No related transcripts match this phrase and your filters.")
            wholeLibrary
        }
    }

    private func loadEvidence() async {
        guard let id = evidence.request, let question else { return }
        let result: AnswerEvidence
        do {
            result = .ready(try await app.answerSources(page: page, passages: passages, term: term, question: question))
        } catch {
            result = .failed
        }
        guard !Task.isCancelled, id == evidence.request else { return }
        evidence = result
    }

    private func loadResults() async {
        guard episodeOnly || (loading && !term.isEmpty), let repository = app.search else { return }
        var lookup = query
        lookup.term = term
        do {
            if page.next == nil && page.episodes.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
            let found = try await repository.passages(lookup, library: app.library, downloads: app.downloads,
                                                      using: app.embeddings, limit: size + 1)
            try Task.checkCancellation()
            passages = Array(found.prefix(size))
            hasMore = found.count > size
            if episodeOnly {
                let hits = try await ranking.run(lookup) { bounded in
                    try await repository.ranked(bounded, library: app.library, downloads: app.downloads, limit: size + 1)
                }
                try Task.checkCancellation()
                page.episodes = Array(hits.prefix(size))
                hasMore = hasMore || hits.count > size
            } else if page.next != nil || size == 20 {
                let result = try await repository.search(term, topicID: topicID, after: page.next)
                try Task.checkCancellation()
                if page.next == nil { page = result }
                else {
                    page.shows += result.shows
                    page.episodes += result.episodes
                    page.comments += result.comments
                    page.next = result.next
                }
            }
            if question?.allowsEvidence == true { evidence = .loading(UUID()) }
            loading = false
        } catch is EpisodeRepository.ExpiredCursor {
            page = SearchRepository.Page()
            failed = true
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            loading = false
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.beach(.title2)).accessibilityAddTraits(.isHeader)
    }

    // Keep a disclosure and its source link in the same lazy row as the result.
    private func result<Content: View>(for hit: SearchRepository.EpisodeHit, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            content()
            if let match = hit.sharedTopic { sharedTopic(match) }
            if let seed = query.seedShowID, let show = app.shows[seed],
               let other = app.shows[hit.episode.showID], !hit.supporters.isEmpty {
                SupporterEvidence(show: show, other: other, supporters: hit.supporters)
            }
        }
    }

    private func sharedTopic(_ match: SearchRepository.SharedTopic) -> some View {
        DisclosureGroup {
            Text(match.origin.inherited ? "Starting episode · Show topic" : "Starting episode · Publisher tag")
            Text(match.inherited ? "Suggested episode · Show topic" : "Suggested episode · Publisher tag")
        } label: {
            Label("Shared topic · \(match.origin.topic.label)", systemImage: "tag")
                .fontWeight(.semibold).foregroundStyle(Color.lagoon).frame(minHeight: 44)
        }
        .font(.subheadline)
    }

    private func passage(_ hit: SearchRepository.PassageHit, local: Bool) -> some View {
        NavigationLink(value: TranscriptRoute(episode: hit.episode, match: hit.match)) {
            VStack(alignment: .leading, spacing: 8) {
                Label(hit.episode.title, systemImage: "text.alignleft")
                    .font(.headline).foregroundStyle(Color.lagoon)
                Text(verbatim: hit.snippet).font(.body).lineSpacing(3)
                if let reason = hit.parent.recommendationReason {
                    Text(reason).font(.subheadline.bold()).foregroundStyle(Color.lagoon)
                }
                if hit.transcribedOnDevice {
                    Text("Transcribed on this device").font(.footnote).foregroundStyle(Color.mutedInk)
                }
                Text(local ? "Audio on this device" : "Text only")
                    .font(.footnote).foregroundStyle(Color.mutedInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 17))
        }
        .multilineTextAlignment(.leading).buttonStyle(.plain)
        .accessibilityIdentifier("passage." + hit.id)
    }

    private func episode(_ hit: SearchRepository.EpisodeHit, local: Bool) -> some View {
        let item = hit.episode
        return NavigationLink(value: DetailRoute(item)) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.headline)
                    if let show = app.shows[item.showID] { Text(show.title).font(.subheadline).foregroundStyle(Color.mutedInk) }
                    EpisodeFacts(episode: item).font(.caption)
                    if let reason = hit.recommendationReason {
                        Text(reason).font(.subheadline.bold()).foregroundStyle(Color.lagoon)
                    }
                    if let snippet = hit.snippet { Text(snippet).font(.subheadline) }
                    Label(local ? "Audio on this device" : "Listing only", systemImage: local ? "checkmark.circle" : "doc.text")
                        .font(.footnote.weight(.medium)).foregroundStyle(local ? Color.lagoon : Color.mutedInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }.contentShape(Rectangle())
        }
        .multilineTextAlignment(.leading).buttonStyle(.plain)
        .accessibilityIdentifier("episode." + hit.id)
    }
}

extension SearchRepository.EpisodeHit {
    var recommendationReason: String? {
        guard !supporters.isEmpty else { return nil }
        return SupporterEvidence.reason(supporters.count)
    }
}
