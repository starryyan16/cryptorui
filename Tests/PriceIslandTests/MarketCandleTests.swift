import Foundation
import Testing
@testable import PriceIsland

@Test func decodesKlinesInExchangeOrderWithExactPrices() throws {
    let json = """
    [
      [1700000100000, "0.00000109", "0.00000112", "0.00000101", "0.00000105", "89", 1700000999999, "0.000096", 2, "30", "0", "0"],
      [1700001000000, "0.00000105", "0.00000105", "0.00000105", "0.00000105", "0", 1700001899999, "0", 0, "0", "0", "0"]
    ]
    """
    let bars = try MarketCandle.decode(Data(json.utf8))
    #expect(bars.count == 2)
    let first = try #require(bars.first)
    #expect(first.openTime == Date(timeIntervalSince1970: 1_700_000_100))
    #expect(first.open == Decimal(string: "0.00000109"))
    #expect(first.high == Decimal(string: "0.00000112"))
    #expect(first.low == Decimal(string: "0.00000101"))
    #expect(first.close == Decimal(string: "0.00000105"))
    #expect(try MarketCandle.decode(Data("[]".utf8)).isEmpty)
}

@Test(arguments: [
    #"[[900000,"1","2","0.5"]]"#,
    #"[[900000,"1","2","0.5","1bad"]]"#,
    #"[[900000,"1","2","0","1"]]"#,
    #"[[900000,"1","2","1.5","2"]]"#,
    #"[[900000,"1","2","1","3"]]"#,
    #"[[0,"1","1","1","1"]]"#,
    #"[[900000,"1","1","1","1"],[900000,"1","1","1","1"]]"#,
    #"[[1800000,"1","1","1","1"],[900000,"1","1","1","1"]]"#
])
func rejectsDamagedKlines(_ json: String) {
    #expect(throws: (any Error).self) { try MarketCandle.decode(Data(json.utf8)) }
}

private let instruments = [
    MarketInstrument.initial,
    MarketInstrument(market: .spot, symbol: "ETHUSDT", base: "ETH", quote: "USDT",
                     perpetual: false, delivery: nil, precision: 2),
    MarketInstrument(market: .coinFutures, symbol: "BTCUSD_PERP", base: "BTC", quote: "USD",
                     perpetual: true, delivery: nil, precision: 1)
]

@Test(.enabled(if: ProcessInfo.processInfo.environment["PRICE_ISLAND_LIVE_TEST"] == "1"),
      arguments: instruments, ChartInterval.allCases)
func loadsExchangeKlinesForSelectedMarketAndInterval(instrument: MarketInstrument, interval: ChartInterval) async throws {
    let bars = try await MarketCandle.fetch(for: instrument, interval: interval)
    #expect(bars.count == 36)
    for (previous, next) in zip(bars, bars.dropFirst()) {
        #expect(next.openTime.timeIntervalSince(previous.openTime) == interval.seconds)
    }
}

@Test func minutePeriodUsesBinanceOneMinuteKlines() throws {
    #expect(ChartInterval.intraday.map(\.title) == ["1min", "15min", "1h"])
    #expect(ChartInterval.oneMinute.seconds == 60)
    for instrument in instruments {
        let url = try instrument.market.url("klines", symbol: instrument.symbol,
                                            interval: ChartInterval.oneMinute.rawValue, limit: 36)
        let parameters = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(parameters.contains(URLQueryItem(name: "interval", value: "1m")))
    }
}

@Test func chartExtremaFollowCandleWicksInsteadOfAxisOrLastBar() throws {
    let values = [
        MarketCandle(openTime: .now, open: 60_800, high: 61_234, low: 60_455, close: 61_000),
        MarketCandle(openTime: .now, open: 60_890, high: 61_120, low: 59_876, close: 60_200),
        MarketCandle(openTime: .now, open: 60_145, high: 60_700, low: 60_040, close: 60_500)
    ]
    #expect(MarketCandle.priceRange(in: values) == Decimal(59_876)...Decimal(61_234))
    let scale = try #require(CandlePriceScale(values, fixedStep: 1_000))
    #expect(scale.high == 62_000)
    #expect(scale.low == 59_000)
    #expect(MarketCandle.priceRange(in: []) == nil)
}

