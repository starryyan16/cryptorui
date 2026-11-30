import Foundation
import Testing
@testable import PriceIsland

@Test func subscribesToUSDMarginedPerpetualTradePrices() {
    #expect(BinanceTradeStream.url.absoluteString == "wss://fstream.binance.com/market/ws/btcusdt@aggTrade")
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
    #expect(notched.height == (expanded ? 270 : 42))
}

@Test(arguments: [true, false])
func keepsDraggedPositionAcrossPanelSizes(expanded: Bool) {
    let screen = CGRect(x: -1_280, y: 200, width: 1_280, height: 832)
    let visible = CGRect(x: -1_280, y: 260, width: 1_280, height: 730)
    let anchor = CGPoint(x: -850, y: 610)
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

@Test(.enabled(if: ProcessInfo.processInfo.environment["PRICE_ISLAND_LIVE_TEST"] == "1"))
@MainActor func receivesLiveTradesFromBinance() async throws {
    let (trades, output) = AsyncStream.makeStream(of: Trade.self, bufferingPolicy: .bufferingNewest(1))
    let connection = Task {
        defer { output.finish() }
        try await BinanceTradeStream.connect { output.yield($0) }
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
