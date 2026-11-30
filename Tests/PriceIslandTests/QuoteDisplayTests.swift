import Foundation
import Testing
@testable import PriceIsland

@Test(.timeLimit(.minutes(1)))
@MainActor func pauseStopsSubscriptionAndRestoresFrozenTradeUntilManualResume() async throws {
    let suite = "PriceIslandTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let first = Trade(id: 1, price: Decimal(6_123_456) / 100, time: Date(timeIntervalSince1970: 100))
    let second = Trade(id: 2, price: 62_000, time: Date(timeIntervalSince1970: 110))
    let (subscribed, started) = AsyncStream.makeStream(of: Int.self)
    let (unsubscribed, stopped) = AsyncStream.makeStream(of: Bool.self)
    var connections = 0
    let follow: @MainActor (QuoteFeed) async -> Void = { feed in
        connections += 1
        await feed.follow(connect: { receive in
            receive(connections == 1 ? first : second)
            started.yield(connections)
            try await Task.sleep(for: .seconds(10))
        }, wait: { _ in throw CancellationError() })
        stopped.yield(Task.isCancelled)
    }

    var starts = subscribed.makeAsyncIterator()
    var stops = unsubscribed.makeAsyncIterator()
    let session = DesktopQuoteSession(defaults: defaults, follow: follow)
    session.start()
    #expect(await starts.next() == 1)
    let originalFeed = session.feed
    session.togglePause()
    #expect(await stops.next() == true)
    #expect(session.display.actionTitle == "恢复显示")
    #expect(session.display.trade(latest: second) == first)

    let relaunched = DesktopQuoteSession(defaults: defaults, follow: follow)
    relaunched.start()
    await Task.yield()
    #expect(connections == 1)
    #expect(relaunched.display.isPaused)
    #expect(relaunched.display.trade(latest: second) == first)

    session.togglePause()
    defer { session.stop() }
    #expect(await starts.next() == 2)
    #expect(session.feed !== originalFeed)
    #expect(session.display.actionTitle == "暂停显示")
    #expect(session.display.trade(latest: session.feed.trade) == second)
    #expect(!DesktopQuoteSession(defaults: defaults).display.isPaused)
}

@Test @MainActor func pauseBeforeFirstTradeSurvivesRelaunch() throws {
    let suite = "PriceIslandTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let session = DesktopQuoteSession(defaults: defaults)
    session.togglePause()
    let restored = DesktopQuoteSession(defaults: defaults)
    let trade = Trade(id: 1, price: 61_000, time: .now)
    #expect(restored.display.isPaused)
    #expect(restored.display.trade(latest: trade) == nil)
}

@Test(.timeLimit(.minutes(1)))
@MainActor func launchWaitsForEnableThenStopCancelsSubscription() async throws {
    let suite = "PriceIslandTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let (events, result) = AsyncStream.makeStream(of: Bool.self)
    let session = DesktopQuoteSession(defaults: defaults) { _ in
        result.yield(true)
        try? await Task.sleep(for: .seconds(30))
        result.yield(Task.isCancelled)
        result.finish()
    }
    // Even a previously paused installation must be able to start with one explicit click.
    session.togglePause()
    var calls = 0
    let restored = DesktopQuoteSession(defaults: defaults) { _ in calls += 1 }
    await Task.yield()
    #expect(calls == 0)
    #expect(restored.display.isPaused)

    var iterator = events.makeAsyncIterator()
    session.enable()
    #expect(await iterator.next() == true)
    #expect(!session.display.isPaused)
    session.stop()
    #expect(await iterator.next() == true)
}
