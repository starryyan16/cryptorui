import Foundation
import Testing
@testable import PriceIsland

@Test func cashPositionTracksMovementInItsQuoteCurrency() {
    let position = ManualPosition(capital: 1_000, entryPrice: 100, side: .long, leverage: 1)
    for market in [MarketVenue.spot, .aShares, .usStocks] {
        #expect(position.value(at: 110, market: market) ==
                .init(profitLoss: 100, returnOnCapital: Decimal(1) / 10))
        #expect(position.value(at: 95, market: market) ==
                .init(profitLoss: -50, returnOnCapital: Decimal(-5) / 100))
        #expect(position.value(at: 100, market: market) == .init(profitLoss: 0, returnOnCapital: 0))
    }
}

@Test func linearFuturesUseMarginLeverageAndDirection() {
    let long = ManualPosition(capital: 1_000, entryPrice: 50_000, side: .long, leverage: 5)
    let short = ManualPosition(capital: 1_000, entryPrice: 50_000, side: .short, leverage: 5)
    let entryMove = Decimal(1) / 10
    #expect(long.value(at: 51_000, market: .usdFutures) == .init(profitLoss: 100, returnOnCapital: entryMove))
    #expect(short.value(at: 51_000, market: .usdFutures) == .init(profitLoss: -100, returnOnCapital: -entryMove))
    #expect(short.value(at: 49_000, market: .usdFutures) == .init(profitLoss: 100, returnOnCapital: entryMove))
}

@Test func inverseFuturesValueProfitInTheCollateralCoin() {
    let long = ManualPosition(capital: Decimal(1) / 10, entryPrice: 50_000, side: .long, leverage: 2)
    let short = ManualPosition(capital: Decimal(1) / 10, entryPrice: 50_000, side: .short, leverage: 2)
    #expect(long.value(at: 62_500, market: .coinFutures) ==
            .init(profitLoss: Decimal(4) / 100, returnOnCapital: Decimal(4) / 10))
    #expect(short.value(at: 62_500, market: .coinFutures) ==
            .init(profitLoss: Decimal(-4) / 100, returnOnCapital: Decimal(-4) / 10))
    let bitcoin = MarketInstrument(market: .coinFutures, symbol: "BTCUSD_PERP", base: "BTC",
                                   quote: "USD", perpetual: true, delivery: nil, precision: 2)
    #expect(bitcoin.positionCurrency == "BTC")
    #expect(MarketInstrument.initial.positionCurrency == "USDT")
}

@Test func invalidPositionOrMissingQuoteNeverShowsABogusValuation() {
    let valid = ManualPosition(capital: 100, entryPrice: 10, side: .long, leverage: 1)
    let zero = ManualPosition(capital: 100, entryPrice: 0, side: .long, leverage: 1)
    let short = ManualPosition(capital: 100, entryPrice: 10, side: .short, leverage: 1)
    let leveraged = ManualPosition(capital: 100, entryPrice: 10, side: .long, leverage: 2)
    let invalidLeverage = ManualPosition(capital: 100, entryPrice: 10, side: .long, leverage: Decimal(1) / 2)
    #expect(valid.value(at: nil, market: .usdFutures) == nil)
    #expect(valid.value(at: 0, market: .coinFutures) == nil)
    #expect(zero.value(at: 20, market: .spot) == nil)
    #expect(short.value(at: 20, market: .spot) == nil)
    #expect(leveraged.value(at: 20, market: .usStocks) == nil)
    #expect(invalidLeverage.value(at: 20, market: .usdFutures) == nil)
}

@Test @MainActor func positionsPersistAndCanBeUpdatedAndRemovedPerMarket() throws {
    let key = "ManualPositionTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: key))
    defer { defaults.removePersistentDomain(forName: key) }
    let futures = MarketInstrument.initial
    let spot = MarketInstrument(market: .spot, symbol: "BTCUSDT", base: "BTC",
                                 quote: "USDT", perpetual: false, delivery: nil, precision: 2)
    let first = ManualPosition(capital: 1_000, entryPrice: 50_000, side: .long, leverage: 2)
    let edited = ManualPosition(capital: 500, entryPrice: 60_000, side: .short, leverage: 3)
    let cash = ManualPosition(capital: 500, entryPrice: 60_000, side: .long, leverage: 1)

    let positions = ManualPositions(defaults: defaults)
    positions.save(first, for: futures)
    positions.save(cash, for: spot)
    positions.save(edited, for: futures)
    positions.save(edited, for: spot)
    let restored = ManualPositions(defaults: defaults)
    #expect(restored.position(for: futures) == edited)
    #expect(restored.position(for: spot) == cash)
    restored.save(nil, for: futures)
    let reopened = ManualPositions(defaults: defaults)
    #expect(reopened.position(for: futures) == nil)
    #expect(reopened.position(for: spot) == cash)
}

@Test func profitLossUsesTheSameDisplayedPriceWhenPaused() {
    let position = ManualPosition(capital: 100, entryPrice: 10, side: .long, leverage: 1)
    let saved = Trade(id: 1, price: 11, time: .now)
    let latest = Trade(id: 2, price: 9, time: .now)
    let paused = QuoteDisplay.paused(saved).trade(latest: latest)?.price
    let following = QuoteDisplay.following.trade(latest: latest)?.price
    #expect(position.value(at: paused, market: .spot)?.profitLoss == 10)
    #expect(position.value(at: following, market: .spot)?.profitLoss == -10)
}

@Test func expandedIslandMakesRoomForPositionWithoutChangingCompactFrame() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let expanded = IslandLayout.frame(expanded: true, screen: screen, visible: screen, topInset: 0)
    let expandedWithPosition = IslandLayout.frame(expanded: true, screen: screen, visible: screen, topInset: 0,
                                                   showsPosition: true)
    let compact = IslandLayout.frame(expanded: false, screen: screen, visible: screen, topInset: 0)
    let compactWithPosition = IslandLayout.frame(expanded: false, screen: screen, visible: screen, topInset: 0,
                                                  showsPosition: true)
    #expect(expandedWithPosition.height > expanded.height)
    #expect(expandedWithPosition.maxY == expanded.maxY)
    #expect(compactWithPosition == compact)
}
