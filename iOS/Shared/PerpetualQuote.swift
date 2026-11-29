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