@Test @MainActor func isolatesChartHistoryByIntervalAndMarket() async {
    let history = CandleHistory()
    let btc = instruments[0]
    let eth = instruments[1]
    let quarter = MarketCandle(openTime: .now, open: 9, high: 12, low: 8, close: 10)
    let hour = MarketCandle(openTime: .now, open: 7, high: 13, low: 6, close: 10)
    let minute = MarketCandle(openTime: .now, open: 9, high: 11, low: 9, close: 10)
    await history.load(for: btc, interval: .fifteenMinutes) { _, _ in [quarter] }
    #expect(history.snapshot(for: btc, interval: .oneHour).candles.isEmpty)
    #expect(history.snapshot(for: btc, interval: .oneMinute).candles.isEmpty)
    await history.load(for: btc, interval: .oneMinute) { _, interval in
        #expect(interval == .oneMinute)
        return [minute]
    }
    await history.load(for: btc, interval: .oneHour) { _, _ in [hour] }
    await history.load(for: btc, interval: .fifteenMinutes) { _, _ in
        Issue.record("Switching back to a fresh interval should reuse its candles")
        return []
    }
    #expect(history.snapshot(for: btc, interval: .fifteenMinutes).candles == [quarter])
    #expect(history.snapshot(for: btc, interval: .oneHour).candles == [hour])
    #expect(MarketCandle.priceRange(in: history.snapshot(for: btc, interval: .oneMinute).candles) == Decimal(9)...Decimal(11))
    #expect(MarketCandle.priceRange(in: history.snapshot(for: btc, interval: .oneHour).candles) == Decimal(6)...Decimal(13))
    #expect(history.snapshot(for: eth, interval: .oneHour).candles.isEmpty)
    await history.load(for: eth, interval: .oneHour) { _, _ in throw URLError(.timedOut) }
    #expect(history.snapshot(for: eth, interval: .oneHour).failed)
    #expect(history.snapshot(for: btc, interval: .oneHour).candles.isEmpty)
    await history.load(for: eth, interval: .oneHour) { _, _ in [quarter] }
    #expect(!history.snapshot(for: eth, interval: .oneHour).failed)
}

@Test @MainActor func ignoresCandleResponseAfterChartCloses() async {
    let history = CandleHistory()
    let (events, started) = AsyncStream.makeStream(of: Bool.self)
    let task = Task {
        await history.load(for: .initial, interval: .oneHour) { _, _ in
            started.yield(true)
            try? await Task.sleep(for: .seconds(10))
            return [MarketCandle(openTime: .now, open: 9, high: 12, low: 8, close: 10)]
        }
    }
    var iterator = events.makeAsyncIterator()
    _ = await iterator.next()
    task.cancel()
    await task.value
    let snapshot = history.snapshot(for: .initial, interval: .oneHour)
    #expect(snapshot.candles.isEmpty && snapshot.fetched == nil && !snapshot.failed)
}

@Test func labelsTheExactPricesAtTheThreeCandleGuides() throws {
    let first = MarketCandle(openTime: .now, open: 25, high: 40, low: 20, close: 33)
    let last = MarketCandle(openTime: .now, open: 5, high: 15, low: 2, close: 8)
    let scale = try #require(CandlePriceScale([first, last]))
    #expect(scale.prices == [40, 21, 2])
    #expect(scale.prices.map { scale.y(for: $0, height: 82) } == scale.guides(height: 82))
    #expect(CandlePriceScale([]) == nil)
}

@Test func preservesSubTickPrecisionAndKeepsFlatCandlesCentered() throws {
    let low = try #require(Decimal(string: "0.00000001"))
    let high = try #require(Decimal(string: "0.00000002"))
    let candle = MarketCandle(openTime: .now, open: low, high: high, low: low, close: high)
    let scale = try #require(CandlePriceScale([candle]))
    #expect(scale.labels(locale: Locale(identifier: "en_US")) == ["0.00000002", "0.000000015", "0.00000001"])

    let flat = MarketCandle(openTime: .now, open: low, high: low, low: low, close: low)
    let flatScale = try #require(CandlePriceScale([flat]))
    #expect(flatScale.prices == [low, low, low])
    #expect(flatScale.y(for: low, height: 137) == 68.5)
    #expect(flatScale.guides(height: 137) == [8, 68.5, 129])
}

@Test func bitcoinGuideLinesStayOnMultiplesOfOneThousand() throws {
    let candle = MarketCandle(openTime: .now, open: 59_800, high: 60_985, low: 57_831, close: 59_700)
    let scale = try #require(CandlePriceScale([candle], fixedStep: CandlePriceScale.fixedStep(for: .initial)))
    #expect(scale.prices == [61_000, 60_000, 59_000, 58_000, 57_000])
    #expect(scale.labels(locale: Locale(identifier: "en_US")) == ["61,000", "60,000", "59,000", "58,000", "57,000"])
    #expect(scale.guides(height: 100) == scale.prices.map { scale.y(for: $0, height: 100) })
    #expect(scale.low <= candle.low && scale.high >= candle.high)
    #expect(CandlePriceScale.fixedStep(for: instruments[1]) == nil)
    #expect(CandlePriceScale.fixedStep(for: instruments[2]) == 1_000)
}

