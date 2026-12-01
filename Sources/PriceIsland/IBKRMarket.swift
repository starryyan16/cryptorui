import Foundation

enum IBKRQuoteStatus: String, Decodable, Sendable {
    case live, frozen, delayed, delayedFrozen

    var label: String {
        switch self {
        case .live: "实时"
        case .frozen: "收盘快照"
        case .delayed: "延迟行情"
        case .delayedFrozen: "延迟收盘快照"
        }
    }
}

enum IBKRMarketError: String, Error {
    case missingSDK, gateway, permission, noQuote, unavailable, pairing, relay

    var text: String {
        switch self {
        case .missingSDK: "需要安装 IBKR 官方 Python API"
        case .gateway: "未连上 IBKR。请登录 TWS 或 IB Gateway，并核对 API 端口。"
        case .permission: "IBKR 尚未授权此行情或历史数据"
        case .noQuote: "IBKR 暂无有效成交行情"
        case .unavailable: "暂时无法加载 IBKR 数据"
        case .pairing: "请输入 Mac 当前的 IBKR 行情共享码"
        case .relay: "无法连接 Mac。检查本地网络权限、Wi-Fi 和 Mac 行情共享状态。"
        }
    }
}

enum IBKRMarket {
    static let portKey = "PriceIsland.ibkr.port"
    static let defaultPort = 7497
    static let setupPage = URL(string: "https://www.interactivebrokers.com/campus/trading-lessons/installing-configuring-tws-for-the-api/")!
    static let sdkPage = URL(string: "https://www.interactivebrokers.com/docs/tws-api/doc/install-the-tws-api-on-mac-os-linux")!
    static let marketDataAPISetupPage = URL(string: "https://www.interactivebrokers.com/support/faq/content/market-data-api-acknowledgement-794571755")!
    static let marketDataPricingPage = URL(string: "https://www.interactivebrokers.com/en/pricing/market-data-pricing.php")!
    static let newYork = TimeZone(identifier: "America/New_York")!

    struct Listing: Decodable {
        let id: Int64
        let symbol: String
        let name: String
        let exchange: String

        var instrument: MarketInstrument? {
            guard id > 0, !symbol.isEmpty, !exchange.isEmpty else { return nil }
            return MarketInstrument(market: .usStocks, symbol: symbol, base: name, quote: "USD",
                                    perpetual: false, delivery: nil, precision: 4,
                                    brokerContractID: id, listingExchange: exchange)
        }
    }

    struct Quote: Decodable {
        let last: Decimal
        let time: Int64?
        let status: IBKRQuoteStatus?
        let open: Decimal?
        let high: Decimal?
        let low: Decimal?
        let close: Decimal?

        func snapshot(now: Date = .now) throws -> StockSnapshot {
            guard last > 0, !last.isNaN else { throw IBKRMarketError.noQuote }
            let timestamp = time.flatMap { (1...Int64(now.timeIntervalSince1970 + 30)).contains($0) ? $0 : nil }
            let date = timestamp.map { Date(timeIntervalSince1970: Double($0)) } ?? .distantPast
            let change = close.flatMap { $0 > 0 ? last - $0 : nil }
            return StockSnapshot(trade: Trade(id: timestamp ?? 0, price: last, time: date),
                                 change: change, changePercent: change.flatMap { delta in close.map { delta / $0 } },
                                 open: open, high: high, low: low, previousClose: close, ibkrStatus: status)
        }
    }

    struct DailyBar: Decodable {
        let day: String
        let open: Decimal
        let high: Decimal
        let low: Decimal
        let close: Decimal
    }

    struct Reply<Value: Decodable>: Decodable {
        let data: Value?
        let error: String?
    }

    static func instruments(matching query: String, port: Int = configuredPort) async throws -> [MarketInstrument] {
        let listings: [Listing] = try await load("search", argument: query, port: port)
        var seen: Set<String> = []
        return listings.compactMap(\.instrument).filter { seen.insert($0.id).inserted }
    }

    static func snapshot(for instrument: MarketInstrument) async throws -> StockSnapshot {
        let quote: Quote = try await load("quote", argument: contract(for: instrument), port: configuredPort)
        return try quote.snapshot()
    }

    static func candles(for instrument: MarketInstrument) async throws -> [MarketCandle] {
        let rows: [DailyBar] = try await load("candles", argument: contract(for: instrument), port: configuredPort)
        return dailyCandles(rows)
    }

    static func dailyCandles(_ rows: [DailyBar]) -> [MarketCandle] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = newYork
        formatter.dateFormat = "yyyyMMdd"
        formatter.isLenient = false
        var bars: [Date: MarketCandle] = [:]
        for row in rows {
            guard row.day.count == 8, let date = formatter.date(from: row.day),
                  row.low > 0, row.low <= min(row.open, row.close), row.high >= max(row.open, row.close) else { continue }
            bars[date] = MarketCandle(openTime: date, open: row.open, high: row.high, low: row.low, close: row.close)
        }
        return Array(bars.values.sorted { $0.openTime < $1.openTime }.suffix(36))
    }

    static var configuredPort: Int {
        UserDefaults.standard.object(forKey: portKey) as? Int ?? defaultPort
    }

    private static func contract(for instrument: MarketInstrument) throws -> String {
        guard instrument.market == .usStocks, let id = instrument.brokerContractID, id > 0 else {
            throw IBKRMarketError.unavailable
        }
        return String(id)
    }

    #if os(macOS)
    static var pythonExecutable: URL {
        let environment = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/cryptorui/IBKR/bin/python3")
        return FileManager.default.isExecutableFile(atPath: environment.path)
            ? environment : URL(fileURLWithPath: "/usr/bin/python3")
    }
    #endif

    private static func load<Value: Decodable & Sendable>(
        _ operation: String, argument: String, port: Int
    ) async throws -> Value {
        #if os(macOS)
        guard (1...65_535).contains(port),
              let bridge = Bundle.main.url(forResource: "ibkr_market", withExtension: "py") else {
            throw IBKRMarketError.unavailable
        }
        let data = try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = pythonExecutable
            process.arguments = ["-E", bridge.path, String(port), operation, argument]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { throw IBKRMarketError.missingSDK }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw IBKRMarketError.unavailable }
            return data
        }.value
        #else
        guard let pairing = IBKRRelayPairing.saved() else { throw IBKRMarketError.pairing }
        let data = try await pairing.load(operation: operation, argument: argument)
        #endif
        try Task.checkCancellation()
        let reply = try JSONDecoder().decode(Reply<Value>.self, from: data)
        guard let result = reply.data else {
            throw reply.error.flatMap(IBKRMarketError.init(rawValue:)) ?? .unavailable
        }
        return result
    }
}

extension IBKRMarket.Listing: Sendable {}
extension IBKRMarket.Quote: Sendable {}
extension IBKRMarket.DailyBar: Sendable {}
