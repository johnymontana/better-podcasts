import SwiftUI

struct SearchScreen: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool

    private var term: String { demo.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var available: [Episode] { demo.episodes.filter { !demo.localOnly || demo.isLocal($0) } }

    var body: some View {
        @Bindable var demo = demo
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        heading("Search", .largeTitle)
                        searchField
                        if typeSize.isAccessibilitySize {
                            Toggle("On this device", isOn: $demo.localOnly).tint(nil)
                        } else {
                            Picker("Availability", selection: $demo.localOnly) {
                                Text("All results").tag(false)
                                Text("On this device").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .id("searchStart")

                    if term.isEmpty && !demo.localOnly {
                        suggestions
                    } else {
                        results
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 34)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition(id: Binding(
                get: { demo.searchPosition },
                set: { position in
                    // Ignore the outgoing column's empty layout while changing width.
                    if let position { demo.searchPosition = position }
                }
            ), anchor: .top)
            .onAppear {
                if let position = demo.searchPosition { proxy.scrollTo(position, anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: demo.query) {
                demo.searchPosition = "searchStart"
                proxy.scrollTo("searchStart", anchor: .top)
            }
        }
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
    }

    private func heading(_ title: String, _ style: Font.TextStyle = .title2) -> some View {
        Text(title).font(.beach(style)).accessibilityAddTraits(.isHeader)
    }

    private var searchField: some View {
        @Bindable var demo = demo
        return HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.mutedInk)
                .accessibilityHidden(true).onTapGesture { editing = true }
            TextField("Shows, episodes, guests", text: $demo.query)
                .focused($editing)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { editing = false }
            if !demo.query.isEmpty {
                Button { demo.query = ""; editing = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.mutedInk)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 50)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.ink.opacity(0.12)))
    }

    @ViewBuilder private var suggestions: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading(demo.intelligence ? "Ask your library" : "Try a search")
            if !demo.intelligence {
                Text("On-device answers are off. You can still search and build a mix.")
                    .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
            }
            suggestion("bubble.left.and.bubble.right", "Why do people like Acquired?")
            Divider()
            suggestion("text.quote", "Visa’s network effects")
            Divider()
            suggestion("timer", "Build a 90-minute mix")
        }
        guestLink
        VStack(alignment: .leading, spacing: 14) {
            heading("Explore topics")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 150), spacing: 12)], spacing: 12) {
                ForEach(Set(demo.episodes.map(\.category)).sorted(), id: \.self) { topic in
                    Button { suggest(topic) } label: {
                        Label(topic, systemImage: topicSymbol(topic)).font(.beach(.subheadline))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 15))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func suggest(_ phrase: String) {
        editing = false
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { demo.query = phrase }
    }

    private func topicSymbol(_ topic: String) -> String {
        switch topic {
        case "Business": "chart.bar"
        case "Culture": "theatermasks"
        case "History": "books.vertical"
        case "Design": "pencil.and.ruler"
        case "Science": "atom"
        case "Technology": "cpu"
        default: "waveform"
        }
    }

    private func suggestion(_ symbol: String, _ text: String) -> some View {
        Button { suggest(text) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .frame(width: 28).foregroundStyle(Color.lagoon).accessibilityHidden(true)
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.left")
                    .font(.reading(.subheadline)).foregroundStyle(Color.mutedInk).accessibilityHidden(true)
            }
            .frame(minHeight: 46).contentShape(Rectangle())
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(.plain)
    }

    private var guestLink: some View {
        StudyLink(route: .guests(demo.localOnly)) {
            HStack(spacing: 14) {
                ZStack {
                    ForEach(Array(available.filter(\.isGuestSample).prefix(2).enumerated()), id: \.element.id) { offset, ep in
                        Cover(episode: ep, size: 48)
                            .rotationEffect(.degrees(offset == 0 ? -10 : 8))
                            .offset(x: offset == 0 ? -8 : 8)
                    }
                }
                .frame(width: 72, height: 66).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("GUEST SPOTLIGHT").font(.beach(.caption2)).tracking(1.2).foregroundStyle(Color.lagoon)
                    Text("Roman Mars").font(.beach(.title3))
                    Text("Sample appearances").font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
            }
            .padding(16)
            .background(Color.foam, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain).multilineTextAlignment(.leading)
    }

    // Deliberately narrow fixture matches. This target never calls an inference service.
    @ViewBuilder private var results: some View {
        let payments = ["payment", "money moves", "credit card"].contains { term.contains($0) }
        let passage = payments || term.contains("visa") || term.contains("network effects")
        let asksHN = term.contains("acquired") || term.contains("hacker news")
        let guest = !term.isEmpty && ("Roman Mars".localizedStandardContains(term) || term.contains("guest"))
        let mix = term.contains("minute") || term.contains("mix")
        let visa = available.first { $0.id == "visa" }
        let hasSource = (asksHN || passage) && visa != nil
        let sources = sourceMatches
        let shows = demo.shows.filter { item in
            !term.isEmpty && (item.show.localizedStandardContains(term) || item.author.localizedStandardContains(term))
                && available.contains { $0.show == item.show }
        }
        let hits = available.filter { ep in
            term.isEmpty || (ep.id == "visa" && (passage || asksHN))
                || (payments && ["cards", "banks", "coins"].contains(ep.id))
                || (guest && ep.isGuestSample)
                || [ep.title, ep.show, ep.summary, ep.category].contains { $0.localizedStandardContains(term) }
        }

        if !hits.isEmpty {
            heading(term.isEmpty ? "On this device" : "Episodes")
            if payments, visa != nil {
                Text("Related to payment networks").font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
            }
            ForEach(hits) { ep in EpisodeRow(episode: ep).id(ep.id) }
        }
        if mix {
            mixPreview
        }
        if asksHN, hasSource {
            discussion
        }
        if passage, let visa, demo.transcripts.contains(visa.id) {
            transcript(visa)
        }
        if guest, hits.contains(where: \.isGuestSample) {
            guestLink
        }
        if !shows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                heading("Shows")
                ForEach(shows) { ep in
                    StudyLink(route: .show(ep.show)) {
                        HStack(spacing: 12) {
                            Cover(episode: ep, size: 52).accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(ep.show).font(.beach(.headline))
                                Text(ep.author).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.mutedInk)
                        }
                    }
                    .multilineTextAlignment(.leading).buttonStyle(.plain)
                }
            }
        }
        if passage && !asksHN && hasSource { discussion }
        if !sources.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                heading("Discussion matches")
                ForEach(sources, id: \.post) { source in
                    StudyLink(route: .thread(source.name)) {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(source.name, systemImage: "text.bubble").font(.beach(.headline))
                            Text(source.excerpt).font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                        }
                    }
                    .buttonStyle(.plain).multilineTextAlignment(.leading)
                }
            }
        }
        if hits.isEmpty && shows.isEmpty && sources.isEmpty && !mix {
            ContentUnavailableView {
                HStack(spacing: 12) {
                    Text(demo.localOnly ? "No downloads found" : "No matches").font(.beach(.title2))
                    Archie(width: 42)
                }
            } description: {
                Text(demo.localOnly ? "Try including episodes without local audio." : "Try a show name, a topic or a shorter phrase.")
            } actions: {
                Button(demo.localOnly ? "Search all results" : "Clear search") {
                    if demo.localOnly { demo.localOnly = false } else { suggest("") }
                }
                .buttonStyle(.bordered).frame(minHeight: 44)
            }
        }
    }

    private var sourceMatches: [Sources] {
        guard term.count >= 3 else { return [] }
        var visited = Set<Int>()
        return available.compactMap { ep in
            guard let source = Sources.forShow(ep.show), source.post != 50876509,
                  source.excerpt.localizedStandardContains(term) || source.handle.localizedStandardContains(term),
                  visited.insert(source.post).inserted else { return nil }
            return source
        }
    }

    private var mixPreview: some View {
        let requested = term.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
        let minutes = requested.flatMap { [30, 45, 60, 90, 120, 180].contains($0) ? $0 : nil } ?? 90
        return VStack(alignment: .leading, spacing: 12) {
            heading("Your listening mix")
            Text(requested != nil && requested != minutes
                 ? "That time isn’t available in this preview. Pick a time and topics before you save."
                 : "Up to \(minutes) minutes from your downloads. Adjust the time and topics before you save.")
                .foregroundStyle(Color.mutedInk)
            Button {
                editing = false
                demo.budget = minutes
                demo.showMix = true
            } label: { PrimaryLabel("Preview mix", icon: "music.note.list") }
        }
    }

    private var discussion: some View {
        VStack(alignment: .leading, spacing: 10) {
            if demo.intelligence && (term.contains("why") || term.contains("?")) {
                Label("On-device answer · Example", systemImage: "sparkles")
                    .font(.beach(.subheadline)).foregroundStyle(Color.lagoon)
                Text("Two contributors recommended Acquired and Hardcore History. One also mentioned the Visa episode.")
            } else {
                heading("From Hacker News")
                Text("Original comment text is withheld. Check the local post and its links to Acquired and Hardcore History.")
            }
            StudyLink(route: .post(50877348)) {
                Label("Read the post and reply", systemImage: "text.bubble").font(.beach(.headline))
                    .frame(minHeight: 44)
            }
            .foregroundStyle(Color.lagoon)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 20))
    }

    private func transcript(_ episode: Episode) -> some View {
        StudyLink(route: .transcript(episode, "network effects")) {
            VStack(alignment: .leading, spacing: 8) {
                heading("In the transcript")
                Text("“The network effects work both ways. More places to pay bring more cardholders…”")
                Label("Visa · 12:40 · Sample passage", systemImage: "text.quote")
                    .font(.code()).accessibilityLabel("Visa, 12 minutes 40 seconds, sample passage").foregroundStyle(Color.lagoon)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color.seaGlass, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain).multilineTextAlignment(.leading)
        .accessibilityIdentifier("transcript.match")
    }
}

