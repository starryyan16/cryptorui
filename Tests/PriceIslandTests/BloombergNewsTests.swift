import Foundation
import Testing
@testable import PriceIsland

@Test func loadsNewestUniqueBloombergHeadlinesWithExactDates() throws {
    let xml = """
    <rss version="2.0"><channel><title>Bloomberg Crypto</title>
    <item><title>Older headline</title><link>https://www.bloomberg.com/news/older</link><pubDate>Mon, 30 Nov 2026 07:00:00 GMT</pubDate></item>
    <item><title><![CDATA[Market <watch>]]></title><link>https://bloomberg.com/news/latest?tracking=1</link><pubDate>Mon, 30 Nov 2026 12:15:10 GMT</pubDate></item>
    <item><title>Bitcoin &amp; Ether</title><description>Ignore this</description><link>https://www.bloomberg.com/news/markets</link><pubDate>Mon, 30 Nov 2026 10:00:00 GMT</pubDate></item>
    <item><title>Duplicate</title><link>https://www.bloomberg.com/news/latest</link><pubDate>Mon, 30 Nov 2026 09:45:00 GMT</pubDate></item>
    <item><title>Third</title><link>https://www.bloomberg.com/news/third</link><pubDate>Mon, 30 Nov 2026 09:00:00 GMT</pubDate></item>
    <item><title>External domain</title><link>https://bloomberg.com.example.org/news/invalid</link><pubDate>Mon, 30 Nov 2026 14:00:00 GMT</pubDate></item>
    <item><title>Insecure link</title><link>http://www.bloomberg.com/news/invalid</link><pubDate>Mon, 30 Nov 2026 14:00:00 GMT</pubDate></item>
    <item><title>Invalid date</title><link>https://www.bloomberg.com/news/invalid</link><pubDate>Unknown</pubDate></item>
    </channel></rss>
    """
    let headlines = try BloombergNews.decode(Data(xml.utf8))
    #expect(headlines.map(\.title) == ["Market <watch>", "Bitcoin & Ether", "Third"])
    #expect(headlines.first?.url.absoluteString == "https://www.bloomberg.com/news/latest")
    #expect(headlines.first?.publishedAt == ISO8601DateFormatter().date(from: "2026-11-30T12:15:10Z"))
}

@Test func distinguishesEmptyRSSFromAnErrorResponse() throws {
    #expect(try BloombergNews.decode(Data("<rss><channel/></rss>".utf8)).isEmpty)
    for invalid in ["<html><body>Access denied</body></html>", "<rss><channel><item></rss>"] {
        #expect(throws: URLError.self) { try BloombergNews.decode(Data(invalid.utf8)) }
    }
}

@Test func olderDisplayPreferencesEnableTheNewsPanelWithoutResettingSettings() throws {
    let legacy = """
    {"appearance":"dark","showsContract":false,"showsCompactStatus":true,"expandsOnHover":false,"showsChart":false}
    """
    let options = try JSONDecoder().decode(IslandOptions.self, from: Data(legacy.utf8))
    #expect(options.showsNews)
    #expect(options.appearance == .dark)
    #expect(!options.showsChart && !options.expandsOnHover && !options.showsContract)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PRICE_ISLAND_LIVE_TEST"] == "1"))
func fetchesBloombergCryptoFromThePublicFeed() async throws {
    let headlines = try await BloombergNews.fetch()
    #expect((1...3).contains(headlines.count))
    #expect(headlines.allSatisfy { !$0.title.isEmpty && $0.url.host == "www.bloomberg.com" })
    #expect(headlines.map(\.publishedAt) == headlines.map(\.publishedAt).sorted(by: >))
}

@Test func expandsForNewsAndKeepsPositionsWithinTheDisplay() {
    let screen = CGRect(x: 0, y: 0, width: 1280, height: 792)
    let visible = CGRect(x: 0, y: 0, width: 1280, height: 756)
    let anchor = CGPoint(x: 760, y: 700)
    let withoutNews = IslandLayout.frame(expanded: true, screen: screen, visible: visible, topInset: 0,
                                         anchor: anchor, showsContractMetrics: true, showsNews: false)
    let withNews = IslandLayout.frame(expanded: true, screen: screen, visible: visible, topInset: 0,
                                      anchor: anchor, showsContractMetrics: true, showsNews: true)
    #expect(withoutNews.height == 390)
    #expect(withNews.height == 534)
    #expect(withoutNews.maxY == withNews.maxY && withNews.maxY == anchor.y)
    #expect(visible.contains(withNews))
}
