import Foundation
import Observation

@MainActor
@Observable
final class QuoteFeed {
    enum Connection {
        case connecting, live, reconnecting

        var label: String {
            switch self {
            case .connecting: "连接中"
            case .live: "实时"
            case .reconnecting: "重连中"
            }
        }
    }

    private(set) var connection = Connection.connecting
    private(set) var trade: Trade?
    private(set) var history = QuoteHistory()
    private let recordsHistory: Bool
    @ObservationIgnored private var pendingTrade: Trade?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var nextRefresh = ContinuousClock.now

    init(recordsHistory: Bool = false) {
        self.recordsHistory = recordsHistory
    }

    func follow(
        connect: @MainActor (@escaping @MainActor (Trade) -> Void) async throws -> Void = BinanceTradeStream.connect,
        wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async {
        var delay = 1
        while !Task.isCancelled {
            do {
                try await connect { [weak self] trade in
                    guard !Task.isCancelled, let self else { return }
                    self.receive(trade)
                }
            } catch {
                // A failed connection and a graceful server close use the same retry path.
            }
            publishPending()
            guard !Task.isCancelled else { return }

            if connection == .live { delay = 1 }
            connection = .reconnecting
            do {
                try await wait(.seconds(delay))
            } catch {
                return
            }
            delay = min(delay * 2, 30)
        }
    }

    private func receive(_ newTrade: Trade) {
        if let last = pendingTrade ?? trade, newTrade.id <= last.id { return }
        pendingTrade = newTrade
        if connection != .live || ContinuousClock.now >= nextRefresh {
            publishPending()
            connection = .live
        } else if refresh == nil {
            let deadline = nextRefresh
            refresh = Task { [weak self] in
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                } catch {
                    return
                }
                self?.publishPending()
            }
        }
    }

    private func publishPending() {
        refresh?.cancel()
        refresh = nil
        guard let pendingTrade else { return }
        trade = pendingTrade
        if recordsHistory { history.append(pendingTrade) }
        self.pendingTrade = nil
        nextRefresh = ContinuousClock.now + .milliseconds(250)
    }
}

struct QuoteHistory {
    private(set) var samples: [Trade] = []

    mutating func append(_ trade: Trade) {
        if let last = samples.last, trade.id <= last.id || trade.time < last.time { return }
        samples.removeAll { $0.time <= trade.time.addingTimeInterval(-60) }
        if let last = samples.last,
           floor(trade.time.timeIntervalSince1970) == floor(last.time.timeIntervalSince1970) {
            samples.removeLast()
        }
        samples.append(trade)
    }
}
