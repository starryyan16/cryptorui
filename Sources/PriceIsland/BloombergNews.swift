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
        let request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url?.scheme == feed.scheme, response.url?.host == feed.host else {
            throw URLError(.badServerResponse)
        }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> [BloombergHeadline] {
        let parser = XMLParser(data: data)
        let delegate = RSSReader()
        parser.delegate = delegate
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), delegate.hasChannel else { throw URLError(.cannotParseResponse) }

        var seen = Set<URL>()
        let newestFirst = delegate.headlines.sorted { $0.publishedAt > $1.publishedAt }
        return Array(newestFirst.filter { seen.insert($0.url).inserted }.prefix(3))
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
