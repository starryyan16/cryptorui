import Foundation

/// APNs supplies both fields. A new activity has neither until the first trade arrives.
struct PerpetualQuote: Codable, Hashable, Sendable {
    let price: String?
    let tradeTime: Int64?
    var problem: String? = nil
    var exchangeClock: ExchangeClockSample? = nil
    var stockStatus: String? = nil
    static let connecting = Self(price: nil, tradeTime: nil)

    var date: Date? {
        guard let tradeTime, tradeTime > 0, price != nil else { return nil }
        return Date(timeIntervalSince1970: Double(tradeTime) / 1_000)
    }

    var decimalPrice: Decimal? {
        guard let price, price.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              let value = Decimal(string: price, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN, value > 0 else { return nil }
        return value
    }

    func formattedPrice(for instrument: MarketInstrument = .initial, locale: Locale = .current) -> String {
        instrument.format(decimalPrice, locale: locale)
    }

    func supersedes(_ prior: Self) -> Bool {
        if let tradeTime {
            if tradeTime == prior.tradeTime {
                return (exchangeClock != nil && prior.exchangeClock == nil)
                    || (stockStatus != nil && (stockStatus != prior.stockStatus || price != prior.price))
            }
            return tradeTime > (prior.tradeTime ?? 0)
        }
        guard prior.date == nil else { return false }
        if stockStatus != nil, decimalPrice != nil { return price != prior.price || stockStatus != prior.stockStatus }
        return problem != nil && problem != prior.problem
    }

    /// Absolute exchange tradeTime remains unchanged for display and ordering.
    var deviceTradeDate: Date? { date?.addingTimeInterval(-(exchangeClock?.offset ?? 0)) }

    func staleDate(usesBroadcast: Bool, now: Date = .now) -> Date {
        guard let deviceTradeDate else { return now.addingTimeInterval(15) }
        return deviceTradeDate.addingTimeInterval(usesBroadcast ? 90 : 15)
    }

    func isRecent(at now: Date = .now) -> Bool {
        canDisplay(at: now, allowOlder: false)
    }

    func canDisplay(at now: Date = .now, allowOlder: Bool) -> Bool {
        guard let deviceTradeDate else { return allowOlder && stockStatus != nil && decimalPrice != nil }
        return deviceTradeDate <= now.addingTimeInterval(5)
            && (allowOlder || now < staleDate(usesBroadcast: false))
    }
}

/// An HTTPS Date header has one-second resolution. The request midpoint estimates
/// when the response was timestamped; Age accounts for time spent in an HTTP cache.
struct ExchangeClockSample: Codable, Hashable, Sendable {
    let offset: TimeInterval  // exchange time minus local device time
    let sampledAt: Date

    init?(httpDate: String?, cacheAge: String?, started: Date, received: Date) {
        guard let httpDate else { return nil }
        let roundTrip = received.timeIntervalSince(started)
        guard (0...10).contains(roundTrip) else { return nil }
        guard let age = Int(cacheAge ?? "0"), age >= 0 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let serverDate = formatter.date(from: httpDate) else { return nil }
        let midpoint = started.addingTimeInterval(roundTrip / 2)
        offset = serverDate.addingTimeInterval(Double(age) + 0.5).timeIntervalSince(midpoint)
        sampledAt = received
    }

    func isUsable(at now: Date = .now) -> Bool {
        (0..<30 * 60).contains(now.timeIntervalSince(sampledAt))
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
    static func latestTrade(for instrument: MarketInstrument = .initial, allowOlder: Bool = false) async throws -> Self {
        let url = try instrument.market.url("trades", symbol: instrument.symbol, limit: 1)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let started = Date.now
        let (data, response) = try await URLSession.shared.data(for: request)
        let received = Date.now
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw QuoteFetchError.http(http.statusCode) }
        guard http.url?.scheme == "https", http.url?.host == url.host else { throw URLError(.badServerResponse) }
        let clock = ExchangeClockSample(httpDate: http.value(forHTTPHeaderField: "Date"),
                                        cacheAge: http.value(forHTTPHeaderField: "Age"),
                                        started: started, received: received)
        return try decodeLatestTrade(data, now: received, clock: clock, allowOlder: allowOlder)
    }

    static func decodeLatestTrade(_ data: Data, now: Date = .now, clock: ExchangeClockSample? = nil,
                                  allowOlder: Bool = false) throws -> Self {
        struct RecentTrade: Decodable {
            let price: String
            let time: Int64
        }
        let trades = try JSONDecoder().decode([RecentTrade].self, from: data)
        guard let trade = trades.last else { throw URLError(.cannotParseResponse) }
        var quote = Self(price: trade.price, tradeTime: trade.time)
        quote.exchangeClock = clock
        guard quote.decimalPrice != nil, let date = quote.deviceTradeDate else { throw URLError(.cannotParseResponse) }
        guard quote.canDisplay(at: now, allowOlder: allowOlder) else {
            throw QuoteFetchError.tradeAge(now.timeIntervalSince(date))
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
        allowOlder: Bool = false,
        fetch: () async throws -> PerpetualQuote,
        publish: (PerpetualQuote) async -> Void
    ) async throws -> Bool {
        guard !Task.isCancelled, currentID() == id else { return false }
        let quote = try await fetch()
        guard !Task.isCancelled, currentID() == id, quote.canDisplay(allowOlder: allowOlder) else { return false }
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
    var clockOffsetSeconds: Double?

    init(_ outcome: String, ageSeconds: Double? = nil, clockOffsetSeconds: Double? = nil) {
        self.outcome = outcome
        self.ageSeconds = ageSeconds
        self.clockOffsetSeconds = clockOffsetSeconds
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
        // Keep the first healthy stream result; new errors, recoveries and background
        // runs remain observable without writing preferences on every trading tick.
        if source == "stream", outcome == "submitted" || outcome == "already_current",
           let prior = defaults.dictionary(forKey: "priceIsland.lastQuoteRefresh"),
           prior["source"] as? String == source,
           ["submitted", "already_current"].contains(prior["outcome"] as? String ?? "") { return }
        var fields: [String: Any] = ["time": Date.now.timeIntervalSince1970, "source": source, "outcome": outcome]
        fields["httpStatus"] = httpStatus
        fields["urlError"] = urlError
        fields["ageSeconds"] = ageSeconds
        fields["clockOffsetSeconds"] = clockOffsetSeconds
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
