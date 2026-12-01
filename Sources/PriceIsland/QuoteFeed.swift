import Foundation
import Observation

@MainActor
@Observable
final class QuoteFeed {
    enum Connection {
        case connecting, live, reconnecting, marketSnapshot, stockUnavailable

        var label: String {
            switch self {
            case .connecting: "连接中"
            case .live: "实时"
            case .reconnecting: "重连中"
            case .marketSnapshot: "行情快照"
            case .stockUnavailable: "行情暂不可用"
            }
        }
    }

    private(set) var connection = Connection.connecting
    private(set) var trade: Trade?
    private(set) var history = QuoteHistory()
    #if os(macOS)
    private(set) var stockSnapshot: StockSnapshot?
    private(set) var stockError: HithinkFinanceError?
    private(set) var ibkrError: IBKRMarketError?
    var stockErrorText: String? { stockError?.text ?? ibkrError?.text }
    #endif
    let instrument: MarketInstrument
    private let recordsHistory: Bool
    @ObservationIgnored private var pendingTrade: Trade?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var nextRefresh = ContinuousClock.now

    init(instrument: MarketInstrument = .initial, recordsHistory: Bool = false) {
        self.instrument = instrument
        self.recordsHistory = recordsHistory
    }

    func follow(
        connect: (@MainActor (@escaping @MainActor (Trade) -> Void) async throws -> Void)? = nil,
        wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        onTrade: (@MainActor (Trade) -> Void)? = nil
    ) async {
        #if os(macOS)
        if instrument.market.isStock, connect == nil {
            await followStockSnapshots(
                load: instrument.market == .usStocks ? IBKRMarket.snapshot : HithinkFinance.snapshot,
                wait: wait, onTrade: onTrade
            )
            return
        }
        #endif
        let connectToMarket = connect ?? { try await BinanceTradeStream.connect(to: self.instrument, receive: $0) }
        let snapshot = connect == nil && recordsHistory ? Task { [weak self, instrument] in
            guard let trade = try? await BinanceTradeStream.snapshot(for: instrument),
                  !Task.isCancelled, let self, self.trade == nil, pendingTrade == nil else { return }
            self.trade = trade
        } : nil
        defer { snapshot?.cancel() }
        var delay = 1
        while !Task.isCancelled {
            do {
                try await connectToMarket { [weak self] trade in
                    guard !Task.isCancelled, let self else { return }
                    self.receive(trade, onTrade: onTrade)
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

    #if os(macOS)
    func followStockSnapshots(
        load: (MarketInstrument) async throws -> StockSnapshot = HithinkFinance.snapshot,
        wait: @MainActor (Duration) async throws -> Void,
        onTrade: (@MainActor (Trade) -> Void)?
    ) async {
        let usesIBKR = instrument.market == .usStocks
        var retry = 30
        while !Task.isCancelled {
            var delay = usesIBKR ? Duration.seconds(15) : HithinkFinance.pollInterval(at: .now)
            do {
                let update = try await load(instrument)
                guard !Task.isCancelled else { return }
                if let previous = trade, update.trade.id < previous.id {
                    try await wait(delay)
                    continue
                }
                let changed = trade != update.trade
                trade = update.trade
                stockSnapshot = update
                stockError = nil
                ibkrError = nil
                connection = .marketSnapshot
                retry = 30
                let age = Date.now.timeIntervalSince(update.trade.time)
                if changed, (!usesIBKR || update.ibkrStatus == .live), (-5...90).contains(age) {
                    onTrade?(update.trade)
                }
            } catch {
                guard !Task.isCancelled else { return }
                if usesIBKR {
                    ibkrError = error as? IBKRMarketError ?? .unavailable
                } else {
                    let problem = error as? HithinkFinanceError ?? .unavailable
                    stockError = problem
                    if problem.needsKey {
                        connection = .stockUnavailable
                        return
                    }
                }
                connection = .stockUnavailable
                retry = min(retry * 2, 300)
                delay = max(delay, .seconds(retry))
            }
            do { try await wait(delay) } catch { return }
        }
    }
    #endif

    private func receive(_ newTrade: Trade, onTrade: (@MainActor (Trade) -> Void)?) {
        if let last = pendingTrade ?? trade, newTrade.id <= last.id {
            if newTrade.id == last.id { connection = .live }
            return
        }
        onTrade?(newTrade)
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
