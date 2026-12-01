import Foundation

enum QuoteDisplay {
    case following
    case paused(Trade?)

    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    var actionTitle: String { isPaused ? "恢复显示" : "暂停显示" }

    func trade(latest: Trade?) -> Trade? {
        switch self {
        case .following: latest
        case .paused(let frozen): frozen
        }
    }
}

@MainActor
final class DesktopQuoteSession {
    private(set) var feed: QuoteFeed
    private(set) var display: QuoteDisplay
    private var task: Task<Void, Never>?
    private let defaults: UserDefaults
    private let follow: @MainActor (QuoteFeed) async -> Void
    private static let pauseKey = "pausedPerpetualQuote"

    init(
        defaults: UserDefaults = .standard,
        follow: @escaping @MainActor (QuoteFeed) async -> Void = { await $0.follow() }
    ) {
        self.defaults = defaults
        self.follow = follow
        feed = QuoteFeed(instrument: MarketInstrument.saved(in: defaults), recordsHistory: true)
        if let snapshot = defaults.dictionary(forKey: Self.pauseKey) {
            if let id = snapshot["id"] as? Int64,
               let rawPrice = snapshot["price"] as? String,
               let price = Decimal(string: rawPrice, locale: Locale(identifier: "en_US_POSIX")),
               let time = snapshot["time"] as? Date {
                display = .paused(Trade(id: id, price: price, time: time))
            } else {
                display = .paused(nil)
            }
        } else {
            display = .following
        }
    }

    func start() {
        guard !display.isPaused, task == nil else { return }
        task = Task { [follow, feed] in
            guard !Task.isCancelled else { return }
            await follow(feed)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func select(_ instrument: MarketInstrument) {
        guard feed.instrument != instrument || (instrument.market == .aShares && !display.isPaused) else { return }
        stop()
        if display.isPaused {
            display = .paused(nil)
            defaults.set([String: String](), forKey: Self.pauseKey)
        }
        instrument.save(in: defaults)
        feed = QuoteFeed(instrument: instrument, recordsHistory: true)
        start()
    }

    func togglePause() {
        if display.isPaused {
            defaults.removeObject(forKey: Self.pauseKey)
            display = .following
            // A canceled listener can finish asynchronously after the next connection starts.
            feed = QuoteFeed(instrument: feed.instrument, recordsHistory: true)
            start()
        } else {
            let trade = feed.trade
            display = .paused(trade)
            stop()
            var snapshot: [String: Any] = [:]
            if let trade {
                snapshot = [
                    "id": trade.id,
                    "price": NSDecimalNumber(decimal: trade.price).stringValue,
                    "time": trade.time
                ]
            }
            defaults.set(snapshot, forKey: Self.pauseKey)
        }
    }
}
