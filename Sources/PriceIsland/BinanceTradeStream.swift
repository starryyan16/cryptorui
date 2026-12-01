import Foundation

struct Trade: Equatable, Sendable {
    let id: Int64
    let price: Decimal
    let time: Date

    func priceText(locale: Locale = .current) -> String {
        price.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }
}

enum BinanceTradeStream {
    private struct Event: Decodable {
        let e: String?
        let s: String?
        let a: Int64?
        let p: String?
        let T: Int64?
    }

    static func decode(_ data: Data, for instrument: MarketInstrument = .initial) -> Trade? {
        guard let event = try? JSONDecoder().decode(Event.self, from: data),
              event.e == "aggTrade", event.s == instrument.symbol else { return nil }
        return trade(from: event)
    }

    private static func trade(from event: Event) -> Trade? {
        guard let id = event.a, id >= 0, let time = event.T, time > 0,
              let rawPrice = event.p,
              rawPrice.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              let price = Decimal(string: rawPrice, locale: Locale(identifier: "en_US_POSIX")),
              price > 0, !price.isNaN else { return nil }

        return Trade(id: id, price: price, time: Date(timeIntervalSince1970: Double(time) / 1_000))
    }

    static func snapshot(for instrument: MarketInstrument) async throws -> Trade {
        let data = try await BinancePublicData.load(instrument.market.url("aggTrades", symbol: instrument.symbol, limit: 1))
        guard let event = try JSONDecoder().decode([Event].self, from: data).last,
              let trade = trade(from: event) else { throw URLError(.cannotParseResponse) }
        return trade
    }

    @MainActor
    static func connect(to instrument: MarketInstrument = .initial,
                        receive: @escaping @MainActor (Trade) -> Void) async throws {
        guard let url = instrument.stream else { throw URLError(.unsupportedURL) }
        let socket = URLSession.shared.webSocketTask(with: url)
        let clock = ContinuousClock()
        var lastTrade = clock.now
        socket.maximumMessageSize = 8_192
        socket.resume()

        let watchdog = Task { @MainActor in
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                if lastTrade.duration(to: clock.now) >= .seconds(45) {
                    socket.cancel(with: .goingAway, reason: nil)
                    return
                }
            }
        }
        defer {
            watchdog.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }

        try await withTaskCancellationHandler {
            while !Task.isCancelled {
                let data: Data
                switch try await socket.receive() {
                case .string(let message): data = Data(message.utf8)
                case .data(let message): data = message
                @unknown default: continue
                }

                if let trade = decode(data, for: instrument) {
                    lastTrade = clock.now
                    receive(trade)
                }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}
