import Foundation

/// APNs supplies both fields. A new activity has neither until the first trade arrives.
struct PerpetualQuote: Codable, Hashable, Sendable {
    let price: String?
    let tradeTime: Int64?
    static let connecting = Self(price: nil, tradeTime: nil)

    var date: Date? {
        guard let tradeTime, tradeTime > 0, price != nil else { return nil }
        return Date(timeIntervalSince1970: Double(tradeTime) / 1_000)
    }

    private var decimalPrice: Decimal? {
        guard let price, price.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              let value = Decimal(string: price, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN, value > 0 else { return nil }
        return value
    }

    func formattedPrice(locale: Locale = .current) -> String {
        guard let value = decimalPrice else { return "—" }
        return value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    func staleDate(usesBroadcast: Bool, now: Date = .now) -> Date {
        guard let date else { return now.addingTimeInterval(15) }
        return date.addingTimeInterval(usesBroadcast ? 90 : 15)
    }

    func isRecent(at now: Date = .now) -> Bool {
        guard let date else { return false }
        return date <= now.addingTimeInterval(5) && now < staleDate(usesBroadcast: false)
    }
}

enum ActivitySession {
    private static let key = "priceIsland.openActivityID"

    static func restoredID(in activeIDs: [String], defaults: UserDefaults = .standard) -> String? {
        guard let id = defaults.string(forKey: key), activeIDs.contains(id) else { return nil }
        return id
    }

    static func store(_ id: String?, defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: key)
    }
}

extension PerpetualQuote {
    static func latestFuturesTrade() async throws -> Self {
        let url = URL(string: "https://fapi.binance.com/fapi/v1/trades?symbol=BTCUSDT&limit=1")!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try decodeLatestTrade(data)
    }

    static func decodeLatestTrade(_ data: Data, now: Date = .now) throws -> Self {
        struct RecentTrade: Decodable {
            let price: String
            let time: Int64
        }
        let trades = try JSONDecoder().decode([RecentTrade].self, from: data)
        guard let trade = trades.last else { throw URLError(.cannotParseResponse) }
        let quote = Self(price: trade.price, tradeTime: trade.time)
        guard quote.decimalPrice != nil, quote.isRecent(at: now) else {
            throw URLError(.cannotParseResponse)
        }
        return quote
    }
}

extension ActivitySession {
    static func permitsLocalRefresh(paused: Bool, broadcasts: Bool) -> Bool {
        !paused && !broadcasts
    }

    @MainActor
    static func refresh(
        id: String,
        currentID: () -> String?,
        fetch: () async throws -> PerpetualQuote,
        publish: (PerpetualQuote) async -> Void
    ) async throws -> Bool {
        guard !Task.isCancelled, currentID() == id else { return false }
        let quote = try await fetch()
        guard !Task.isCancelled, currentID() == id, quote.isRecent() else { return false }
        await publish(quote)
        return !Task.isCancelled
    }
}
