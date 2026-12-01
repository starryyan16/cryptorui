import Foundation

enum MarketVenue: String, CaseIterable, Codable, Identifiable, Sendable {
    case usdFutures, spot, coinFutures, aShares, usStocks

    var id: Self { self }
    var isContract: Bool { self == .usdFutures || self == .coinFutures }

    var isStock: Bool { self == .aShares || self == .usStocks }

    var title: String {
        switch self {
        case .usdFutures: "U 本位合约"
        case .spot: "现货"
        case .coinFutures: "币本位合约"
        case .aShares: "A 股"
        case .usStocks: "美股"
        }
    }

    private var restBase: String? {
        switch self {
        case .usdFutures: "https://fapi.binance.com/fapi/v1/"
        case .spot: "https://data-api.binance.vision/api/v3/"
        case .coinFutures: "https://dapi.binance.com/dapi/v1/"
        case .aShares, .usStocks: nil
        }
    }

    var streamBase: String? {
        switch self {
        case .usdFutures: "wss://fstream.binance.com/market/ws/"
        case .spot: "wss://data-stream.binance.vision/ws/"
        case .coinFutures: "wss://dstream.binance.com/ws/"
        case .aShares, .usStocks: nil
        }
    }

    func url(_ resource: String, symbol: String? = nil, interval: String? = nil, limit: Int? = nil) throws -> URL {
        guard let restBase else { throw URLError(.unsupportedURL) }
        var components = URLComponents(string: restBase + resource)!
        var query: [URLQueryItem] = []
        if let symbol { query.append(URLQueryItem(name: "symbol", value: symbol)) }
        if let interval { query.append(URLQueryItem(name: "interval", value: interval)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        if !query.isEmpty { components.queryItems = query }
        return components.url!
    }

    func instruments() async throws -> [MarketInstrument] {
        try decodeInstruments(await BinancePublicData.load(url("exchangeInfo")))
    }

    func decodeInstruments(_ data: Data) throws -> [MarketInstrument] {
        struct Reply: Decodable {
            let symbols: [Symbol]
        }
        struct Symbol: Decodable {
            let symbol: String
            let baseAsset: String
            let quoteAsset: String
            let status: String?
            let contractStatus: String?
            let contractType: String?
            let deliveryDate: Int64?
            let isSpotTradingAllowed: Bool?
            let filters: [Filter]?
        }
        struct Filter: Decodable {
            let filterType: String
            let tickSize: String?
        }
        return try JSONDecoder().decode(Reply.self, from: data).symbols.compactMap { item in
            guard (item.contractStatus ?? item.status) == "TRADING",
                  item.isSpotTradingAllowed != false, !item.symbol.isEmpty else { return nil }
            let tick = item.filters?.first { $0.filterType == "PRICE_FILTER" }?.tickSize
            let digits = tick?.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first
            let significant = digits.map { $0.reversed().drop(while: { $0 == "0" }).count }
            let perpetual = item.contractType?.hasPrefix("PERPETUAL") == true
            let delivery = perpetual ? nil : item.deliveryDate.flatMap { $0 > 0 ? $0 : nil }
            return MarketInstrument(market: self, symbol: item.symbol, base: item.baseAsset,
                                    quote: item.quoteAsset, perpetual: perpetual, delivery: delivery,
                                    precision: significant)
        }.sorted { $0.symbol < $1.symbol }
    }
}

struct MarketInstrument: Codable, Hashable, Identifiable, Sendable {
    let market: MarketVenue
    let symbol: String
    let base: String
    let quote: String
    let perpetual: Bool
    let delivery: Int64?
    let precision: Int?
    var brokerContractID: Int64? = nil
    var listingExchange: String? = nil

    static let initial = MarketInstrument(market: .usdFutures, symbol: "BTCUSDT", base: "BTC",
                                          quote: "USDT", perpetual: true, delivery: nil, precision: 2)

    static let storageKey = "PriceIsland.marketInstrument"

    var id: String { "\(market.rawValue):\(brokerContractID.map(String.init) ?? symbol)" }
    var isLegacyBroadcastMarket: Bool { market == .usdFutures && symbol == "BTCUSDT" && perpetual }
    var displayName: String { market == .aShares ? base : symbol }
    var shortLabel: String {
        switch market {
        case .aShares:
            if symbol.hasSuffix(".SH") { return "沪 A" }
            if symbol.hasSuffix(".SZ") { return "深 A" }
            return "京 A"
        case .usStocks: return listingExchange ?? "美股"
        case .spot: return "现货"
        case .usdFutures, .coinFutures: return perpetual ? "永续" : "交割"
        }
    }
    var subtitle: String {
        if market == .aShares { return "A 股 · \(shortLabel)" }
        if market == .usStocks { return base == symbol ? shortLabel : "\(base) · \(shortLabel)" }
        guard market.isContract else { return market.title }
        if let delivery {
            let date = Date(timeIntervalSince1970: Double(delivery) / 1_000)
            return "\(market.title) · \(date.formatted(.iso8601.year().month().day())) 交割"
        }
        return "\(market.title) · \(shortLabel)"
    }

    var stream: URL? {
        guard let base = market.streamBase else { return nil }
        var components = URLComponents(string: base)!
        components.path += symbol.lowercased() + "@aggTrade"
        return components.url
    }

    func format(_ amount: Decimal?, locale: Locale = .current) -> String {
        guard let amount else { return "—" }
        let places = max(2, min(precision ?? 12, 18))
        // A reference price can be smaller than the instrument's order tick size.
        if amount != 0, abs(amount) < Decimal(sign: .plus, exponent: -places, significand: 1) {
            return amount.formatted(.number.precision(.fractionLength(2...18)).locale(locale))
        }
        return amount.formatted(.number.precision(.fractionLength(2...places)).locale(locale))
    }

    static func saved(in defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return .initial }
        #if os(iOS)
        if saved.market.isStock { return .initial }
        #endif
        return saved
    }

    func save(in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

struct ContractMetrics: Decodable, Sendable {
    let symbol: String
    let markPrice: String
    let indexPrice: String
    let lastFundingRate: String?
    let nextFundingTime: Int64?

    var mark: Decimal? { Decimal(string: markPrice, locale: Locale(identifier: "en_US_POSIX")) }
    var index: Decimal? { Decimal(string: indexPrice, locale: Locale(identifier: "en_US_POSIX")) }
    var funding: Decimal? {
        lastFundingRate.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
    }
    var nextFunding: Date? {
        guard let nextFundingTime, nextFundingTime > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(nextFundingTime) / 1_000)
    }

    static func fetch(for instrument: MarketInstrument) async throws -> Self {
        let data = try await BinancePublicData.load(instrument.market.url("premiumIndex", symbol: instrument.symbol))
        return try decode(data, for: instrument)
    }

    static func decode(_ data: Data, for instrument: MarketInstrument) throws -> Self {
        let decoder = JSONDecoder()
        let result = instrument.market == .coinFutures
            ? try decoder.decode([Self].self, from: data).first { $0.symbol == instrument.symbol }
            : try decoder.decode(Self.self, from: data)
        guard let result, result.symbol == instrument.symbol else { throw URLError(.cannotParseResponse) }
        return result
    }
}

enum MarketSearch {
    static func matches(_ query: String, in instruments: [MarketInstrument]) -> [MarketInstrument] {
        let words = normalized(query)
        func priority(_ instrument: MarketInstrument) -> Int {
            if !words.isEmpty && normalized(instrument.symbol) == words { return 0 }
            if !words.isEmpty && normalized(instrument.base) == words { return 1 }
            return 2
        }
        return instruments.filter {
            words.isEmpty || normalized($0.symbol).contains(words)
                || normalized($0.base + $0.quote).contains(words)
        }.sorted {
            let left = priority($0)
            let right = priority($1)
            if left != right { return left < right }
            if $0.base != $1.base { return $0.base < $1.base }
            if $0.perpetual != $1.perpetual { return $0.perpetual }
            return $0.symbol < $1.symbol
        }
    }

    private static func normalized(_ value: String) -> String {
        value.uppercased().filter { $0.isLetter || $0.isNumber }
    }
}

enum BinancePublicData {
    static func load(_ url: URL) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == url.host else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
