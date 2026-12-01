import Foundation

struct BloombergHeadline: Identifiable, Equatable, Sendable {
    let title: String
    let url: URL
    let publishedAt: Date
    var id: URL { url }
}

enum BloombergNews {
    static let page = URL(string: "https://www.bloomberg.com/crypto")!
    private static let feed = URL(string: "https://www.bloomberg.com/feeds/crypto/news.rss")!

    static func fetch() async throws -> [BloombergHeadline] {
        try await fetch(feed, limit: 3)
    }

    static func related(to instrument: MarketInstrument) async throws -> [BloombergHeadline] {
        async let crypto = try? fetch(feed, limit: 50)
        async let markets = try? fetch(URL(string: "https://www.bloomberg.com/feeds/markets/news.rss")!, limit: 50)
        let (cryptoItems, marketItems) = await (crypto, markets)
        guard cryptoItems != nil || marketItems != nil else { throw URLError(.cannotLoadFromNetwork) }
        return matching((cryptoItems ?? []) + (marketItems ?? []), instrument: instrument)
    }

    static func searchURL(for instrument: MarketInstrument) -> URL {
        var url = URLComponents(string: "https://www.bloomberg.com/search")!
        url.queryItems = [URLQueryItem(name: "query", value: names(for: instrument).first ?? instrument.base)]
        return url.url!
    }

    static func matching(_ headlines: [BloombergHeadline], instrument: MarketInstrument,
                         now: Date = .now) -> [BloombergHeadline] {
        let asset = instrument.base
        let names = names(for: instrument).map { words($0.lowercased()) }
        let recent = headlines.filter { headline in
            guard headline.publishedAt >= now.addingTimeInterval(-7 * 86_400) else { return false }
            let tokens = words(headline.title)
            if tokens.contains(asset) || tokens.contains(instrument.symbol) { return true }
            let lowercase = tokens.map { $0.lowercased() }
            return names.contains { name in
                lowercase.indices.contains { index in
                    let suffix = lowercase[index...]
                    if asset == "BTC", suffix.starts(with: ["bitcoin", "cash"]) { return false }
                    return suffix.starts(with: name)
                }
            }
        }
        return newestUnique(recent, limit: 3)
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func names(for instrument: MarketInstrument) -> [String] {
        switch instrument.base {
        case "BTC": ["Bitcoin"]
        case "ETH": ["Ethereum", "Ether"]
        case "SOL": ["Solana"]
        case "XRP": ["XRP"]
        case "DOGE": ["Dogecoin"]
        case "BNB": ["BNB"]
        case "ADA": ["Cardano"]
        case "AVAX": ["Avalanche token"]
        case "TRX": ["Tron"]
        case "DOT": ["Polkadot"]
        case "LINK": ["Chainlink"]
        case "LTC": ["Litecoin"]
        case "BCH": ["Bitcoin Cash"]
        case "SHIB", "1000SHIB": ["Shiba Inu"]
        case "PEPE", "1000PEPE": ["Pepe token"]
        case "SUI": ["Sui token"]
        case "XMR": ["Monero"]
        case "TON": ["Toncoin"]
        default: []
        }
    }

    private static func fetch(_ feed: URL, limit: Int) async throws -> [BloombergHeadline] {
        let request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url?.scheme == feed.scheme, response.url?.host == feed.host else {
            throw URLError(.badServerResponse)
        }
        return try decode(data, limit: limit)
    }

    static func decode(_ data: Data, limit: Int = 3) throws -> [BloombergHeadline] {
        let parser = XMLParser(data: data)
        let delegate = RSSReader()
        parser.delegate = delegate
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), delegate.hasChannel else { throw URLError(.cannotParseResponse) }

        return newestUnique(delegate.headlines, limit: limit)
    }

    private static func newestUnique(_ headlines: [BloombergHeadline], limit: Int) -> [BloombergHeadline] {
        var seen = Set<URL>()
        let newestFirst = headlines.sorted { $0.publishedAt > $1.publishedAt }
        return Array(newestFirst.filter { seen.insert($0.url).inserted }.prefix(limit))
    }

    private final class RSSReader: NSObject, XMLParserDelegate {
        private(set) var hasChannel = false
        private(set) var headlines: [BloombergHeadline] = []
        private var path: [String] = []
        private var entry: [String: String] = [:]
        private var text = ""
        private let dateFormatter = DateFormatter()
        private let channelPath = ["rss", "channel"]
        private let itemPath = ["rss", "channel", "item"]

        override init() {
            super.init()
            dateFormatter.locale = Locale(identifier: "en_US_POSIX")
            dateFormatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            path.append(elementName)
            if path == channelPath { hasChannel = true }
            if path == itemPath { entry.removeAll() }
            if isItemField { text = "" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if isItemField { text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            if isItemField { text += String(decoding: data, as: UTF8.self) }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            if isItemField { entry[elementName] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            if path == itemPath, let title = entry["title"], !title.isEmpty,
               let link = entry["link"], let url = Self.articleURL(link),
               let time = entry["pubDate"], let date = dateFormatter.date(from: time) {
                headlines.append(BloombergHeadline(title: title, url: url, publishedAt: date))
            }
            path.removeLast()
        }

        private var isItemField: Bool {
            path.count == 4 && path.starts(with: itemPath)
                && ["title", "link", "pubDate"].contains(path[3])
        }

        private static func articleURL(_ link: String) -> URL? {
            guard var parts = URLComponents(string: link), parts.scheme == "https",
                  parts.host == "www.bloomberg.com" || parts.host == "bloomberg.com",
                  parts.user == nil, parts.password == nil, parts.port == nil,
                  !parts.path.isEmpty else { return nil }
            parts.host = "www.bloomberg.com"
            parts.query = nil
            parts.fragment = nil
            return parts.url
        }
    }
}
