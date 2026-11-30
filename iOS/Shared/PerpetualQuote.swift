import Foundation

/// The same keys and units are used by ActivityKit and the APNs publisher.
struct PerpetualQuote: Codable, Hashable, Sendable {
    let price: String
    let tradeTime: Int64

    var date: Date { Date(timeIntervalSince1970: Double(tradeTime) / 1_000) }

    func formattedPrice(locale: Locale = .current) -> String {
        guard price.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              let value = Decimal(string: price, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return "—" }
        return value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    func staleDate(usesBroadcast: Bool) -> Date {
        date.addingTimeInterval(usesBroadcast ? 90 : 15)
    }

    func isRecent(at now: Date = .now) -> Bool {
        date <= now.addingTimeInterval(5) && now < staleDate(usesBroadcast: false)
    }
}

/// The presence of a saved pause also stops automatic updates before the first trade.
struct DisplayPause: Codable, Equatable {
    let quote: PerpetualQuote?
    private static let key = "priceIsland.displayPause"

    static func load(from defaults: UserDefaults = .standard) -> Self? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func clear(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
