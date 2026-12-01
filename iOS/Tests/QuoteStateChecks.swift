import Foundation

@main
enum QuoteStateChecks {
    static func main() async throws {
        let json = Data(#"{"price":"91317.1000","tradeTime":1700000000123}"#.utf8)
        let state = try JSONDecoder().decode(PerpetualQuote.self, from: json)
        precondition(state.formattedPrice(locale: Locale(identifier: "en_US")) == "91,317.10")
        let date = Date(timeIntervalSince1970: 1_700_000_000.123)
        precondition(state.date == date)
        precondition(state.staleDate(usesBroadcast: true) == date.addingTimeInterval(90))
        precondition(state.isRecent(at: date.addingTimeInterval(14.99)))
        precondition(!state.isRecent(at: date.addingTimeInterval(15)))
        precondition(!state.isRecent(at: date.addingTimeInterval(-6)))
        let encoded = try JSONEncoder().encode(state)
        let fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        precondition(fields?["price"] as? String == "91317.1000")
        precondition(fields?["tradeTime"] as? Int64 == 1_700_000_000_123)
        let suite = "price-island-power-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("{}".utf8), forKey: "priceIsland.displayPause")
        precondition(ActivitySession.restoredID(in: ["old-paused"], defaults: defaults) == nil)
        ActivitySession.store("new-session", defaults: defaults)
        precondition(ActivitySession.restoredID(in: ["new-session"], defaults: defaults) == "new-session")
        precondition(ActivitySession.restoredID(in: ["foreign-activity"], defaults: defaults) == nil)
        ActivitySession.store(nil, defaults: defaults)
        precondition(ActivitySession.restoredID(in: ["new-session"], defaults: defaults) == nil)
        var attempts = OpeningQuoteAttempts()
        precondition(attempts.begin(id: "first"))
        precondition(!attempts.begin(id: "first"))
        attempts.enterBackground()
        precondition(attempts.begin(id: "first"))
        precondition(attempts.begin(id: "new-session"))
        let refused = QuoteRefreshDiagnostic(error: QuoteFetchError.http(451))
        refused.record(source: "opening", defaults: defaults)
        let fieldsAfterError = defaults.dictionary(forKey: "priceIsland.lastQuoteRefresh")!
        precondition(fieldsAfterError["httpStatus"] as? Int == 451)
        precondition(Set(fieldsAfterError.keys) == ["time", "source", "outcome", "httpStatus"])
        let clockError = QuoteRefreshDiagnostic(error: QuoteFetchError.tradeAge(-12))
        clockError.record(source: "restore", defaults: defaults)
        let latestDiagnostic = defaults.dictionary(forKey: "priceIsland.lastQuoteRefresh")!
        precondition(latestDiagnostic["ageSeconds"] as? Double == -12 && latestDiagnostic["httpStatus"] == nil)
        precondition(QuoteRefreshDiagnostic(error: URLError(.timedOut)).urlError == URLError.timedOut.rawValue)
        let initial = PerpetualQuote.connecting
        var unavailable = initial
        unavailable.problem = refused.problemLabel
        precondition(unavailable.supersedes(initial))
        precondition(!unavailable.supersedes(state))
        precondition(!unavailable.supersedes(unavailable))
        precondition(state.supersedes(unavailable))
        precondition(!initial.supersedes(state))
        let delayedStock = PerpetualQuote(price: "350.10", tradeTime: 1_700_000_000_123, stockStatus: "延迟行情")
        precondition(delayedStock.canDisplay(at: date.addingTimeInterval(900), allowOlder: true))
        precondition(!delayedStock.isRecent(at: date.addingTimeInterval(900)))
        let untimedStock = PerpetualQuote(price: "350.11", tradeTime: nil, stockStatus: "收盘快照")
        precondition(untimedStock.canDisplay(at: date, allowOlder: true))
        precondition(!untimedStock.canDisplay(at: date, allowOlder: false))
        precondition(untimedStock.supersedes(initial))
        precondition(!untimedStock.supersedes(delayedStock))
        let updatedStatus = PerpetualQuote(price: "350.10", tradeTime: 1_700_000_000_123, stockStatus: "实时")
        precondition(updatedStatus.supersedes(delayedStock))
        let encodedStock = try JSONEncoder().encode(delayedStock)
        let restoredStock = try JSONDecoder().decode(PerpetualQuote.self, from: encodedStock)
        precondition(restoredStock == delayedStock)
        precondition(initial.date == nil && initial.formattedPrice() == "—")
        precondition(!initial.isRecent(at: date))
        precondition(initial.staleDate(usesBroadcast: false, now: date) == date.addingTimeInterval(15))
        let roundtrip = try JSONDecoder().decode(PerpetualQuote.self, from: JSONEncoder().encode(initial))
        precondition(roundtrip == initial)
        precondition(ActivitySession.permitsLocalRefresh(paused: false, broadcasts: false))
        precondition(!ActivitySession.permitsLocalRefresh(paused: true, broadcasts: false))
        precondition(!ActivitySession.permitsLocalRefresh(paused: true, broadcasts: true))
        precondition(!ActivitySession.permitsLocalRefresh(paused: false, broadcasts: true))
        var currentID: String? = "open"
        var received: PerpetualQuote?
        let liveQuote = PerpetualQuote(price: "123.5", tradeTime: Int64(Date().timeIntervalSince1970 * 1000))
        var accepted = try await ActivitySession.refresh(id: "open", currentID: { currentID },
            fetch: { liveQuote }, publish: { received = $0 })
        precondition(accepted && received == liveQuote)
        received = nil
        accepted = try await ActivitySession.refresh(id: "open", currentID: { currentID },
            fetch: { currentID = "reopened"; return liveQuote }, publish: { received = $0 })
        precondition(!accepted && received == nil)
        accepted = try await ActivitySession.refresh(id: "closed", currentID: { nil },
            fetch: { fatalError("Closed session must never fetch") }, publish: { _ in fatalError() })
        precondition(!accepted)
        accepted = try await ActivitySession.refresh(id: "reopened", currentID: { currentID },
            fetch: { state }, publish: { _ in fatalError("Outdated quote reached the widget") })
        precondition(!accepted)
        received = nil
        accepted = try await ActivitySession.refresh(id: "reopened", currentID: { currentID }, allowOlder: true,
            fetch: { state }, publish: { received = $0 })
        precondition(accepted && received == state && !state.isRecent())
        let expired = Task { @MainActor in
            try await ActivitySession.refresh(id: "open", currentID: { "open" }, fetch: {
                withUnsafeCurrentTask { $0?.cancel() }
                return liveQuote
            }, publish: { _ in fatalError("An expired task must not publish") })
        }
        let completedAfterExpiration = try await expired.value
        precondition(!completedAfterExpiration)
        for invalid in ["", "-1", "0", "120xyz"] {
            precondition(PerpetualQuote(price: invalid, tradeTime: 1).formattedPrice() == "—")
        }
        let recent = Data(#"[{"time":1700000000123,"price":"91317.1000"}]"#.utf8)
        precondition(state.exchangeClock == nil)
        let serverDateHeader = "Tue, 14 Nov 2023 22:13:20 GMT"
        let serverMidpoint = Date(timeIntervalSince1970: 1_700_000_000.5)
        for skew in [-65.0, 7.554446, 120.0] {
            let deviceMidpoint = serverMidpoint.addingTimeInterval(-skew)
            let start = deviceMidpoint.addingTimeInterval(-0.1)
            let end = deviceMidpoint.addingTimeInterval(0.1)
            let anchor = ExchangeClockSample(httpDate: serverDateHeader, cacheAge: nil, started: start, received: end)!
            precondition(abs(anchor.offset - skew) < 0.001)
            let adjusted = try PerpetualQuote.decodeLatestTrade(recent, now: end, clock: anchor)
            precondition(adjusted.isRecent(at: end) && adjusted.tradeTime == state.tradeTime)
            precondition(adjusted.date == date && adjusted.supersedes(state))
            precondition(abs(adjusted.staleDate(usesBroadcast: false).timeIntervalSince(date) - (15 - skew)) < 0.001)
            let decoded = try JSONDecoder().decode(PerpetualQuote.self, from: JSONEncoder().encode(adjusted))
            precondition(decoded == adjusted)
            precondition(!anchor.isUsable(at: end.addingTimeInterval(1_800)))
            precondition((try? PerpetualQuote.decodeLatestTrade(recent, now: end.addingTimeInterval(16), clock: anchor)) == nil)
            let future = Data(#"[{"time":1700000007000,"price":"91317.10"}]"#.utf8)
            precondition((try? PerpetualQuote.decodeLatestTrade(future, now: end, clock: anchor)) == nil)
            precondition((try? PerpetualQuote.decodeLatestTrade(future, now: end, clock: anchor, allowOlder: true)) == nil)
            let cached = ExchangeClockSample(httpDate: serverDateHeader, cacheAge: "45", started: start, received: end)!
            precondition((try? PerpetualQuote.decodeLatestTrade(recent, now: end, clock: cached)) == nil)
        }
        QuoteRefreshDiagnostic("submitted").record(source: "stream", defaults: defaults)
        QuoteRefreshDiagnostic("already_current").record(source: "stream", defaults: defaults)
        precondition(defaults.dictionary(forKey: "priceIsland.lastQuoteRefresh")?["outcome"] as? String == "submitted")
        QuoteRefreshDiagnostic("activity_not_listed").record(source: "stream", defaults: defaults)
        precondition(defaults.dictionary(forKey: "priceIsland.lastQuoteRefresh")?["outcome"] as? String == "activity_not_listed")
        let backgroundQuote = try PerpetualQuote.decodeLatestTrade(recent, now: date)
        precondition(backgroundQuote == state)
        for data in ["[]", #"[{"time":1700000000123,"price":"0"}]"#, #"[{"time":1700000000123,"price":"1x"}]"#] {
            precondition((try? PerpetualQuote.decodeLatestTrade(Data(data.utf8), now: date)) == nil)
        }
        precondition((try? PerpetualQuote.decodeLatestTrade(recent, now: date.addingTimeInterval(16))) == nil)
        let older = try PerpetualQuote.decodeLatestTrade(recent, now: date.addingTimeInterval(180), allowOlder: true)
        precondition(older == state && older.staleDate(usesBroadcast: false) < date.addingTimeInterval(180))
        let spot = MarketInstrument(market: .spot, symbol: "ETHUSDT", base: "ETH", quote: "USDT",
                                    perpetual: false, delivery: nil, precision: 6)
        let coin = MarketInstrument(market: .coinFutures, symbol: "BTCUSD_PERP", base: "BTC", quote: "USD",
                                    perpetual: true, delivery: nil, precision: 1)
        precondition(!spot.isLegacyBroadcastMarket && !coin.isLegacyBroadcastMarket)
        let small = PerpetualQuote(price: "0.000123", tradeTime: 1_700_000_000_123)
        precondition(small.formattedPrice(for: spot, locale: Locale(identifier: "en_US")) == "0.000123")
        if ProcessInfo.processInfo.environment["PRICE_ISLAND_LIVE_TEST"] == "1" {
            let fresh = try await PerpetualQuote.latestTrade()
            precondition(fresh.isRecent() && fresh.formattedPrice() != "—")
            async let spotQuote = PerpetualQuote.latestTrade(for: spot)
            async let coinQuote = PerpetualQuote.latestTrade(for: coin)
            let additionalQuotes = try await [spotQuote, coinQuote]
            precondition(additionalQuotes.allSatisfy { $0.isRecent() && $0.exchangeClock != nil })
        }
        print("iPhone quote payload, precision and freshness checks passed")
    }
}
