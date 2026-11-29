import Foundation

@main
enum QuoteStateChecks {
    static func main() throws {
        let json = Data(#"{"price":"91317.1000","tradeTime":1700000000123}"#.utf8)
        let state = try JSONDecoder().decode(PerpetualQuote.self, from: json)
        precondition(state.formattedPrice(locale: Locale(identifier: "en_US")) == "91,317.10")
        precondition(state.date == Date(timeIntervalSince1970: 1_700_000_000.123))
        precondition(state.staleDate(usesBroadcast: true) == state.date.addingTimeInterval(90))
        precondition(state.isRecent(at: state.date.addingTimeInterval(14.99)))
        precondition(!state.isRecent(at: state.date.addingTimeInterval(15)))
        precondition(!state.isRecent(at: state.date.addingTimeInterval(-6)))
        let encoded = try JSONEncoder().encode(state)
        let fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        precondition(fields?["price"] as? String == "91317.1000")
        precondition(fields?["tradeTime"] as? Int64 == 1_700_000_000_123)
        for invalid in ["", "-1", "0", "120xyz"] {
            precondition(PerpetualQuote(price: invalid, tradeTime: 1).formattedPrice() == "—")
        }
        print("iPhone quote payload, precision and freshness checks passed")
    }
}
