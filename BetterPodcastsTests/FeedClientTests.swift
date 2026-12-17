import XCTest
@testable import RelatedPodcasts

final class FeedClientTests: XCTestCase {
    private func parse(_ xml: String, showID: String = "show") throws -> [Episode] {
        let show = Podcast(
            id: showID, title: "Example", author: "Author",
            artwork: URL(string: "https://example.org/art.jpg")!,
            feed: URL(string: "https://example.org/feed.xml")!,
            category: "Science", commentID: 50876124
        )
        return try FeedClient.parse(XMLParser(data: Data(xml.utf8)), for: show)
    }

    func testRSS() throws {
        let episodes = try parse("""
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel><title>Show name</title>
            <item>
              <title>First &amp; oldest</title>
              <pubDate>Wed, 01 Jan 2025 12:00:00 PST</pubDate>
              <enclosure url="https://example.org/start.mp3"/>
              <itunes:duration>07:08</itunes:duration>
            </item>
            <item>
              <title><![CDATA[Rock &amp; Roll]]></title>
              <description><![CDATA[<p>Host&nbsp;&amp; <b>guest</b></p><p>It&#8217;s &#x1F3B5;!</p>]]></description>
              <pubDate>Thu, 2 Jan 2025 06:00:00 -0700</pubDate>
              <itunes:duration>01:02:03</itunes:duration>
              <enclosure url="http://example.org/new.mp3?x=1&amp;y=2" type="audio/mpeg"/>
            </item>
          </channel>
        </rss>
        """)
        XCTAssertEqual(episodes.map(\.title), ["Rock & Roll", "First & oldest"])
        XCTAssertEqual(episodes.map(\.duration), [3723, 428])
        XCTAssertEqual(episodes.first?.showID, "show")
        XCTAssertEqual(episodes.first?.audioURL.absoluteString, "https://example.org/new.mp3?x=1&y=2")
        XCTAssertEqual(episodes.first?.summary, "Host & guest\nIt’s 🎵!")
        XCTAssertEqual(episodes.first?.published, ISO8601DateFormatter().date(from: "2025-01-02T13:00:00Z"))
        XCTAssertEqual(episodes.last?.published, ISO8601DateFormatter().date(from: "2025-01-01T20:00:00Z"))
    }

    func testAtomAndMediaRSS() throws {
        let episodes = try parse("""
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/">
          <entry><id>urn:1</id><title>Latest</title>
            <link href="https://example.org/blog" rel="alternate"/>
            <link href="/listen.m4a" rel="enclosure" type="audio/mp4"/>
            <published>2026-01-20T02:03:04.500Z</published>
            <summary><div><p>One</p><p>Two</p></div></summary>
          </entry>
          <entry><title>Old</title><media:content url="//example.org/audio" medium="audio" duration="12.5"/>
            <updated>2025-01-20T02:03:04Z</updated>
          </entry>
        </feed>
        """)
        XCTAssertEqual(episodes.map(\.title), ["Latest", "Old"])
        XCTAssertTrue(episodes.allSatisfy { $0.published != nil })
        XCTAssertEqual(episodes.first?.audioURL.absoluteString, "https://example.org/listen.m4a")
        XCTAssertEqual(episodes.first?.summary, "One\nTwo")
        XCTAssertEqual(episodes.last?.duration, 12.5)
        XCTAssertEqual(episodes.last?.audioURL.absoluteString, "https://example.org/audio")
    }

    func testFiltersAndStableIDs() throws {
        let xml = """
        <rss><channel>
            <item><title>Article</title><link>https://example.org/story</link></item>
            <item><title>Video</title><enclosure type="video/mp4" url="https://example.org/a.mp4"/></item>
            <item><title>Unsafe</title><enclosure type="audio/mpeg" url="file:///file.mp3"/></item>
            <item><title>Audio</title><guid>42</guid><enclosure url="https://example.org/a.mp3"/></item>
            <item><title>Duplicate</title><guid>42</guid><enclosure url="https://example.org/b.mp3"/></item>
            <item><title>Second</title><enclosure url="https://example.org/c.mp3"/></item>
            <item><title>Duplicate</title><enclosure url="https://example.org/c.mp3"/></item>
        </channel></rss>
        """
        let episodes = try parse(xml)
        XCTAssertEqual(episodes.map(\.title), ["Audio", "Second"])
        let revised = xml.replacingOccurrences(of: "a.mp3", with: "renamed.mp3")
            .replacingOccurrences(of: "Second", with: "Corrected")
        XCTAssertEqual(try parse(revised).map(\.id), episodes.map(\.id))
        XCTAssertNotEqual(try parse(xml, showID: "other").first?.id, episodes.first?.id)
    }

    func testBBCSelectorRequestsHTTPSWithoutChangingEpisodeIDs() throws {
        let base = "open.live.bbc.co.uk/mediaselector/6/redir/version/2.0/mediaset/audio-nondrm-download-rss"
        let standard = "\(base)/proto/http/vpid/p0000001.mp3"
        let low = "\(base)-low/proto/http/vpid/p0000002.mp3?next=/proto/http/"
        let episodes = try parse("""
        <rss><channel>
          <item><title>First</title><guid>bbc:1</guid><enclosure url="http://\(standard)"/></item>
          <item><title>Second</title><enclosure url="http://\(low)"/></item>
        </channel></rss>
        """)
        XCTAssertEqual(episodes.map(\.audioURL.absoluteString), [
            "https://\(base)/proto/https/vpid/p0000001.mp3",
            "https://\(base)-low/proto/https/vpid/p0000002.mp3?next=/proto/http/"
        ])
        XCTAssertEqual(episodes.map(\.id), [
            Data("show\u{0}bbc:1".utf8).sha256Hex,
            Data("show\u{0}https://\(low)".utf8).sha256Hex
        ])
    }

    func testBBCSelectorLeavesOtherEnclosuresAlone() throws {
        let root = "https://open.live.bbc.co.uk"
        let path = "/mediaselector/6/redir/version/2.0/mediaset/audio-nondrm-download-rss"
        let suffix = "/proto/http/vpid/p0000001.mp3"
        let urls = [
            "\(root).example.org\(path)\(suffix)",
            "\(root)/other\(suffix)",
            "\(root)\(path)-other\(suffix)",
            "\(root)\(path)/proto/https/vpid/p0000001.mp3",
            "\(root)\(path)/proto/http/vpid/p0000001.mp3/extra.mp3"
        ]
        for url in urls {
            let xml = #"<rss><channel><item><title>Audio</title><enclosure url="\#(url)"/></item></channel></rss>"#
            XCTAssertEqual(try parse(xml).first?.audioURL.absoluteString, url)
        }
    }

    func testUnavailableAndMalformedFeeds() {
        XCTAssertThrowsError(try parse("<html><body>Unavailable</body></html>"))
        XCTAssertThrowsError(try parse("<rss><channel/></rss>"))
        XCTAssertThrowsError(try parse("<rss><channel><item></bad>"))
    }
}
