import SwiftUI

struct IntentReview: View {
    @Environment(AppModel.self) private var app
    let controls: SearchRepository.Query
    let session: SearchSession
    let apply: (SearchRepository.Query) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let draft = session.draft {
                // SwiftUI can read the outgoing controls after typing has cleared their draft.
                let binding = Binding(
                    get: { session.draft ?? draft },
                    set: { if session.query == controls { session.draft = $0 } })
                ReviewControls(intent: binding, request: controls.term, apply: apply)
            } else {
                ProgressView("Reading filters…")
            }
        }
        .task {
            guard session.draft == nil else { return }
            let result = await interpret(controls, topics: app.selectableTopics, catalog: app.catalog)
            if !Task.isCancelled, session.query == controls { session.draft = result }
        }
        .onChange(of: session.draft) { app.answers.cancel() }
        .onDisappear { app.answers.cancel() }
    }

    @concurrent
    private func interpret(_ query: SearchRepository.Query, topics: [Topic], catalog: [Podcast]) async -> SearchIntent {
        SearchIntent(query.term, controls: query, topics: topics, catalog: catalog)
    }
}

private struct ReviewControls: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryPresentation.self) private var presentation
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var intent: SearchIntent
    let request: String
    let apply: (SearchRepository.Query) -> Void

    var body: some View {
        let mix = intent.minutes != nil
        Text(mix ? "Your listening mix" : "Review filters").font(.beach(.title2)).accessibilityAddTraits(.isHeader)
        if let warning = intent.warning {
            Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Color.ink)
            Text(verbatim: request).font(.reading(.subheadline))
        }
        TextField("Episode keyword or phrase", text: $intent.query.term)
            .textFieldStyle(.roundedBorder).submitLabel(.done)
        if !SearchIntent.fits(intent.query.term) {
            Text("Shorten the keyword phrase.").foregroundStyle(Color.ink)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 150))], alignment: .leading) {
            Menu {
                Button("Search without a mix") { intent.minutes = nil }
                ForEach(SearchIntent.budgets, id: \.self) { minutes in
                    Button("\(minutes) minutes total") { intent.minutes = minutes; intent.query.localOnly = true }
                }
            } label: {
                Text(intent.minutes.map { "\($0) min total" } ?? "No total limit")
            }
            .accessibilityIdentifier("intent.total")
            MixTopicMenu(selection: $intent.query.topicIDs) { Text($0 ?? "All topics") }
                .accessibilityIdentifier("intent.topics")
            Button(intent.query.unfinished ? "Unfinished only" : "Include finished") { intent.query.unfinished.toggle() }
            Button(intent.query.localOnly ? "Downloads only" : "All results") { intent.query.localOnly.toggle() }
                .disabled(mix)
            EpisodeChips(query: $intent.query)
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).tint(.lagoon)
        if let id = intent.query.seedShowID, let show = app.shows[id] {
            Text(intent.query.requireShared ? "Shared recommendations with \(show.title)" : "Prefer recommendations with \(show.title)")
        }
        Text("Times use remaining audio at \(app.library.rate.formatted())×. Mixes use verified downloads.")
            .font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
        if intent.warning != nil {
            Button("Use only the filters shown") { intent.warning = nil }.frame(minHeight: 44)
        } else if app.answers.readiness == .ready, !intent.query.term.isEmpty, intent.canApply {
            suggestions
        }
        Button {
            app.answers.cancel()
            if let minutes = intent.minutes {
                presentation.present(.sheet(.mix(.init(minutes: minutes, query: intent.query))))
            } else {
                apply(intent.query)
            }
        } label: {
            Label(mix ? "Preview mix" : "Apply filters", systemImage: mix ? "music.note.list" : "magnifyingglass")
                .frame(maxWidth: .infinity)
        }
        .disabled(!intent.canApply)
        .primaryAction().controlSize(.large)
    }

    @ViewBuilder private var suggestions: some View {
        let answers = app.answers
        if answers.state == .working {
            Button("Cancel suggestions") { answers.cancel() }
        } else {
            Button("Suggest filters on this device") {
                answers.suggestFilters(for: intent, topics: app.selectableTopics, catalog: app.catalog)
            }
            switch answers.state {
            case .filters(let choice):
                let names = app.selectableTopics.filter { choice.query.topicIDs.contains($0.id) }.map(\.label)
                let show = choice.query.showID.flatMap { app.shows[$0]?.title }
                Text(([choice.query.term, show ?? ""] + names).filter { !$0.isEmpty }.joined(separator: " · "))
                Button("Use suggestion") { intent = choice; answers.cancel() }
            case .refused:
                Text("The model declined. Edit the filters manually.")
            case .noMatch, .interrupted:
                Text("Couldn’t verify suggestions. Edit the filters manually.")
            default: EmptyView()
            }
        }
    }
}

struct EpisodeChips: View {
    @Environment(AppModel.self) private var app
    @Binding var query: SearchRepository.Query

    var body: some View {
        Menu {
            Button("No episode limit") { query.maxMinutes = nil }
            ForEach([5, 10, 15, 20, 30, 45, 60, 90, 120, 180], id: \.self) { minutes in
                Button("\(minutes) min each") { query.maxMinutes = minutes }
            }
        } label: {
            Text(query.maxMinutes.map { "\($0) min each" } ?? "No episode limit")
        }
        .accessibilityIdentifier("intent.each")
        Menu {
            Picker("Show", selection: $query.showID) {
                Text("All shows").tag(String?.none)
                ForEach(app.catalog) { Text($0.title).tag(Optional($0.id)) }
            }
        } label: {
            Text(query.showID.flatMap { app.shows[$0]?.title } ?? "All shows")
        }
        .accessibilityIdentifier("intent.show")
    }
}
