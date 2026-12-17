import Relate
import XCTest
@testable import RelatedPodcasts

final class GuestCreditTests: EpisodeFixtureTests {
    private let profile = "https://fixtures.invalid/people/one"
    private let alias = "https://fixtures.invalid/people/other"

    private func person(_ name: String, _ attributes: String) -> String {
        "<p:person \(attributes)>\(name)</p:person>"
    }

    private func feed(_ credits: [String], channel: String = "") -> String {
        let items = credits.enumerated().map { index, people in
            """
            <item><guid>\(index)</guid><title>Story \(index)</title><description>Ari West is mentioned.</description>
            \(people)<enclosure url="https://fixtures.invalid/clip.m4a"/></item>
            """
        }.joined()
        return """
        <rss xmlns:p="https://podcastindex.org/namespace/1.0"><channel>\(channel)\(items)</channel></rss>
        """
    }

    @discardableResult
    private func publish(_ xml: String, show: Podcast, to repository: EpisodeRepository) async throws -> FeedUpdate {
        let client = FeedClient(transport: { request in
            (Data(xml.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        return try await FeedRefresh(client: client).refresh(show, in: repository, manual: true)
    }

    private func open(_ url: URL) async throws -> (EpisodeRepository, [Podcast], Library) {
        let store = try await LibraryStore.open(at: url)
        let (shows, library) = try await store.load(catalog: catalog())
        return (EpisodeRepository(store: store), shows, library)
    }

    func testDistinctShowsAliasesDuplicatesAndUnfollowAfterReopen() async throws {
        let url = try temporaryStore()
        let first = person("Ari West", "role=\"Guest\" id=\"42\" href=\"\(profile)\"")
        let second = person("A. West", "role=\"guest\" href=\"\(alias)\"")
        do {
            let (repo, shows, before) = try await open(url)
            var following = before
            following.following = Set(shows.map(\.id))
            try await repo.store.save(following, replacing: before)
            try await publish(feed([first + first, first, ""]), show: shows[0], to: repo)
            let one = try await repo.guestDirectory()
            XCTAssertTrue(one.guests.isEmpty)
            XCTAssertEqual(one.credited, 2)
            try await publish(feed([second]), show: shows[1], to: repo)
            let unchanged = try await publish(feed([second]), show: shows[1], to: repo)
            XCTAssertNil(unchanged.revision)
            try await repo.store.checkpoint()
        }
        let (repo, shows, following) = try await open(url)
        let withoutReview = try await repo.guestDirectory()
        XCTAssertTrue(withoutReview.guests.isEmpty)
        let result = try await repo.guestDirectory(aliases: [alias: profile])
        XCTAssertEqual(result.total, 4)
        XCTAssertEqual(result.credited, 3)
        XCTAssertEqual(result.guests.map(\.id), [profile])
        let guest = try XCTUnwrap(result.guests.first)
        XCTAssertEqual(guest.name, "Ari West")
        XCTAssertTrue(guest.matches("A. West"))
        XCTAssertEqual(guest.shows, shows.map(\.id).sorted())
        XCTAssertEqual(Set(guest.appearances.map(\.id)).count, 3)
        let evidence = try XCTUnwrap(guest.appearances.first { $0.credit.profile == profile })
        XCTAssertEqual(evidence.credit.attributes, ["role": "Guest", "id": "42", "href": profile])
        let rows = try await repo.store.db.read("MATCH (:Episode)-[:FEATURES]->(:Person) RETURN count(*) AS total")
        XCTAssertEqual(try rows.single().get("total", as: Int.self), 3)
        var one = following
        one.following.remove(shows[1].id)
        try await repo.store.save(one, replacing: following)
        let fewer = try await repo.guestDirectory(aliases: [alias: profile])
        XCTAssertTrue(fewer.guests.isEmpty)
        XCTAssertEqual(fewer.total, 3)
        XCTAssertEqual(fewer.credited, 2)
    }

    func testHostChannelMentionsAndNamesakesDoNotQualify() async throws {
        let url = try temporaryStore()
        let guest = person("Ari West", "role=\"guest\" href=\"\(profile)\"")
        let unsafe = person("Ari West", "role=\"guest\" href=\"https://fixtures.invalid/\"")
        let local = person("Ari West", "role=\"guest\" id=\"42\"")
        let ambiguous = person("Ari West", "role=\"guest\" href=\"\(alias)\" id=\"\(profile)\"")
        let unresolved = unsafe + local + ambiguous + person("Ari West", "role=\"guest\"")
        let host = person("Ari West", "href=\"\(profile)\"") + person("Ari West", "role=\"host\" href=\"\(profile)\"")
        do {
            let (repo, shows, before) = try await open(url)
            var following = before
            following.following = Set(shows.map(\.id))
            try await repo.store.save(following, replacing: before)
            try await publish(feed([guest + unresolved]), show: shows[0], to: repo)
            let namesake = person("Ari West", "role=\"guest\" href=\"\(alias)\"")
            try await publish(feed([host + namesake + unresolved, "", "<other>\(guest)</other>"], channel: guest),
                              show: shows[1], to: repo)
            try await repo.store.checkpoint()
        }
        let (repo, _, _) = try await open(url)
        let result = try await repo.guestDirectory()
        XCTAssertTrue(result.guests.isEmpty)
        XCTAssertEqual(result.total, 4)
        XCTAssertEqual(result.credited, 2)
        let hosts = try await repo.store.db.read("""
            MATCH (p:Podcast)-[:PUBLISHED]->(:Episode)-[f:FEATURES {role:'host'}]->(:Person)
            RETURN p.channelCredits AS channel, f.evidence AS evidence
            """)
        XCTAssertEqual(hosts.count, 2)
        let json: String = try XCTUnwrap(hosts.first).get("channel")
        let channel = try JSONDecoder().decode([FeedCredits.Credit].self, from: Data(json.utf8))
        XCTAssertEqual(channel.first?.profile, profile)
        XCTAssertEqual(channel.first?.role, "guest")
    }

    func testOldEntriesStayOutsideTheFeedWindowAndConditionalChecksKeepCredits() async throws {
        let (repo, shows, before) = try await open(temporaryStore())
        let show = shows[0]
        var following = before
        following.following = [show.id]
        try await repo.store.save(following, replacing: before)
        let xml = feed(Array(repeating: person("Ari West", "role=\"guest\" id=\"\(profile)\""), count: 102))
        let first = try await publish(xml, show: show, to: repo)
        XCTAssertEqual(first.changed.count, 100)
        let second = try await publish(xml, show: show, to: repo)
        XCTAssertNil(second.revision)
        _ = try await repo.publish(nil, for: show, status: second.status)
        let credits = try await repo.guestDirectory()
        XCTAssertEqual(credits.total, 100)
        XCTAssertEqual(credits.credited, 100)
        XCTAssertTrue(credits.guests.isEmpty)
    }

    func testOnlyCreditChangesAndRemovalRetireEvidence() async throws {
        let url = try temporaryStore()
        let credit = person("Ari West", "role=\"guest\" href=\"\(profile)\"")
        do {
            let (repo, shows, before) = try await open(url)
            var following = before
            following.following = Set(shows.map(\.id))
            try await repo.store.save(following, replacing: before)
            for show in shows { try await publish(feed([credit]), show: show, to: repo) }
            try await repo.store.checkpoint()
        }
        do {
            let (repo, shows, _) = try await open(url)
            let matches = try await repo.guestDirectory()
            XCTAssertEqual(matches.guests.map(\.id), [profile])
            let arts = try await repo.guestDirectory(topicID: "arts")
            XCTAssertTrue(arts.guests.isEmpty)
            let correction = try await publish(feed([person("Ari West", "role=\"host\" href=\"\(profile)\"")]),
                                               show: shows[0], to: repo)
            XCTAssertEqual(correction.changed.count, 1)
            XCTAssertNotNil(correction.revision)
            let corrected = try await repo.guestDirectory()
            XCTAssertTrue(corrected.guests.isEmpty)
            XCTAssertEqual(corrected.credited, 1)
            for show in shows { try await publish(feed([""]), show: show, to: repo) }
            try await repo.store.checkpoint()
        }
        let (repo, _, _) = try await open(url)
        let empty = try await repo.guestDirectory()
        XCTAssertEqual(empty.total, 2)
        XCTAssertEqual(empty.credited, 0)
        let people = try await repo.store.db.read("MATCH (n:Person) RETURN n")
        XCTAssertTrue(people.isEmpty)
    }
}
