import Foundation
import Testing
@testable import PriceIsland

@Test func ibkrPermissionNoticeLinksToOfficialSetupAndPricing() {
    let setup = IBKRMarket.marketDataAPISetupPage
    let pricing = IBKRMarket.marketDataPricingPage
    for url in [setup, pricing] {
        #expect(url.scheme == "https")
        #expect(url.host == "www.interactivebrokers.com")
        #expect(url.query == nil)
    }
    #expect(setup.lastPathComponent == "market-data-api-acknowledgement-794571755")
    #expect(pricing.lastPathComponent == "market-data-pricing.php")
}

@Test func ibkrListingKeepsContractAndExchangeAcrossSavedSelections() throws {
    let listing = try JSONDecoder().decode(IBKRMarket.Listing.self, from: Data("""
        {"id":265598,"symbol":"AAPL","name":"APPLE INC","exchange":"NASDAQ"}
        """.utf8))
    let stock = try #require(listing.instrument)
    #expect(stock.id == "usStocks:265598")
    #expect(stock.subtitle == "APPLE INC · NASDAQ")
    #expect(stock.quote == "USD")
    #expect(stock.stream == nil)
    #expect(throws: URLError.self) { try stock.market.url("klines") }

    let saved = try JSONEncoder().encode(stock)
    #expect(try JSONDecoder().decode(MarketInstrument.self, from: saved) == stock)
    let old = Data("""
        {"market":"usdFutures","symbol":"BTCUSDT","base":"BTC","quote":"USDT","perpetual":true,"precision":2}
        """.utf8)
    #expect(try JSONDecoder().decode(MarketInstrument.self, from: old) == .initial)
}

@Test func ibkrQuotesShowDelayAndKeepProviderTimestamp() throws {
    let now = Date(timeIntervalSince1970: 1_796_128_485)
    let quote = try JSONDecoder().decode(IBKRMarket.Quote.self, from: Data("""
        {"last":351.93,"time":1796127585,"status":"delayed","open":352.35,"high":354.2,"low":350.3,"close":354}
        """.utf8))
    let snapshot = try quote.snapshot(now: now)
    #expect(snapshot.ibkrStatus?.label == "延迟行情")
    #expect(snapshot.trade.time == now.addingTimeInterval(-900))
    #expect(snapshot.trade.price == Decimal(string: "351.93"))
    #expect(snapshot.change == Decimal(string: "-2.07"))

    let untimed = try JSONDecoder().decode(IBKRMarket.Quote.self,
                                          from: Data(#"{"last":353,"status":"frozen"}"#.utf8))
    #expect(try untimed.snapshot(now: now).trade.time == .distantPast)
    #expect(try untimed.snapshot(now: now).trade.id == 0)
}

@Test func ibkrDailyBarsSortAndUseNewYorkTradingDates() throws {
    let rows = try JSONDecoder().decode([IBKRMarket.DailyBar].self, from: Data("""
        [{"day":"20261130","open":359.05,"high":359.44,"low":352.11,"close":354},
         {"day":"20261127","open":358.21,"high":359.50,"low":355.64,"close":358.54},
         {"day":"20261128","open":50,"high":49,"low":48,"close":51}]
        """.utf8))
    let candles = IBKRMarket.dailyCandles(rows)
    #expect(candles.map(\.close) == [Decimal(string: "358.54"), 354])
    #expect(candles.last?.openTime == ISO8601DateFormatter().date(from: "2026-11-30T05:00:00Z"))
}

@Test @MainActor func ibkrPriceAlertsUseFreshLiveTradeOnly() async throws {
    let stock = try #require(IBKRMarket.Listing(id: 265598, symbol: "AAPL", name: "Apple", exchange: "NASDAQ").instrument)
    let feed = QuoteFeed(instrument: stock)
    let now = Date.now
    var seen: [Trade] = []
    var index = 0
    let samples: [StockSnapshot] = [.delayed, .frozen, .live].enumerated().map { offset, status in
        StockSnapshot(trade: Trade(id: Int64(offset + 1), price: Decimal(351 + offset), time: now),
                      change: nil, changePercent: nil, open: nil, high: nil, low: nil,
                      previousClose: nil, ibkrStatus: status)
    }
    await feed.followStockSnapshots(load: { _ in
        defer { index += 1 }
        return samples[index]
    }, wait: { _ in
        if index == samples.count { throw CancellationError() }
    }, onTrade: { seen.append($0) })
    #expect(seen == [samples[2].trade])
    #expect(feed.stockSnapshot?.ibkrStatus == .live)
}
