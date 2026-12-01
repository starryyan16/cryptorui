import Foundation
import Testing
@testable import PriceIsland

@Test func subscribesToUSDMarginedPerpetualTradePrices() {
    #expect(MarketInstrument.initial.stream?.absoluteString == "wss://fstream.binance.com/market/ws/btcusdt@aggTrade")
}

private let etherSpot = MarketInstrument(market: .spot, symbol: "ETHUSDT", base: "ETH", quote: "USDT",
                                         perpetual: false, delivery: nil, precision: 2)
private let coinContract = MarketInstrument(market: .coinFutures, symbol: "BTCUSD_PERP", base: "BTC", quote: "USD",
                                            perpetual: true, delivery: nil, precision: 1)

@Test func routesSelectedMarketAndRejectsOtherTradeSymbols() throws {
    #expect(etherSpot.stream?.host == "data-stream.binance.vision")
    #expect(etherSpot.stream?.path == "/ws/ethusdt@aggTrade")
    #expect(coinContract.stream?.absoluteString == "wss://dstream.binance.com/ws/btcusd_perp@aggTrade")
    #expect(try coinContract.market.url("trades", symbol: coinContract.symbol, limit: 1).absoluteString
            == "https://dapi.binance.com/dapi/v1/trades?symbol=BTCUSD_PERP&limit=1")
    let trade = Data(#"{"e":"aggTrade","s":"ETHUSDT","a":8,"p":"1670.12","T":1672515782136}"#.utf8)
    #expect(BinanceTradeStream.decode(trade, for: etherSpot)?.price == Decimal(string: "1670.12"))
    #expect(BinanceTradeStream.decode(trade, for: .initial) == nil)
    #expect(!etherSpot.isLegacyBroadcastMarket && !coinContract.isLegacyBroadcastMarket)
}

@Test func parsesLiveCoinContractsAndSearchesDeliveryAndPerpetuals() throws {
    let json = Data("""
    {"symbols":[
      {"symbol":"BTCUSD_PERP","baseAsset":"BTC","quoteAsset":"USD","contractStatus":"TRADING","contractType":"PERPETUAL","deliveryDate":4133404800000,"filters":[{"filterType":"PRICE_FILTER","tickSize":"0.10000000"}]},
      {"symbol":"BTCUSD_261225","baseAsset":"BTC","quoteAsset":"USD","contractStatus":"TRADING","contractType":"CURRENT_QUARTER","deliveryDate":1798185600000},
      {"symbol":"BTCUSD_250101","baseAsset":"BTC","quoteAsset":"USD","contractStatus":"DELIVERED","contractType":"CURRENT_QUARTER"}
    ]}
    """.utf8)
    let markets = try MarketVenue.coinFutures.decodeInstruments(json)
    let matches = MarketSearch.matches("btc-usd", in: markets)
    #expect(matches.map(\.symbol) == ["BTCUSD_PERP", "BTCUSD_261225"])
    #expect(matches.map(\.shortLabel) == ["永续", "交割"])
    #expect(matches.first?.precision == 1)
    #expect(matches.first?.delivery == nil)
    #expect(matches.last?.delivery == 1_798_185_600_000)
    #expect(MarketSearch.matches("btc-usd_261225", in: markets).count == 1)
}

@Test func spotCatalogFiltersAndPreservesSmallPrices() throws {
    let json = Data("""
    {"symbols":[
      {"symbol":"PEPEUSDT","baseAsset":"PEPE","quoteAsset":"USDT","status":"TRADING","isSpotTradingAllowed":true,"filters":[{"filterType":"PRICE_FILTER","tickSize":"0.0000000100"}]},
      {"symbol":"PREUSDT","baseAsset":"PRE","quoteAsset":"USDT","status":"TRADING","isSpotTradingAllowed":false}
    ]}
    """.utf8)
    let result = try MarketVenue.spot.decodeInstruments(json)
    let market = try #require(result.first)
    #expect(result.count == 1 && market.precision == 8)
    #expect(market.format(Decimal(string: "0.00000512"), locale: Locale(identifier: "en_US")) == "0.00000512")
    #expect(market.format(Decimal(string: "0.00000000002"), locale: Locale(identifier: "en_US")) == "0.00000000002")
}

