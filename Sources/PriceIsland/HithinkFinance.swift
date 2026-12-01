import Foundation

enum HithinkFinanceError: Error, Equatable {
    case missingKey, invalidKey, forbidden, rateLimited, noQuote, unavailable

    var text: String {
        switch self {
        case .missingKey: "请输入同花顺 API Key"
        case .invalidKey: "同花顺 API Key 无效或已过期"
        case .forbidden: "当前 API Key 无行情访问权限"
        case .rateLimited: "同花顺请求受限，请稍后重试"
        case .noQuote: "同花顺暂无有效行情"
        case .unavailable: "暂时无法加载同花顺数据"
        }
    }

    var needsKey: Bool { self == .missingKey || self == .invalidKey || self == .forbidden }
}

struct StockSnapshot: Equatable, Sendable {
    let trade: Trade
    let change: Decimal?
    let changePercent: Decimal?
    let open: Decimal?
    let high: Decimal?
    let low: Decimal?
    let previousClose: Decimal?
    var ibkrStatus: IBKRQuoteStatus? = nil
}

enum HithinkFinance {
    static let managementPage = URL(string: "https://fuyao.aicubes.cn/admin/")!
    static let credential = KeychainCredential(service: "local.priceisland.app.hithink", account: "a-share-data")
    private static let session = URLSession(configuration: .ephemeral, delegate: NoHTTPRedirects(), delegateQueue: nil)
    private static let host = "fuyao.aicubes.cn"
    private static let shanghai = TimeZone(identifier: "Asia/Shanghai")!

    enum Query {
        case catalog, search(String), snapshot(String), candles(String, from: Date, through: Date)

        var path: String {
            switch self {
            case .catalog: "/api/meta/tickers/list"
            case .search: "/api/meta/tickers/search"
            case .snapshot: "/api/a-share/prices/snapshot"
            case .candles: "/api/a-share/prices/historical"
            }
        }

        var parameters: [URLQueryItem] {
            let values: [(String, String)]
            switch self {
            case .catalog: values = [("asset_type", "a-share"), ("limit", "40")]
            case .search(let input): values = [("q", input), ("asset_type", "a-share"), ("limit", "50")]
            case .snapshot(let symbol): values = [("thscodes", symbol)]
            case .candles(let symbol, let start, let end):
                values = [("thscode", symbol), ("interval", "1d"), ("adjust", "none"),
                          ("start", String(Int64(start.timeIntervalSince1970 * 1_000))),
                          ("end", String(Int64(end.timeIntervalSince1970 * 1_000)))]
            }
            return values.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
    }

    struct Reply<Item: Decodable>: Decodable {
        let timestamp: Int64?
        let item: [Item]
    }

    private struct Envelope<Item: Decodable>: Decodable {
        let code: Int
        let data: Reply<Item>?
        enum CodingKeys: String, CodingKey { case code, data }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = try container.decode(Int.self, forKey: .code)
            data = code == 0 ? try container.decode(Reply<Item>.self, forKey: .data) : nil
        }
    }

    struct Symbol: Decodable {
        let thscode: String?
        let name: String?
        let currency: String?
        let assetType: String?

        var instrument: MarketInstrument? {
            guard let code = thscode?.uppercased(), code.wholeMatch(of: /[0-9]{6}\.(SH|SZ|BJ)/) != nil,
                  assetType == "a-share", currency == "CNY",
                  let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
            return MarketInstrument(market: .aShares, symbol: code, base: name,
                                    quote: "CNY", perpetual: false, delivery: nil, precision: 2)
        }
    }

    struct SnapshotRow: Decodable {
        let thscode: String?
        let lastPrice: Decimal?
        let priceChange: Decimal?
        let priceChangeRatioPct: Decimal?
        let openPrice: Decimal?
        let highPrice: Decimal?
        let lowPrice: Decimal?
        let prevPrice: Decimal?
    }

    struct DailyRow: Decodable {
        let dateMs: Int64
        let openPrice: Decimal?
        let highPrice: Decimal?
        let lowPrice: Decimal?
        let closePrice: Decimal?

        var candle: MarketCandle? {
            guard dateMs > 0, let open = openPrice, let high = highPrice,
                  let low = lowPrice, let close = closePrice, low > 0,
                  low <= min(open, close), high >= max(open, close) else { return nil }
            return MarketCandle(openTime: Date(timeIntervalSince1970: Double(dateMs) / 1_000),
                                open: open, high: high, low: low, close: close)
        }
    }

