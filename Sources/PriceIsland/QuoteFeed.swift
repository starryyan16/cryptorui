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
    @ObservationIgnored private var pendingTrade: Trade?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var nextRefresh = ContinuousClock.now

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
        self.pendingTrade = nil
        nextRefresh = ContinuousClock.now + .milliseconds(250)
    }
}