@Test func decodesContractReferencePricesByInstrument() throws {
    let entry = #"{"symbol":"BTCUSD_PERP","markPrice":"60100.10","indexPrice":"60100.16","lastFundingRate":"-0.000008","nextFundingTime":1800000000000}"#
    let metrics = try ContractMetrics.decode(Data("[\(entry)]".utf8), for: coinContract)
    #expect(metrics.mark == Decimal(string: "60100.10"))
    #expect(metrics.index == Decimal(string: "60100.16"))
    #expect(metrics.funding == Decimal(string: "-0.000008"))
    #expect(metrics.nextFunding == Date(timeIntervalSince1970: 1_800_000_000))
    #expect(throws: URLError.self) { try ContractMetrics.decode(Data(entry.utf8), for: MarketInstrument.initial) }
}

@Test func decodesPerpetualAggregateTradeWithExactPriceAndTimestamp() throws {
    let message = Data(#"{"e":"aggTrade","E":1672515782200,"s":"BTCUSDT","a":42,"p":"91234.56000000","T":1672515782136}"#.utf8)
    let trade = try #require(BinanceTradeStream.decode(message))

    #expect(trade.id == 42)
    #expect(trade.price == Decimal(9_123_456) / 100)
    #expect(trade.time == Date(timeIntervalSince1970: 1_672_515_782.136))
    #expect(trade.priceText(locale: Locale(identifier: "en_US")) == "91,234.56")
}

@Test(arguments: [
    #"{"e":"trade","s":"BTCUSDT","t":42,"p":"91234.56","T":1672515782136}"#,
    #"{"e":"markPriceUpdate","s":"BTCUSDT","p":"91234.56","E":1672515782200}"#,
    #"{"e":"aggTrade","s":"BTCUSDT_261225","a":42,"p":"91234.56","T":1672515782136}"#,
    #"{"e":"serverShutdown","E":1672515782200}"#,
    #"{"e":"aggTrade","s":"ETHUSDT","a":42,"p":"91234.56","T":1672515782136}"#,
    #"{"e":"aggTrade","s":"BTCUSDT","a":42,"p":"91234.56x","T":1672515782136}"#,
    #"{"e":"aggTrade","s":"BTCUSDT","a":42,"p":"0.00","T":1672515782136}"#,
    #"{"e":"aggTrade","s":"BTCUSDT","a":42,"p":"91234.56"}"#,
    "not JSON"
])
func ignoresMessagesThatCannotSupplyABTCPrice(message: String) {
    #expect(BinanceTradeStream.decode(Data(message.utf8)) == nil)
}

@Test @MainActor func reconnectsWithoutDroppingTheLatestTrade() async {
    let feed = QuoteFeed()
    let first = Trade(id: 9, price: 60_000, time: .now)
    let second = Trade(id: 10, price: 60_001, time: .now)
    let duplicate = Trade(id: 9, price: 1, time: .now)
    var attempts = 0
    var delays: [Duration] = []

    await feed.follow(connect: { receive in
        attempts += 1
        if attempts == 1 {
            #expect(feed.connection == .connecting)
            receive(first)
            #expect(feed.connection == .live)
        }
        if attempts == 2 {
            #expect(feed.connection == .reconnecting)
            #expect(feed.trade == first)
            receive(second)
            receive(duplicate)
            #expect(feed.connection == .live)
        }
        throw URLError(.networkConnectionLost)
    }, wait: { duration in
        #expect(feed.connection == .reconnecting)
        delays.append(duration)
        if delays.count == 2 { throw CancellationError() }
    })

    #expect(delays == [.seconds(1), .seconds(1)])
    #expect(feed.trade == second)
}

@Test @MainActor func backsOffWhileBinanceIsUnreachable() async {
    let feed = QuoteFeed()
    var delays: [Duration] = []

    await feed.follow(connect: { _ in
        throw URLError(.notConnectedToInternet)
    }, wait: { duration in
        delays.append(duration)
        if delays.count == 8 { throw CancellationError() }
    })

    #expect(delays == [1, 2, 4, 8, 16, 30, 30, 30].map { .seconds($0) })
    #expect(feed.connection == .reconnecting)
    #expect(feed.trade == nil)
}

@Test @MainActor func publishesTheLastTradeInABurstEvenIfNoMoreArrive() async {
    let feed = QuoteFeed()
    let first = Trade(id: 9, price: 60_000, time: .now)
    let second = Trade(id: 10, price: 60_001, time: .now)
    let latest = Trade(id: 11, price: 60_002, time: .now)

    await feed.follow(connect: { receive in
        receive(first)
        receive(second)
        receive(latest)
        #expect(feed.trade == first)
        try await Task.sleep(for: .milliseconds(400))
        #expect(feed.trade == latest)
    }, wait: { _ in throw CancellationError() })
}

@Test(arguments: [true, false])
func centersBelowTheMenuBarAndCameraHousing(expanded: Bool) {
    let screen = CGRect(x: -1_280, y: 200, width: 1_280, height: 832)
    let visible = CGRect(x: -1_280, y: 260, width: 1_280, height: 730)
    let notched = IslandLayout.frame(expanded: expanded, screen: screen, visible: visible, topInset: 45)
    let external = IslandLayout.frame(expanded: expanded, screen: screen, visible: visible, topInset: 0)

    #expect(notched.midX == screen.midX)
    #expect(notched.maxY == 981)
    #expect(external.midX == screen.midX)
    #expect(external.maxY == 984)
    #expect(notched.height == (expanded ? 474 : 42))
}

@Test(arguments: [true, false])
func keepsDraggedPositionAcrossPanelSizes(expanded: Bool) {
    let screen = CGRect(x: -1_280, y: 200, width: 1_280, height: 832)
    let visible = CGRect(x: -1_280, y: 260, width: 1_280, height: 730)
    let anchor = CGPoint(x: -850, y: 820)
    let frame = IslandLayout.frame(expanded: expanded, screen: screen, visible: visible,
                                   topInset: 45, anchor: anchor)

    #expect(frame.midX == anchor.x)
    #expect(frame.maxY == anchor.y)
    #expect(visible.contains(frame))
}

@Test func bringsAnExpandedPanelInsideTheScreenAtTheEdges() {
    let screen = CGRect(x: -1_280, y: 200, width: 1_280, height: 832)
    let visible = CGRect(x: -1_280, y: 260, width: 1_280, height: 730)
    let bottomLeft = IslandLayout.frame(expanded: true, screen: screen, visible: visible,
                                        topInset: 45, anchor: CGPoint(x: -1_240, y: 300))
    let topRight = IslandLayout.frame(expanded: true, screen: screen, visible: visible,
                                       topInset: 45, anchor: CGPoint(x: -10, y: 1_000))

    #expect(bottomLeft.minX == visible.minX)
    #expect(bottomLeft.minY == visible.minY)
    #expect(topRight.maxX == visible.maxX)
    #expect(topRight.maxY == screen.maxY - 45)
}

@Test(arguments: [true, false])
func expandedPanelKeepsTheHoveredAreaInsideAtEveryEdge(showsChart: Bool) {
    let screen = CGRect(x: -1_280, y: 200, width: 1_280, height: 832)
    let visible = CGRect(x: -1_250, y: 260, width: 1_250, height: 730)
    for x in [visible.minX, visible.midX, visible.maxX] {
        for y in [visible.minY, visible.midY, visible.maxY] {
            let anchor = CGPoint(x: x, y: y)
            let compact = IslandLayout.frame(expanded: false, screen: screen, visible: visible,
                                             topInset: 45, anchor: anchor)
            let expanded = IslandLayout.frame(expanded: true, screen: screen, visible: visible,
                                              topInset: 45, anchor: anchor, showsChart: showsChart)
            #expect(expanded.contains(compact))
        }
    }
}

@Test func hoverExpansionRespectsPreferencesAndPinning() {
    var state = IslandExpansion()
    #expect(!state.isExpanded(automatically: true))
    state.hovering = true
    #expect(state.isExpanded(automatically: true))
    #expect(!state.isExpanded(automatically: false))
    state.pinned = true
    state.hovering = false
    #expect(state.isExpanded(automatically: true))
    #expect(state.isExpanded(automatically: false))
    state.pinned = false
    #expect(!state.isExpanded(automatically: true))
}

@Test @MainActor func restoresDashboardPreferences() throws {
    let name = "PriceIslandTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let preferences = IslandPreferences(defaults: defaults)
    #expect(preferences.options.expandsOnHover)
    preferences.options.appearance = .dark
    preferences.options.showsChart = false
    preferences.options.showsNews = false
    preferences.options.expandsOnHover = false
    preferences.options.showsCompactStatus = false
    #expect(IslandPreferences(defaults: defaults).options == preferences.options)
}

@Test @MainActor func desktopFeedSamplesTradeHistoryWithoutChangingTheCurrentQuote() async {
    let feed = QuoteFeed(recordsHistory: true)
    func trade(_ id: Int64, _ seconds: Double) -> Trade {
        Trade(id: id, price: Decimal(id), time: Date(timeIntervalSince1970: seconds))
    }
    await feed.follow(connect: { receive in
        receive(trade(1, 100.1))
        receive(trade(2, 100.9))
        try await Task.sleep(for: .milliseconds(300))
        #expect(feed.history.samples == [trade(2, 100.9)])
        receive(trade(3, 110))
        try await Task.sleep(for: .milliseconds(300))
        receive(trade(4, 161))
    }, wait: { _ in throw CancellationError() })
    #expect(feed.trade == trade(4, 161))
    #expect(feed.history.samples == [trade(3, 110), trade(4, 161)])
    #expect(QuoteFeed().history.samples.isEmpty)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PRICE_ISLAND_LIVE_TEST"] == "1"),
      arguments: [MarketInstrument.initial, etherSpot, coinContract])
@MainActor func receivesLiveTradesFromBinance(market: MarketInstrument) async throws {
    let (trades, output) = AsyncStream.makeStream(of: Trade.self, bufferingPolicy: .bufferingNewest(1))
    let connection = Task {
        defer { output.finish() }
        try await BinanceTradeStream.connect(to: market) { output.yield($0) }
    }
    let timeout = Task {
        try await Task.sleep(for: .seconds(15))
        output.finish()
    }
    defer {
        connection.cancel()
        timeout.cancel()
    }

    var iterator = trades.makeAsyncIterator()
    let first = try #require(await iterator.next())
    let second = try #require(await iterator.next())
    #expect(first.price > 0)
    #expect(second.id > first.id)
    #expect(second.time >= first.time)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PRICE_ISLAND_LIVE_TEST"] == "1"),
      arguments: [MarketInstrument.initial, etherSpot, coinContract])
func loadsLiveCatalogAndReferenceData(market: MarketInstrument) async throws {
    let catalog = try await market.market.instruments()
    #expect(catalog.contains { $0.id == market.id })
    let trade = try await BinanceTradeStream.snapshot(for: market)
    #expect(trade.price > 0)
    if market.market.isContract {
        let metrics = try await ContractMetrics.fetch(for: market)
        let mark = try #require(metrics.mark)
        let index = try #require(metrics.index)
        #expect(mark > 0 && index > 0)
    }
}
