import Foundation
import Testing
@testable import PriceIsland

@Test func validatesTargetPriceWithoutRounding() {
    let english = Locale(identifier: "en_US")
    let german = Locale(identifier: "de_DE")
    let expected = Decimal(string: "0.00000013")
    #expect(PriceAlert.parseTarget(" 0.00000013 ", locale: english) == expected)
    #expect(PriceAlert.parseTarget("0,00000013", locale: german) == expected)
    for invalid in ["", "0", "-1", "10abc", "1..2", "1e9", "1,000", String(repeating: "1", count: 39)] {
        #expect(PriceAlert.parseTarget(invalid, locale: english) == nil)
    }
}

@Test @MainActor func triggersInclusiveThresholdsOnceAndPersistsTheirRemoval() throws {
    let suite = "PriceAlertTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var notifications: [(PriceAlert, Decimal)] = []
    let alerts = PriceAlerts(defaults: defaults) { notifications.append(($0, $1)) }
    let future = MarketInstrument.initial
    let spot = MarketInstrument(market: .spot, symbol: future.symbol, base: future.base, quote: future.quote,
                                perpetual: false, delivery: nil, precision: 2)
    alerts.add(for: future, target: 105, direction: .automatic, reference: 100)
    alerts.add(for: future, target: 95, direction: .automatic, reference: 100)
    alerts.add(for: spot, target: 105, direction: .above, reference: 100)
    #expect(alerts.armedInstruments.map(\.id) == [spot.id, future.id])
    alerts.observe(110, for: future, tradedAt: .distantPast)
    alerts.observe(104, for: future)
    #expect(notifications.isEmpty)
    alerts.observe(105, for: future)
    alerts.observe(110, for: future)
    alerts.observe(94, for: future)
    #expect(notifications.map { $0.0.direction } == [.above, .below])
    #expect(notifications.map { $0.1 } == [105, 94])
    #expect(alerts.armedInstruments == [spot])
    #expect(alerts.rules.map(\.instrument) == [spot])

    let reopened = PriceAlerts(defaults: defaults) { notifications.append(($0, $1)) }
    #expect(reopened.rules.map(\.instrument) == [spot])
    reopened.observe(120, for: future)
    #expect(notifications.count == 2)
    let id = try #require(reopened.rules.first { $0.instrument == spot }?.id)
    reopened.remove(id)
    reopened.observe(106, for: spot)
    #expect(notifications.count == 2)
    #expect(PriceAlerts(defaults: defaults) { _, _ in }.armedInstruments.isEmpty)
}

@Test @MainActor func migratesLegacyCompletedAlertsWithoutNotifyingAgain() throws {
    let suite = "PriceAlertTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let key = "PriceIsland.priceAlerts"
    let completed = PriceAlert(instrument: .initial, target: 101, direction: .above, triggeredAt: .now)
    let pending = PriceAlert(instrument: .initial, target: 110, direction: .above)
    defaults.set(try JSONEncoder().encode([completed, pending]), forKey: key)
    let alerts = PriceAlerts(defaults: defaults) { _, _ in Issue.record("No completed alert should ring again") }
    alerts.observe(105, for: .initial)
    #expect(alerts.rules.map(\.id) == [pending.id])
    let encoded = try #require(defaults.data(forKey: key))
    #expect(try JSONDecoder().decode([PriceAlert].self, from: encoded).map(\.id) == [pending.id])
}

@Test @MainActor func consumesAllMatchingAlertsBeforeDispatchingNotifications() throws {
    let suite = "PriceAlertTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var notified: [Decimal] = []
    let alerts = PriceAlerts(defaults: defaults) { alert, _ in
        #expect(PriceAlerts(defaults: defaults) { _, _ in }.rules.isEmpty)
        notified.append(alert.target)
    }
    alerts.add(for: .initial, target: 105, direction: .above, reference: 100)
    alerts.add(for: .initial, target: 106, direction: .above, reference: 100)
    alerts.observe(107, for: .initial)
    alerts.observe(108, for: .initial)
    #expect(notified == [106, 105])
    #expect(alerts.rules.isEmpty)
}

@Test @MainActor func determinesAutomaticDirectionFromTheFirstObservedPrice() throws {
    let suite = "PriceAlertTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var triggered: [Decimal] = []
    let alerts = PriceAlerts(defaults: defaults) { alert, _ in triggered.append(alert.target) }
    alerts.add(for: .initial, target: 100, direction: .automatic, reference: nil)
    alerts.add(for: .initial, target: 90, direction: .automatic, reference: nil)
    alerts.observe(100, for: .initial)
    #expect(triggered == [100])
    #expect(alerts.rules.first?.direction == .below)
    alerts.observe(90, for: .initial)
    #expect(triggered == [100, 90])
    #expect(alerts.rules.isEmpty)
}

@Test @MainActor func observesCrossingEvenWhenTheNextTradeReplacesItInDisplay() async throws {
    let suite = "PriceAlertTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var observed: [Decimal] = []
    let alerts = PriceAlerts(defaults: defaults) { _, price in observed.append(price) }
    alerts.add(for: .initial, target: 105, direction: .above, reference: 100)
    let feed = QuoteFeed()
    await feed.follow(connect: { receive in
        receive(Trade(id: 1, price: 100, time: .now))
        receive(Trade(id: 2, price: 106, time: .now))
        receive(Trade(id: 3, price: 101, time: .now))
    }, wait: { _ in throw CancellationError() }, onTrade: { trade in
        alerts.observe(trade.price, for: feed.instrument)
    })
    #expect(feed.trade?.price == 101)
    #expect(observed == [106])
}

@Test @MainActor func runsClockShortcutOnceForAnEnabledPriceAlert() throws {
    let suite = "PriceAlertTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var commands: [[String]] = []
    let run = { (arguments: [String]) in commands.append(arguments) }
    let alerts = PriceAlerts(defaults: defaults) { _, _ in
        MacPriceAlertTimer.startIfEnabled(defaults: defaults, launch: run)
    }

    alerts.add(for: .initial, target: 100, direction: .above, reference: nil)
    alerts.observe(101, for: .initial)
    #expect(commands.isEmpty)

    defaults.set(true, forKey: MacPriceAlertTimer.enabledKey)
    alerts.add(for: .initial, target: 110, direction: .above, reference: nil)
    alerts.observe(109, for: .initial)
    #expect(commands.isEmpty)
    alerts.observe(110, for: .initial)
    alerts.observe(111, for: .initial)
    #expect(commands == [["run", "cryptorui 到价计时器"]])
}
