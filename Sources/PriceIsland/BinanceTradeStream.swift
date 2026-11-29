import Foundation

struct Trade: Equatable {
    let id: Int64
    let price: Decimal
    let time: Date

    func priceText(locale: Locale = .current) -> String {
        price.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }
}

enum BinanceTradeStream {
    static let url = URL(string: "wss://fstream.binance.com/market/ws/btcusdt@aggTrade")!

    private struct Event: Decodable {
        let e: String
        let s: String?
        let a: Int64?
        let p: String?
        let T: Int64?
    }

    static func decode(_ data: Data) -> Trade? {
        guard let event = try? JSONDecoder().decode(Event.self, from: data),
              event.e == "aggTrade", event.s == "BTCUSDT",
              let id = event.a, id >= 0, let time = event.T, time > 0,
              let rawPrice = event.p,
              rawPrice.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              let price = Decimal(string: rawPrice, locale: Locale(identifier: "en_US_POSIX")),
              price > 0, !price.isNaN else { return nil }

        return Trade(id: id, price: price, time: Date(timeIntervalSince1970: Double(time) / 1_000))
    }

    @MainActor
    static func connect(receive: @escaping @MainActor (Trade) -> Void) async throws {
        let socket = URLSession.shared.webSocketTask(with: url)
        let clock = ContinuousClock()
        var lastTrade = clock.now
        socket.maximumMessageSize = 8_192
        socket.resume()

        let watchdog = Task { @MainActor in
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                if lastTrade.duration(to: clock.now) >= .seconds(12) {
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

                if let trade = decode(data) {
                    lastTrade = clock.now
                    receive(trade)
                }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}
