import Foundation

enum ChartInterval: String, CaseIterable, Sendable {
    case fifteenMinutes = "15m"
    case oneHour = "1h"
    case oneDay = "1d"

    var seconds: TimeInterval {
        switch self {
        case .fifteenMinutes: 900
        case .oneHour: 3_600
        case .oneDay: 86_400
        }
    }
}

struct MarketCandle: Equatable, Sendable {
    let openTime: Date
    let open: Decimal
    let high: Decimal
    let low: Decimal
    let close: Decimal

    static func fetch(for instrument: MarketInstrument, interval: ChartInterval) async throws -> [Self] {
        #if os(macOS)
        if instrument.market == .aShares {
            guard interval == .oneDay else { throw URLError(.unsupportedURL) }
            return try await HithinkFinance.candles(for: instrument)
        }
        if instrument.market == .usStocks {
            guard interval == .oneDay else { throw URLError(.unsupportedURL) }
            return try await IBKRMarket.candles(for: instrument)
        }
        #endif
        return try await fetch(for: instrument, interval: interval.rawValue, limit: 36)
    }

    static func fetch(for instrument: MarketInstrument, interval: String, limit: Int) async throws -> [Self] {
        let url = try instrument.market.url("klines", symbol: instrument.symbol, interval: interval, limit: limit)
        return try decode(await BinancePublicData.load(url))
    }

    static func decode(_ data: Data) throws -> [Self] {
        let bars = try JSONDecoder().decode([Self].self, from: data)
        guard zip(bars, bars.dropFirst()).allSatisfy({ $0.openTime < $1.openTime }) else {
            throw URLError(.cannotParseResponse)
        }
        return bars
    }
}

extension MarketCandle: Decodable {
    init(from decoder: Decoder) throws {
        var row = try decoder.unkeyedContainer()
        let milliseconds = try row.decode(Int64.self)
        func nextPrice() throws -> Decimal {
            let value = try row.decode(String.self)
            guard value.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
                  let price = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
                  !price.isNaN, price > 0 else { throw URLError(.cannotParseResponse) }
            return price
        }
        openTime = Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
        open = try nextPrice()
        high = try nextPrice()
        low = try nextPrice()
        close = try nextPrice()
        guard milliseconds > 0, low <= min(open, close), high >= max(open, close) else {
            throw URLError(.cannotParseResponse)
        }
    }
}