@Test func bitcoinGuidesKeepThreeLinesEvenForFlatMarkets() throws {
    let candle = MarketCandle(openTime: .now, open: 59_000, high: 59_000, low: 59_000, close: 59_000)
    let scale = try #require(CandlePriceScale([candle], fixedStep: 1_000))
    #expect(scale.prices == [60_000, 59_000, 58_000])
    #expect(scale.y(for: candle.close, height: 82) == 41)
}

@Test func draggingPriceAxisChangesCandleHeightAndRecalculatesTicks() throws {
    let candle = MarketCandle(openTime: .now, open: 59_000, high: 60_000, low: 58_000, close: 59_500)
    let scale = try #require(CandlePriceScale([candle], fixedStep: 1_000))
    let zoomIn = CandlePriceScale.adjustedZoom(1, drag: -56)
    let zoomOut = CandlePriceScale.adjustedZoom(1, drag: 56)
    #expect(zoomIn == 0.5)
    #expect(zoomOut == 2)

    let closeUp = scale.zoomed(zoomIn, around: candle.close)
    let wide = scale.zoomed(zoomOut, around: candle.close)
    #expect(closeUp.high - closeUp.low == 1_000)
    #expect(wide.high - wide.low == 4_000)
    #expect(closeUp.prices == [59_600, 59_400, 59_200, 59_000, 58_800])
    #expect(closeUp.guides(height: 82) == closeUp.prices.map { closeUp.y(for: $0, height: 82) })
    #expect(closeUp.y(for: candle.close, height: 82) == scale.y(for: candle.close, height: 82))
    let normalBody = scale.y(for: candle.open, height: 82) - scale.y(for: candle.close, height: 82)
    let zoomedBody = closeUp.y(for: candle.open, height: 82) - closeUp.y(for: candle.close, height: 82)
    #expect(zoomedBody == 2 * normalBody)
    #expect(scale.zoomed(1, around: candle.close).prices == [60_000, 59_000, 58_000])
}

@Test func priceZoomStaysBoundedAndWorksForFlatLowPricedMarkets() throws {
    #expect(CandlePriceScale.adjustedZoom(1, drag: -1_000) == 0.125)
    #expect(CandlePriceScale.adjustedZoom(1, drag: 1_000) == 8)

    let price = try #require(Decimal(string: "0.00000003"))
    let flat = MarketCandle(openTime: .now, open: price, high: price, low: price, close: price)
    let scale = try #require(CandlePriceScale([flat]))
    let zoomed = scale.zoomed(0.5, around: price)
    #expect(zoomed.low < price && zoomed.high > price)
    #expect(!zoomed.prices.isEmpty)
    #expect(zoomed.prices.allSatisfy { $0 >= zoomed.low && $0 <= zoomed.high })
    #expect(Set(zoomed.labels(locale: Locale(identifier: "en_US"))).count == zoomed.prices.count)
}

@Test func dragsTheCandlesWithoutChangingTheirSizeOrTheFixedTickSpacing() throws {
    let candle = MarketCandle(openTime: .now, open: 59_000, high: 60_000, low: 57_800, close: 59_500)
    let scale = try #require(CandlePriceScale([candle], fixedStep: 1_000))
    let up = scale.panOffset(from: 0, drag: -11, height: 82)
    let down = scale.panOffset(from: 0, drag: 11, height: 82)
    #expect(abs(NSDecimalNumber(decimal: up + 500).doubleValue) < 0.0001)
    #expect(abs(NSDecimalNumber(decimal: down - 500).doubleValue) < 0.0001)

    let movedUp = scale.panned(by: up)
    let movedDown = scale.panned(by: down)
    #expect(movedUp.prices == [59_000, 58_000, 57_000])
    #expect(movedDown.prices == [60_000, 59_000, 58_000])
    #expect(movedUp.high - movedUp.low == scale.high - scale.low)
    let before = scale.y(for: candle.close, height: 82)
    #expect(abs(movedUp.y(for: candle.close, height: 82) - before + 11) < 0.0001)
    #expect(abs(movedDown.y(for: candle.close, height: 82) - before - 11) < 0.0001)
    #expect(scale.panned(by: 0).prices == scale.prices)
}

@Test func panningKeepsZoomAndClampsPriceRangeAtZero() throws {
    let candle = MarketCandle(openTime: .now, open: 1, high: 10, low: 1, close: 5)
    let scale = try #require(CandlePriceScale([candle]))
    let zoomed = scale.zoomed(0.5, around: candle.close)
    let zoomShift = zoomed.panOffset(from: 0, drag: 18, height: 82)
    #expect(zoomed.panned(by: zoomShift).high - zoomed.panned(by: zoomShift).low == zoomed.high - zoomed.low)
    let lowerBound = scale.panOffset(from: 0, drag: -1_000, height: 82)
    #expect(scale.panned(by: lowerBound).low == 0)
    #expect(scale.panOffset(from: 0, drag: 1_000, height: 82) == Decimal(27) / 4)
}
