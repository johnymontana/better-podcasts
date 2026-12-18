import SwiftUI

@MainActor @Observable
final class SearchSession: Identifiable {
    let seed: Episode?
    var query: SearchRepository.Query {
        didSet {
            if query != oldValue {
                draft = nil
                size = 20
                position = nil
            }
        }
    }
    var draft: SearchIntent?
    var appliedTerm: String?
    var position: String?
    var size = 20
    var windowRevision = 0
    let ranking = AppModel.RankedSearch()

    init(seed: Episode? = nil, phrase: String? = nil) {
        self.seed = seed
        query = .init(term: phrase ?? "", seedShowID: seed?.showID, seedEpisodeID: seed?.id)
        appliedTerm = phrase
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(ListeningNavigation.self) private var navigation
    @Environment(LibraryPresentation.self) private var presentation
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var session: SearchSession
    @State private var availableHeight = CGFloat.infinity
    private var short: Bool { availableHeight < 440 }
    private var compactOptions: Bool { availableHeight < 240 }
    private var seed: Episode? { session.seed }
    private var query: SearchRepository.Query { session.query }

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
        return AnswerQuestion(term, catalog: app.catalog, query: query)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: short ? 6 : 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let seed {
                            Text(seed.title).font(.beach(.title)).accessibilityAddTraits(.isHeader)
                            SearchField(text: $session.query.term, prompt: "Filter similar episodes")
                        } else {
                            if !short { PostcardTitle(title: "Search") }
                            SearchField(text: $session.query.term, prompt: "Shows, episodes, comments")
                        }
                    }.id("searchStart")
                    if seed == nil, session.appliedTerm != term && SearchIntent.recognizes(term) {
                        IntentReview(controls: query, session: session) { filters in
                            session.appliedTerm = filters.term
                            session.query = filters
                        }
                        .id(query)
                        AnswerPreference()
                    } else {
                        ordinarySearch
                    }
                }
                .padding(.horizontal, 20).padding(.top, short ? 6 : 12).padding(.bottom, short ? 6 : 34)
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .scrollPosition(id: Binding(
                get: { session.position },
                set: { if let position = $0 { session.position = position } }
            ), anchor: .top)
            .onAppear {
                if let position = session.position { proxy.scrollTo(position, anchor: .top) }
            }
            .onChange(of: session.windowRevision) {
                if let position = session.position { proxy.scrollTo(position, anchor: .top) }
            }
            .onChange(of: query) {
                proxy.scrollTo("searchStart", anchor: .top)
            }
        }
        // Leave the first match above the mini player when the iPad keyboard opens.
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height - proxy.safeAreaInsets.top - proxy.safeAreaInsets.bottom
        } action: { availableHeight = $0 }
        .accessibilityIdentifier("search.scroll")
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle(seed == nil ? "" : "More like this")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: term) { if session.appliedTerm != term { session.appliedTerm = nil } }
    }

    private func suggestion(_ phrase: String, icon: String) -> some View {
        Button { session.query.term = phrase } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 28).foregroundStyle(Color.lagoon).accessibilityHidden(true)
                Text(phrase).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.left").font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain).multilineTextAlignment(.leading)
    }

    @ViewBuilder private var searchControls: some View {
        AvailabilityPicker(localOnly: $session.query.localOnly)
        let controls = typeSize >= .xxLarge || term.hasSuffix("?")
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 18))
        controls {
            Button { presentation.present(.sheet(.filters(session))) } label: {
                Label("Filters", systemImage: "slider.horizontal.3")
                    .font(.beach(.subheadline)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
            }
            if seed == nil { AnswerPreference(searchTerm: term) }
        }
    }

    @ViewBuilder private var ordinarySearch: some View {
        if compactOptions {
            DisclosureGroup("Search options") { searchControls }
                .font(.beach(.subheadline)).frame(minHeight: 44)
        } else {
            searchControls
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
        if !query.episodeOnly, question?.show == nil, app.library.following.count > 1 {
            GuestResults(topicID: query.topicIDs.first) { directory in
                let guests = directory?.guests.filter { $0.matches(term) } ?? []
                ForEach(term.isEmpty ? Array(guests.prefix(1)) : guests) { guest in
                    GuestLink(guest: guest, spotlight: term.isEmpty, topicID: query.topicIDs.first)
                }
                results(question: question, guestsCheckedAndEmpty: directory != nil && guests.isEmpty)
            }
        } else {
            results(question: question)
        }
    }

    private func results(question: AnswerQuestion?, guestsCheckedAndEmpty: Bool = true) -> some View {
        let asking = question != nil
        let prefix = "Where do they discuss "
        let location = asking && term.hasSuffix("?") && term.lowercased().hasPrefix(prefix.lowercased())
        let phrase = location ? String(term.dropFirst(prefix.count).dropLast()) : term
        return SearchResults(session: session, compactOptions: compactOptions,
                             term: question?.show?.title ?? phrase,
                             question: question, guestsCheckedAndEmpty: guestsCheckedAndEmpty)
            .transformEnvironment(\.showsArchie) { $0 = $0 && session === navigation.search }
            .onDisappear { app.answers.cancel() }
            .id(query).id(asking).id(app.snapshot?.id).id(app.feedRevision)
            .id(app.transcriptRevision).id(app.discussionRevision).id(app.search != nil).id(app.indexWork != nil)
    }

    @ViewBuilder private var activeFilters: some View {
        Text(summary).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
        Button("Clear filters") { session.query = .init(term: query.term, seedEpisodeID: seed?.id) }
            .font(.beach(.subheadline)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
    }
}

struct AvailabilityPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var localOnly: Bool

    var body: some View {
        if typeSize.isAccessibilitySize {
            Toggle("On this device", isOn: $localOnly).tint(nil)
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

struct EpisodeFilters: View {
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
            .font(.beach(.subheadline)).padding(.horizontal, 15).frame(minHeight: 44)
            .foregroundStyle(selected ? Color.actionInk : Color.ink)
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
            .font(.reading()).foregroundStyle(Color.ink)
            .scrollContentBackground(.hidden).background(Color.sand)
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
    let session: SearchSession
    let compactOptions: Bool
    private var query: SearchRepository.Query { session.query }
    private var ranking: AppModel.RankedSearch { session.ranking }
    private var size: Int { session.size }
    let term: String
    let question: AnswerQuestion?
    private var topicID: String? { query.topicIDs.first }
    let guestsCheckedAndEmpty: Bool
    @State private var request = 0
    @State private var hasMore = false
    @State private var loaded = 0
    @State private var passages: [SearchRepository.PassageHit] = []
    @State private var page = SearchRepository.Page()
    @State private var evidence = AppModel.AnswerEvidence()
    @State private var loading = true
    @State private var failed = false

    private var wholeLibrary: some View {
        DestinationLink(value: DetailRoute(SearchSession(phrase: term))) {
            Label("Search whole library", systemImage: "magnifyingglass")
                .font(.beach(.headline)).foregroundStyle(Color.lagoon).frame(minHeight: 44)
        }
        .accessibilityHint("Opens Search with this phrase and no filters.")
    }

    private func reload() {
        if question != nil { app.answers.cancel() }
        evidence.reset()
        failed = false
        loading = true
        request += 1
    }

    private var shows: [Podcast] {
        if query.episodeOnly { return [] }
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
            if evidence.failed {
                Button("Discussion excerpts unavailable. Try again") { evidence.retry() }
            } else if let question, let snapshot = evidence.snapshot, !snapshot.sources.isEmpty {
                // Insert the prompt and its sources as one row. At large text sizes
                // separate lazy rows can loop while replacing the show’s discussion link.
                VStack(alignment: .leading, spacing: 16) {
                    AnswerPrompt(question: question, query: query, sources: snapshot.sources) { source in
                        evidence.invalidate(source, from: snapshot.id)
                    }
                }
            }
            if !matches.isEmpty {
                if !compactOptions { heading("Shows") }
                ForEach(matches) { show in
                    ShowLink(show: show).id("show." + show.id)
                    if show.title.localizedStandardCompare(term) == .orderedSame,
                       evidence.snapshot?.sources.contains(where: { $0.post?.id == show.commentID }) != true {
                        DiscussionSource(show: show, explainMissingText: show.id == question?.show?.id
                                         && evidence.snapshot?.sources.isEmpty == true)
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
                    }.id("episode." + hit.id)
                }
            }
            if !rows.passages.isEmpty {
                heading("Transcripts")
                ForEach(rows.passages) { hit in
                    result(for: hit.parent) {
                        passage(hit, local: local.contains(hit.episode.id))
                    }.id("passage." + hit.id)
                }
            }
            if !page.comments.isEmpty, app.discussion != nil {
                heading("Discussion matches")
                ForEach(page.comments) { hit in
                    DestinationLink(value: DiscussionRoute(id: hit.post)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(app.shows[hit.showID]?.title ?? "Hacker News", systemImage: "text.bubble")
                                .font(.beach(.headline)).foregroundStyle(Color.lagoon)
                            Text(hit.snippet).font(.reading(.subheadline))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 17))
                    }
                    .multilineTextAlignment(.leading).buttonStyle(.plain)
                    .accessibilityIdentifier("comment." + hit.id).id("comment." + hit.id)
                }
            }
            if app.searchFailed || failed {
                Button("Full search unavailable. Try again") {
                    if app.searchFailed { Task { await app.prepareSearch() } }
                    else { reload() }
                }
            } else if (query.episodeOnly || !term.isEmpty) && (loading || checking || app.search == nil) {
                ProgressView(app.search == nil ? "Preparing search…" : "Searching…")
            } else if page.next != nil || hasMore {
                Button("More results") {
                    session.size += 20
                    reload()
                }.frame(minHeight: 44)
            } else if !loading, guestsCheckedAndEmpty, matches.isEmpty, rows.episodes.isEmpty,
                      rows.passages.isEmpty, page.comments.isEmpty, !evidence.failed,
                      evidence.requestID == nil, evidence.snapshot?.sources.isEmpty != false {
                noMatches(related: noRelatedPassages)
            }
        }
        .scrollTargetLayout()
        .task(id: phase == .active ? ready : nil) {
            guard phase == .active else { return }
            await ranking.checkAudio(ready, using: app.downloads)
        }
        .onChange(of: phase) {
            if phase == .active && (query.localOnly || question != nil) {
                page = .init()
                loaded = 0
                session.size = 20
                reload()
            }
        }
        .onChange(of: app.library) { if query.episodeOnly { reload() } }
        .task(id: request) { await loadResults() }
        .task(id: evidence.requestID) { await evidence.load() }
        // Keep this destination outside the lazy rows. Expanding evidence or
        // opening the mini player can move the footer across the visible edge.
        if noRelatedPassages && !rows.episodes.isEmpty {
            heading("Transcripts")
            Text("No related transcripts match this phrase and your filters.")
            wholeLibrary
        }
    }

    private func noMatches(related: Bool) -> some View {
        ContentUnavailableView {
            HStack(spacing: 12) {
                heading("No matches")
                if !app.preparingSnapshot, app.snapshotError == nil, !app.discussionFailed, app.indexWork == nil {
                    Archie(width: 42)
                }
            }
        } description: {
            if related {
                Text("No related episodes or transcripts match this phrase and your filters.")
            } else if topicID != nil && !query.episodeOnly {
                Text("No results match this topic. Clear it to search all topics.")
            } else {
                Text(query.episodeOnly ? "No episode matches these filters. Try changing the time, topic or availability." : "Try a show name or a shorter phrase.")
            }
        } actions: {
            VStack {
                if topicID != nil { Button("Clear topic") { session.query.topicIDs.removeAll() } }
                if query.localOnly { Button("Search all results") { session.query.localOnly = false } }
                if !query.episodeOnly && topicID == nil {
                    Button("Clear search") { session.query.term = "" }
                        .accessibilityIdentifier("search.miss.clear")
                }
            }
            .buttonStyle(.bordered).controlSize(.large)
            if related { wholeLibrary }
        }
    }

    private func loadResults() async {
        // Use one filter snapshot for passages and the matching result page.
        var lookup = query
        let episodeOnly = lookup.episodeOnly
        guard episodeOnly || (loading && !term.isEmpty), let repository = app.search else { return }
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
            } else {
                // After reflow, rebuild the same window before restoring the leading row.
                while loaded < size && (loaded == 0 || page.next != nil) {
                    let result = try await repository.search(lookup.term, topicID: lookup.topicIDs.first, after: page.next)
                    try Task.checkCancellation()
                    page.shows += result.shows
                    page.episodes += result.episodes
                    page.comments += result.comments
                    page.next = result.next
                    loaded += 20
                }
            }
            if request == 0 { session.windowRevision += 1 }
            evidence.prepare(question, page: page, passages: passages, term: term, using: app)
            loading = false
        } catch is EpisodeRepository.ExpiredCursor {
            page = SearchRepository.Page()
            loaded = 0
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
        .font(.reading(.subheadline))
    }

    private func passage(_ hit: SearchRepository.PassageHit, local: Bool) -> some View {
        DestinationLink(value: TranscriptRoute(episode: hit.episode, match: hit.match)) {
            VStack(alignment: .leading, spacing: 8) {
                Label(hit.episode.title, systemImage: "text.alignleft")
                    .font(.beach(.headline)).foregroundStyle(Color.lagoon)
                Text(verbatim: hit.snippet).font(.reading()).lineSpacing(3)
                if let reason = hit.parent.recommendationReason {
                    Text(reason).font(.beach(.subheadline)).foregroundStyle(Color.lagoon)
                }
                if hit.transcribedOnDevice {
                    Text("Transcribed on this device").font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
                }
                Text(local ? "Audio on this device" : "Text only")
                    .font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 17))
        }
        .multilineTextAlignment(.leading).buttonStyle(.plain)
        .accessibilityIdentifier("passage." + hit.id)
    }

    private func episode(_ hit: SearchRepository.EpisodeHit, local: Bool) -> some View {
        let item = hit.episode
        return DestinationLink(value: DetailRoute(item)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    if let show = app.shows[item.showID] {
                        Text(show.title).font(.beach(.caption)).foregroundStyle(Color.lagoon)
                            .accessibilityLabel("Episode from \(show.title)")
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.mutedInk)
                        .accessibilityHidden(true)
                }
                Text(item.title).font(.beach(.headline))
                EpisodeFacts(episode: item).font(.reading(.caption))
                if let reason = hit.recommendationReason {
                    Text(reason).font(.beach(.subheadline)).foregroundStyle(Color.lagoon)
                }
                if let snippet = hit.snippet { Text(snippet).font(.reading(.subheadline)) }
                Label(local ? "Audio on this device" : "Listing only", systemImage: local ? "checkmark.circle" : "doc.text")
                    .font(.reading(.footnote)).foregroundStyle(local ? Color.verified : Color.mutedInk)
            }
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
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
