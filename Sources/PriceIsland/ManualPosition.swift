import Foundation
import Observation

struct ManualPosition: Codable, Equatable {
    enum Side: String, Codable, CaseIterable {
        case long, short

        var title: String { self == .long ? "做多" : "做空" }
    }

    struct Valuation: Equatable {
        let profitLoss: Decimal
        let returnOnCapital: Decimal
    }

    let capital: Decimal
    let entryPrice: Decimal
    let side: Side
    let leverage: Decimal

    func isValid(for market: MarketVenue) -> Bool {
        guard [capital, entryPrice, leverage].allSatisfy({ !$0.isNaN && $0 > 0 }), leverage >= 1 else {
            return false
        }
        return market.isContract || (side == .long && leverage == 1)
    }

    func value(at price: Decimal?, market: MarketVenue) -> Valuation? {
        guard let price, !price.isNaN, price > 0, isValid(for: market) else { return nil }
        // Inverse contracts settle in the collateral coin, so the price move is divided by the exit price.
        let scale = market == .coinFutures ? price : entryPrice
        let direction = side == .long ? 1 : -1
        let gain = (price - entryPrice) / scale * leverage * Decimal(direction)
        let amount = capital * gain
        guard !gain.isNaN, !amount.isNaN else { return nil }
        return Valuation(profitLoss: amount, returnOnCapital: gain)
    }
}

extension MarketInstrument {
    var positionCurrency: String { market == .coinFutures ? base : quote }
}

@MainActor @Observable
final class ManualPositions {
    private var entries: [String: ManualPosition]
    private let defaults: UserDefaults
    private static let key = "PriceIsland.manualPositions"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: ManualPosition].self, from: $0) } ?? [:]
    }

    func position(for instrument: MarketInstrument) -> ManualPosition? {
        guard let position = entries[instrument.id], position.isValid(for: instrument.market) else { return nil }
        return position
    }

    func save(_ position: ManualPosition?, for instrument: MarketInstrument) {
        if let position, !position.isValid(for: instrument.market) { return }
        var updated = entries
        updated[instrument.id] = position
        guard let encoded = try? JSONEncoder().encode(updated) else { return }
        defaults.set(encoded, forKey: Self.key)
        entries = updated
    }
}
