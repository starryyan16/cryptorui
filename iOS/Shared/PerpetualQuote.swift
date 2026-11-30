import Foundation

/// APNs supplies both fields. A new activity has neither until the first trade arrives.
struct PerpetualQuote: Codable, Hashable, Sendable {
    let price: String?
    let tradeTime: Int64?
    var problem: String? = nil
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

    func supersedes(_ prior: Self) -> Bool {
        if let tradeTime { return tradeTime > (prior.tradeTime ?? 0) }
        return prior.date == nil && problem != nil && problem != prior.problem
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
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw QuoteFetchError.http(http.statusCode) }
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
        guard quote.decimalPrice != nil, let date = quote.date else { throw URLError(.cannotParseResponse) }
        guard quote.isRecent(at: now) else { throw QuoteFetchError.tradeAge(now.timeIntervalSince(date)) }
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

enum QuoteFetchError: Error {
    case http(Int)
    case tradeAge(TimeInterval)
}

struct QuoteRefreshDiagnostic {
    let outcome: String
    var httpStatus: Int?
    var urlError: Int?
    var ageSeconds: Double?

    init(_ outcome: String, ageSeconds: Double? = nil) {
        self.outcome = outcome
        self.ageSeconds = ageSeconds
    }

    init(error: any Error) {
        switch error {
        case QuoteFetchError.http(let status):
            outcome = "http_error"
            httpStatus = status
        case QuoteFetchError.tradeAge(let age):
            outcome = "trade_time_out_of_range"
            ageSeconds = age
        case let error as URLError:
            outcome = "url_error"
            urlError = error.code.rawValue
        default:
            outcome = "invalid_response"
        }
    }

    var problemLabel: String {
        switch outcome {
        case "http_error": return "行情服务不可用"
        case "trade_time_out_of_range": return "成交时间异常"
        case "url_error": return "行情连接失败"
        default: return "行情更新失败"
        }
    }

    func record(source: String, defaults: UserDefaults = .standard) {
        var fields: [String: Any] = ["time": Date.now.timeIntervalSince1970, "source": source, "outcome": outcome]
        fields["httpStatus"] = httpStatus
        fields["urlError"] = urlError
        fields["ageSeconds"] = ageSeconds
        defaults.set(fields, forKey: "priceIsland.lastQuoteRefresh")
    }
}

/// A failed or empty activity is retried once when the app returns from the background.
struct OpeningQuoteAttempts {
    private var attemptedID: String?

    mutating func begin(id: String) -> Bool {
        guard attemptedID != id else { return false }
        attemptedID = id
        return true
    }

    mutating func enterBackground() { attemptedID = nil }
}
