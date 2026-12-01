import Foundation
import Testing
@testable import PriceIsland

private let referenceTime = Date(timeIntervalSince1970: 1_800_000_000)

private func candle(openTime: Date, close: Decimal) -> MarketCandle {
    MarketCandle(openTime: openTime, open: close, high: close, low: close, close: close)
}

private func trade(_ price: Decimal, after seconds: TimeInterval = 3_600) -> Trade {
    Trade(id: Int64(seconds), price: price, time: referenceTime.addingTimeInterval(seconds))
}

@Test func detectsStrictThreePercentMovesUsingTheLastClosedMinute() {
    let baseline = candle(openTime: referenceTime.addingTimeInterval(-60), close: 100)
    let incompleteAtCutoff = candle(openTime: referenceTime, close: 105)
    var detector = MarketMoveDetector()
    #expect(detector.observe(trade(104)) == nil)
    detector.replaceHistory([baseline, incompleteAtCutoff])
    #expect(detector.observe(trade(103)) == nil)
    #expect(detector.observe(trade(104)) == Decimal(4) / 100)
    #expect(detector.observe(trade(105)) == nil)
    #expect(detector.observe(trade(103)) == nil)
    #expect(detector.observe(trade(104)) == nil)
    #expect(detector.observe(trade(102)) == nil)
    #expect(detector.observe(trade(104)) == Decimal(4) / 100)
    #expect(detector.observe(trade(96)) == -Decimal(4) / 100)
    #expect(detector.observe(trade(105, after: 3_660)) == nil)
    #expect(detector.observe(trade(120, after: 3_720)) == nil)
}

@Test func matchesRecentBloombergHeadlinesWithoutSubstringOrDuplicateMatches() {
    let now = Date.now
    func headline(_ title: String, _ path: String, daysAgo: Double = 0) -> BloombergHeadline {
        BloombergHeadline(title: title, url: URL(string: "https://www.bloomberg.com/news/\(path)")!,
                          publishedAt: now.addingTimeInterval(-daysAgo * 86_400))
    }
    let result = BloombergNews.matching([
        headline("Spot bitcoin ETFs see inflows", "bitcoin"),
        headline("BTC volatility picks up", "volatility", daysAgo: 1),
        headline("Spot bitcoin ETFs see inflows (duplicate)", "bitcoin", daysAgo: 2),
        headline("Bitcoin Cash rallies", "different-coin"),
        headline("Altbitcoin futures rise", "different-word"),
        headline("Old Bitcoin news", "old", daysAgo: 8),
        headline("The Ether market", "ether")
    ], instrument: .initial, now: now)
    #expect(result.map(\.url.lastPathComponent) == ["bitcoin", "volatility"])
    #expect(URLComponents(url: BloombergNews.searchURL(for: .initial), resolvingAgainstBaseURL: false)?
        .queryItems?.first?.value == "Bitcoin")
}

@Test(.timeLimit(.minutes(1))) @MainActor func persistsFollowAndQueriesBloombergAfterARealTradeCrossing() async throws {
    let suite = "MarketNewsWatchTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let (lookups, lookupEvents) = AsyncStream.makeStream(of: MarketInstrument.self)
    let (stream, ticks) = AsyncStream.makeStream(of: Trade.self)
    let title = BloombergHeadline(title: "Bitcoin news", url: URL(string: "https://www.bloomberg.com/news/bitcoin")!,
                                 publishedAt: .now)
    var calls = 0
    let watch = MarketNewsWatch(defaults: defaults, lookup: { instrument in
        calls += 1
        lookupEvents.yield(instrument)
        return [title]
    }, history: { _ in
        [candle(openTime: referenceTime.addingTimeInterval(-60), close: 100)]
    }, stream: { feed, receive in
        #expect(feed.instrument == .initial)
        for await tick in stream { receive(tick) }
    }, analyze: { _, _ in throw OpenAINewsError.missingKey })
    watch.toggle(.initial)
    #expect(MarketNewsWatch(defaults: defaults).follows(.initial))
    #expect(calls == 0)
    watch.setActive(true)
    defer { watch.setActive(false) }
    ticks.yield(trade(104))
    var iterator = lookups.makeAsyncIterator()
    #expect(await iterator.next() == .initial)
    let incident = try #require(watch.incidents.first)
    #expect(incident.change == Decimal(4) / 100)
    guard case .results(let headlines) = incident.news else {
        Issue.record("The triggered move did not receive Bloomberg headlines")
        return
    }
    #expect(headlines == [title])
    watch.toggle(.initial)
    #expect(watch.incidents.isEmpty)
    #expect(!MarketNewsWatch(defaults: defaults).follows(.initial))
    #expect(calls == 1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PRICE_ISLAND_LIVE_TEST"] == "1"))
func loadsLiveMinuteCandlesAndQueriesBloombergCrypto() async throws {
    async let candles = MarketCandle.fetch(for: .initial, interval: "1m", limit: 63)
    async let news = BloombergNews.related(to: .initial)
    let (bars, titles) = try await (candles, news)
    #expect(bars.count == 63)
    if let first = bars.first, let last = bars.last {
        #expect(last.openTime.timeIntervalSince(first.openTime) == 62 * 60)
    }
    #expect(titles.allSatisfy { $0.url.host == "www.bloomberg.com" })
}