    static func sanitizedKey(_ text: String?) -> String? {
        guard let key = text?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return key
    }

    static func makeRequest(_ query: Query, key: String) -> URLRequest {
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.path = query.path
        url.queryItems = query.parameters
        var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(key, forHTTPHeaderField: "X-api-key")
        return request
    }

    static func instruments(matching query: String) async throws -> [MarketInstrument] {
        let request: Query = query.isEmpty ? .catalog : .search(query)
        return instruments(from: try await load(request, of: Symbol.self))
    }

    static func instruments(from reply: Reply<Symbol>) -> [MarketInstrument] {
        var ids = Set<String>()
        return reply.item.compactMap(\.instrument).filter { ids.insert($0.id).inserted }
    }

    static func snapshot(for instrument: MarketInstrument) async throws -> StockSnapshot {
        let reply = try await load(.snapshot(instrument.symbol), of: SnapshotRow.self)
        return try snapshot(from: reply, for: instrument.symbol)
    }

    static func snapshot(from reply: Reply<SnapshotRow>, for symbol: String) throws -> StockSnapshot {
        guard let timestamp = reply.timestamp, timestamp > 0,
              let update = reply.item.first(where: { $0.thscode?.uppercased() == symbol }),
              let price = update.lastPrice, price > 0 else { throw HithinkFinanceError.noQuote }
        let time = Date(timeIntervalSince1970: Double(timestamp) / 1_000)
        return StockSnapshot(trade: Trade(id: timestamp, price: price, time: time), change: update.priceChange,
                             changePercent: update.priceChangeRatioPct.map { $0 / 100 },
                             open: update.openPrice, high: update.highPrice, low: update.lowPrice,
                             previousClose: update.prevPrice)
    }

    static func candles(for instrument: MarketInstrument, end: Date = .now) async throws -> [MarketCandle] {
        let start = end.addingTimeInterval(-100 * 86_400)
        let reply = try await load(.candles(instrument.symbol, from: start, through: end), of: DailyRow.self)
        return candles(from: reply)
    }

    static func candles(from reply: Reply<DailyRow>) -> [MarketCandle] {
        let sorted = reply.item.compactMap(\.candle).sorted { $0.openTime < $1.openTime }
        var dates = Set<Date>()
        return Array(sorted.filter { dates.insert($0.openTime).inserted }.suffix(36))
    }

    static func load<Item: Decodable>(_ query: Query, of: Item.Type) async throws -> Reply<Item> {
        try Task.checkCancellation()
        let local = try? credential.read()
        guard let key = sanitizedKey(local ?? ProcessInfo.processInfo.environment["HITHINK_FINANCE_API_KEY"])
        else { throw HithinkFinanceError.missingKey }
        let (data, response) = try await session.data(for: makeRequest(query, key: key))
        guard let http = response as? HTTPURLResponse, http.url?.host == host,
              http.url?.scheme == "https" else { throw HithinkFinanceError.unavailable }
        switch http.statusCode {
        case 200: return try decode(data, of: Item.self)
        case 401: throw HithinkFinanceError.invalidKey
        case 403: throw HithinkFinanceError.forbidden
        case 429: throw HithinkFinanceError.rateLimited
        default: throw HithinkFinanceError.unavailable
        }
    }

    static func decode<Item: Decodable>(_ data: Data, of: Item.Type) throws -> Reply<Item> {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(Envelope<Item>.self, from: data)
        if let value = response.data { return value }
        switch response.code {
        case 2001, 2003: throw HithinkFinanceError.invalidKey
        case 2004: throw HithinkFinanceError.forbidden
        case 3001, 3002, 3004: throw HithinkFinanceError.noQuote
        case 4001: throw HithinkFinanceError.rateLimited
        default: throw HithinkFinanceError.unavailable
        }
    }

    static func pollInterval(at date: Date) -> Duration {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        let time = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = time.weekday, (2...6).contains(weekday), let hour = time.hour,
              let minute = time.minute else { return .seconds(300) }
        let minutes = hour * 60 + minute
        return (9 * 60 + 15...11 * 60 + 30).contains(minutes) || (13 * 60...15 * 60).contains(minutes)
            ? .seconds(30) : .seconds(300)
    }

    static func quoteTime(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .standard)
        style.timeZone = shanghai
        return date.formatted(style) + " 北京时间"
    }
}
