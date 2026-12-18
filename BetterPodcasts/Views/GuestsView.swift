import SwiftUI

struct GuestRoute: Hashable {
    let id: String
    let topicID: String?
}

struct GuestResults<Content: View>: View {
    @Environment(AppModel.self) private var app
    let topicID: String?
    @ViewBuilder let content: (GuestDirectory?) -> Content
    @State private var result: (revision: Revision, directory: GuestDirectory?)?
    @State private var retry = 0

    private struct Revision: Equatable {
        let followed: Set<String>
        let listings: LibraryStore.Revision?
        let topic: String?
        let retry: Int
    }

    private var revision: Revision {
        Revision(followed: app.library.following, listings: app.listingVersion, topic: topicID, retry: retry)
    }

    var body: some View {
        let requested = revision
        // Hide old rows and their actions immediately, even before the new task starts.
        let current = result?.revision == requested ? result : nil
        VStack(alignment: .leading, spacing: 16) {
            if current == nil {
                ProgressView("Checking credits…")
            } else if current?.directory == nil {
                Button("Couldn’t load guest credits. Try again") { retry += 1 }
            }
            content(current?.directory)
        }
        .task(id: requested) {
            let directory: GuestDirectory?
            do {
                directory = try await app.guestDirectory(topicID: topicID)
            } catch is CancellationError {
                return
            } catch {
                directory = nil
            }
            guard !Task.isCancelled, requested == revision else { return }
            result = (requested, directory)
        }
    }
}

struct GuestLink: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var size
    let guest: GuestDirectory.Guest
    var spotlight = false
    var topicID: String?

    var body: some View {
        DestinationLink(value: GuestRoute(id: guest.id, topicID: topicID)) {
            HStack(spacing: 14) {
                if !size.isAccessibilitySize {
                    ZStack {
                        ForEach(Array(guest.shows.prefix(2)), id: \.self) { id in
                            if let show = app.shows[id] {
                                let first = id == guest.shows.first
                                Cover(show: show, radius: 9).frame(width: 48)
                                    .rotationEffect(.degrees(first ? -10 : 8)).offset(x: first ? -8 : 8)
                            }
                        }
                    }.frame(width: 72, height: 66).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if spotlight {
                        Text("Guest spotlight").textCase(.uppercase)
                            .font(.beach(.caption2)).tracking(1.2).foregroundStyle(Color.lagoon)
                    }
                    Text(guest.name).font(.beach(.title3))
                    Text("\(guest.shows.count) followed shows").font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.mutedInk)
                    .accessibilityHidden(true)
            }
            .padding(16).background(Color.foam, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain).multilineTextAlignment(.leading)
        .accessibilityIdentifier("guest." + guest.name)
    }
}

struct GuestsView: View {
    @Environment(AppModel.self) private var app
    var person: String?
    var topicID: String?

    var body: some View {
        ScrollView {
            GuestResults(topicID: topicID) { directory in
                if let directory {
                    let guests = directory.guests.filter { person == nil || $0.id == person }
                    Text(person == nil ? "Across your shows" : guests.first?.name ?? "Across your shows")
                        .font(.beach(.largeTitle)).accessibilityAddTraits(.isHeader)
                    Text(directory.total == 1
                         ? "Verified guest credits in \(directory.credited) of 1 cached episode."
                         : "Verified guest credits in \(directory.credited) of \(directory.total) cached episodes.")
                        .foregroundStyle(Color.mutedInk)
                    if guests.isEmpty {
                        Text("No shared guests").font(.beach(.title2))
                        Text("A guest needs an episode credit on two shows you follow. Some publishers leave out roles or profile links.")
                            .foregroundStyle(Color.mutedInk)
                    } else if let guest = guests.first, person != nil {
                        evidence(guest)
                    } else {
                        ForEach(guests) { GuestLink(guest: $0) }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading).padding(20).frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.ink).background(Color.sand.ignoresSafeArea())
        .navigationTitle(person == nil ? "Guests" : "Guest appearances")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func evidence(_ guest: GuestDirectory.Guest) -> some View {
        #if DEBUG
        if app.canWithdrawGuestFixture {
            Button("Withdraw review") {
                Task {
                    do { try await app.withdrawGuestFixture() }
                    catch { app.error = "Couldn’t withdraw the test review." }
                }
            }
        }
        #endif
        Text("\(guest.shows.count) followed shows").foregroundStyle(Color.mutedInk)
        ForEach(guest.shows, id: \.self) { id in
            if let show = app.shows[id] {
                Divider()
                NavigationLink(value: DetailRoute(ShowSession(show))) {
                    HStack {
                        Text(show.title).font(.beach(.title2))
                        Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true)
                    }.frame(minHeight: 44)
                }
                .accessibilityIdentifier("credit." + id)
                .buttonStyle(.plain)
                ForEach(guest.appearances.filter { $0.episode.showID == id }) { item in
                    EpisodeRow(episode: item.episode)
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Guest · \(item.credit.name)", systemImage: "person.crop.circle")
                        if let profile = item.credit.profile { Text(verbatim: profile) }
                    }.font(.reading(.footnote)).foregroundStyle(Color.mutedInk)
                }
            }
        }
    }
}