private extension Episode {
    var isGuestSample: Bool { id == "roman-search" || id == "roman-radio" }
}

struct GuestScreen: View {
    @Environment(Demo.self) private var demo
    var localOnly = false

    var body: some View {
        let credits = demo.episodes.filter { $0.isGuestSample && (!localOnly || demo.isLocal($0)) }
        let followed = credits.filter { demo.follows.contains($0.show) }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Roman Mars").font(.beach(.largeTitle)).accessibilityAddTraits(.isHeader)
                Text("Sample guest credits · \(followed) followed \(followed == 1 ? "show" : "shows")")
                    .foregroundStyle(Color.mutedInk)
                ForEach(credits) { ep in
                    Divider()
                    StudyLink(route: .show(ep.show)) {
                        HStack {
                            Text(ep.show).font(.beach(.title2))
                            Image(systemName: "chevron.right").font(.footnote.bold())
                        }
                        .frame(minHeight: 44)
                    }
                    .foregroundStyle(Color.ink)
                    EpisodeRow(episode: ep)
                    Label("Guest · Example episode credit", systemImage: "person.crop.circle")
                        .font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
                }
                if credits.isEmpty {
                    ContentUnavailableView("No downloaded appearances", systemImage: "arrow.down.circle")
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Guest appearances")
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(Color.ink)
        .background(Color.sand.ignoresSafeArea())
    }
}
