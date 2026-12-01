import Foundation
import Testing
@testable import PriceIsland

private let stock = MarketInstrument(market: .aShares, symbol: "600519.SH", base: "贵州茅台",
                                     quote: "CNY", perpetual: false, delivery: nil, precision: 2)

@Test func buildsHithinkRequestsWithTheExpectedAssetAndNoKeyInTheURL() throws {
    let request = HithinkFinance.makeRequest(.search("中国平安"), key: "test-key")
    let url = try #require(request.url)
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(components.scheme == "https")
    #expect(components.host == "fuyao.aicubes.cn")
    #expect(components.path == "/api/meta/tickers/search")
    #expect(components.queryItems?.contains(URLQueryItem(name: "q", value: "中国平安")) == true)
    #expect(components.queryItems?.contains(URLQueryItem(name: "asset_type", value: "a-share")) == true)
    #expect(!url.absoluteString.contains("test-key"))
    #expect(request.value(forHTTPHeaderField: "X-api-key") == "test-key")
    let date = Date(timeIntervalSince1970: 1_790_000_000)
    let bars = HithinkFinance.makeRequest(.candles(stock.symbol, from: date, through: date), key: "test-key")
    let parameters = URLComponents(url: try #require(bars.url), resolvingAgainstBaseURL: false)?.queryItems
    #expect(parameters?.contains(URLQueryItem(name: "interval", value: "1d")) == true)
    #expect(parameters?.contains(URLQueryItem(name: "adjust", value: "none")) == true)
    #expect(parameters?.contains(URLQueryItem(name: "start", value: "1790000000000")) == true)
    #expect(HithinkFinance.sanitizedKey("  test-key\r\n") == "test-key")
    #expect(HithinkFinance.sanitizedKey("token\r\nInjected") == nil)
}

@Test func onlyParsesAStockListingsAndKeepsExchangeAndChineseName() throws {
    let data = Data(#"""
    {"code":0,"data":{"timestamp":1784275991000,"item":[
      {"thscode":"600519.SH","name":"贵州茅台","asset_type":"a-share","currency":"CNY"},
      {"thscode":"600519.SH","name":"贵州茅台","asset_type":"a-share","currency":"CNY"},
      {"thscode":"000001.SZ","name":"平安银行","asset_type":"a-share","currency":"CNY"},
      {"thscode":"920007.BJ","name":"测试股票","asset_type":"a-share","currency":"CNY"},
      {"thscode":"000001.SH","name":"上证指数","asset_type":"a-share-index","currency":"CNY"},
      {"thscode":null,"name":"无代码","asset_type":"a-share","currency":"CNY"}
    ]}}
    """#.utf8)
    let reply = try HithinkFinance.decode(data, of: HithinkFinance.Symbol.self)
    let listing = HithinkFinance.instruments(from: reply)
    #expect(listing.first == stock)
    #expect(listing.map(\.shortLabel) == ["沪 A", "深 A", "京 A"])
    #expect(listing.map(\.displayName) == ["贵州茅台", "平安银行", "测试股票"])
    #expect(listing[0].stream == nil)
    #expect(throws: URLError.self) { try listing[0].market.url("exchangeInfo") }
}

@Test func decodesSnapshotAndReportsBusinessErrorsInsteadOfZeroPrices() throws {
    let data = Data(#"""
    {"code":0,"data":{"timestamp":1784275991000,"item":[
      {"thscode":"000001.SZ","last_price":10.5},
      {"thscode":"600519.SH","last_price":1277.8,"price_change_ratio_pct":1.735669,"low_price":null}
    ]}}
    """#.utf8)
    let reply = try HithinkFinance.decode(data, of: HithinkFinance.SnapshotRow.self)
    let quote = try HithinkFinance.snapshot(from: reply, for: stock.symbol)
    #expect(quote.trade.price == Decimal(string: "1277.8"))
    #expect(quote.trade.time == Date(timeIntervalSince1970: 1784275991))
    #expect(quote.changePercent == Decimal(string: "0.01735669"))
    #expect(quote.low == nil)
    #expect(throws: HithinkFinanceError.noQuote) { try HithinkFinance.snapshot(from: reply, for: "000099.SZ") }
    for (status, failure) in [(2003, HithinkFinanceError.invalidKey), (2004, .forbidden), (4001, .rateLimited)] {
        let error = Data("{\"code\":\(status),\"data\":null}".utf8)
        #expect(throws: failure) { try HithinkFinance.decode(error, of: HithinkFinance.SnapshotRow.self) }
    }
}

@Test func mapsValidDayCandlesInChronologicalOrderAndUsesShanghaiTradingHours() throws {
    let data = Data(#"""
    {"code":0,"data":{"item":[
      {"date_ms":1716134400000,"open_price":1620,"high_price":1630,"low_price":1600,"close_price":1615},
      {"date_ms":1715875200000,"open_price":1610,"high_price":1620,"low_price":1595,"close_price":1601},
      {"date_ms":1716220800000,"open_price":null,"high_price":1636,"low_price":1610,"close_price":1634},
      {"date_ms":1716307200000,"open_price":1610,"high_price":1590,"low_price":1600,"close_price":1620}
    ]}}
    """#.utf8)
    let reply = try HithinkFinance.decode(data, of: HithinkFinance.DailyRow.self)
    let candles = HithinkFinance.candles(from: reply)
    #expect(candles.map(\.close) == [1601, 1615])
    let formatter = ISO8601DateFormatter()
    let monday = try #require(formatter.date(from: "2026-11-30T01:45:00Z"))
    let lunch = try #require(formatter.date(from: "2026-11-30T04:00:00Z"))
    #expect(HithinkFinance.pollInterval(at: monday) == .seconds(30))
    #expect(HithinkFinance.pollInterval(at: lunch) == .seconds(300))
}

@Test @MainActor func stockFeedKeepsTheLatestSnapshotAndStopsOnInvalidCredentials() async {
    let feed = QuoteFeed(instrument: stock)
    let now = Date.now
    let first = StockSnapshot(trade: Trade(id: 10, price: 1200, time: now), change: nil,
                              changePercent: nil, open: nil, high: nil, low: nil, previousClose: nil)
    let delayed = StockSnapshot(trade: Trade(id: 9, price: 1050, time: now.addingTimeInterval(-1)), change: nil,
                                changePercent: nil, open: nil, high: nil, low: nil, previousClose: nil)
    var calls = 0
    var received: [Trade] = []
    await feed.followStockSnapshots(load: { requested in
        #expect(requested == stock)
        calls += 1
        switch calls {
        case 1: return first
        case 2: return delayed
        default: throw HithinkFinanceError.invalidKey
        }
    }, wait: { _ in }, onTrade: { received.append($0) })
    #expect(calls == 3)
    #expect(feed.stockSnapshot == first)
    #expect(feed.trade == first.trade)
    #expect(feed.connection == .stockUnavailable)
    #expect(feed.stockError == .invalidKey)
    #expect(received == [first.trade])
}
