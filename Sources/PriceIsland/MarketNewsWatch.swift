import Foundation
import Observation

struct MarketMoveDetector {
    private var bars: [MarketCandle] = []
    private var lastDirection: FloatingPointSign?

    mutating func replaceHistory(_ bars: [MarketCandle]) {
        self.bars = bars
    }

    mutating func observe(_ trade: Trade) -> Decimal? {
        let cutoff = trade.time.addingTimeInterval(-3_600)
        guard let bar = bars.last(where: { $0.openTime.addingTimeInterval(60) <= cutoff }),
              cutoff.timeIntervalSince(bar.openTime) < 120 else { return nil }
        let change = (trade.price - bar.close) / bar.close
        if abs(change) <= Decimal(25) / 1_000 { lastDirection = nil }
        guard abs(change) > Decimal(3) / 100, lastDirection != change.sign else { return nil }
        lastDirection = change.sign
        return change
    }
}

struct MarketNewsIncident: Identifiable {
    enum News {
        case loading, results([BloombergHeadline]), unavailable
    }

    enum Analysis {
        case waiting, loading, result(NewsAssessment), failed(OpenAINewsError)
    }

    let id = UUID()
    let instrument: MarketInstrument
    let price: Decimal
    let change: Decimal
    let time: Date
    var news = News.loading
    var analysis = Analysis.waiting
}

@MainActor @Observable
final class MarketNewsWatch {
    private struct CachedAnalysis: Codable {
        let key: String
        let assessment: NewsAssessment
    }

    private(set) var following: [MarketInstrument]
    private(set) var incidents: [MarketNewsIncident] = []
    private(set) var active = false

    private let defaults: UserDefaults
    private let lookup: (MarketInstrument) async throws -> [BloombergHeadline]
    private let history: (MarketInstrument) async throws -> [MarketCandle]
    private let stream: @MainActor (QuoteFeed, @escaping @MainActor (Trade) -> Void) async -> Void
    private let analyze: (MarketInstrument, [BloombergHeadline]) async throws -> NewsAssessment
    private static let key = "PriceIsland.newsWatchlist"
    private static let cacheKey = "PriceIsland.newsAnalysis"
    private var analysisCache: [CachedAnalysis]
    @ObservationIgnored private var streams: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var requests: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var analysisTasks: [String: Task<Void, Never>] = [:]

    init(defaults: UserDefaults = .standard,
         lookup: @escaping (MarketInstrument) async throws -> [BloombergHeadline] = BloombergNews.related,
         history: @escaping (MarketInstrument) async throws -> [MarketCandle] = {
             try await MarketCandle.fetch(for: $0, interval: "1m", limit: 63)
         },
         stream: @escaping @MainActor (QuoteFeed, @escaping @MainActor (Trade) -> Void) async -> Void = {
             await $0.follow(onTrade: $1)
         }, analyze: @escaping (MarketInstrument, [BloombergHeadline]) async throws -> NewsAssessment =
            OpenAINewsAnalysis.assess) {
        self.defaults = defaults
        self.lookup = lookup
        self.history = history
        self.stream = stream
        self.analyze = analyze
        analysisCache = defaults.data(forKey: Self.cacheKey)
            .flatMap { try? JSONDecoder().decode([CachedAnalysis].self, from: $0) } ?? []
        following = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([MarketInstrument].self, from: $0) } ?? []
    }

    func follows(_ instrument: MarketInstrument) -> Bool {
        following.contains { $0.id == instrument.id }
    }

    func toggle(_ instrument: MarketInstrument) {
        if follows(instrument) {
            following.removeAll { $0.id == instrument.id }
            incidents.removeAll { $0.instrument.id == instrument.id }
        } else {
            following.append(instrument)
        }
        defaults.set(try? JSONEncoder().encode(following), forKey: Self.key)
        updateStreams()
    }

    func setActive(_ enabled: Bool) {
        active = enabled
        updateStreams()
        guard enabled else { return }
        for incident in incidents {
            if case .loading = incident.news, requests[incident.instrument.id] == nil {
                lookupNews(for: incident)
            }
            switch incident.analysis {
            case .waiting, .loading: analyzeNews(incident.id)
            case .result, .failed: break
            }
        }
    }

    func analysisCredentialsChanged(configured: Bool) {
        for task in analysisTasks.values { task.cancel() }
        analysisTasks.removeAll()
        for index in incidents.indices {
            switch incidents[index].analysis {
            case .result: continue
            default: incidents[index].analysis = .waiting
            }
            if configured { analyzeNews(incidents[index].id) }
        }
    }

    private func updateStreams() {
        let wanted = Set(active ? following.map(\.id) : [])
        for id in Array(streams.keys) where !wanted.contains(id) {
            streams.removeValue(forKey: id)?.cancel()
            requests.removeValue(forKey: id)?.cancel()
            analysisTasks.removeValue(forKey: id)?.cancel()
        }
        for instrument in following where wanted.contains(instrument.id) && streams[instrument.id] == nil {
            streams[instrument.id] = Task { [weak self] in
                await self?.follow(instrument)
            }
        }
    }

    private func follow(_ instrument: MarketInstrument) async {
        let state = MarketMoveStream()
        let feed = QuoteFeed(instrument: instrument)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.followHistory(for: instrument, state: state) }
            await stream(feed) { trade in
                state.latest = (trade, .now)
                if let change = state.detector.observe(trade) {
                    self.publish(instrument, trade: trade, change: change)
                }
            }
            group.cancelAll()
        }
    }

    private func followHistory(for instrument: MarketInstrument, state: MarketMoveStream) async {
        while !Task.isCancelled {
            if let bars = try? await history(instrument),
               !Task.isCancelled {
                state.detector.replaceHistory(bars)
                if let last = state.latest, last.received.duration(to: .now) < .seconds(5),
                   let change = state.detector.observe(last.trade) {
                    publish(instrument, trade: last.trade, change: change)
                }
            }
            do { try await Task.sleep(for: .seconds(50)) } catch { return }
        }
    }

    private func publish(_ instrument: MarketInstrument, trade: Trade, change: Decimal) {
        guard active, follows(instrument), !Task.isCancelled else { return }
        let incident = MarketNewsIncident(instrument: instrument, price: trade.price, change: change, time: trade.time)
        analysisTasks.removeValue(forKey: instrument.id)?.cancel()
        incidents.removeAll { $0.instrument.id == instrument.id }
        incidents.insert(incident, at: 0)
        lookupNews(for: incident)
    }

    private func lookupNews(for incident: MarketNewsIncident) {
        let instrument = incident.instrument
        requests[instrument.id]?.cancel()
        requests[instrument.id] = Task { [weak self, lookup] in
            let result = try? await lookup(instrument)
            guard let self, !Task.isCancelled,
                  let index = incidents.firstIndex(where: { $0.id == incident.id }) else { return }
            incidents[index].news = result.map(MarketNewsIncident.News.results) ?? .unavailable
            requests.removeValue(forKey: instrument.id)
            analyzeNews(incident.id)
        }
    }

    func analyzeNews(_ id: UUID) {
        guard let index = incidents.firstIndex(where: { $0.id == id }),
              case .results(let headlines) = incidents[index].news, !headlines.isEmpty else { return }
        let instrument = incidents[index].instrument
        guard active, analysisTasks[instrument.id] == nil else { return }
        if case .result = incidents[index].analysis { return }

        let key = OpenAINewsAnalysis.cacheKey(instrument: instrument, headlines: headlines)
        if let cached = analysisCache.first(where: { $0.key == key }) {
            incidents[index].analysis = .result(cached.assessment)
            return
        }

        incidents[index].analysis = .loading
        analysisTasks[instrument.id] = Task { [weak self, analyze] in
            let result: MarketNewsIncident.Analysis
            do {
                result = .result(try await analyze(instrument, headlines))
            } catch {
                result = .failed(error as? OpenAINewsError ?? .badResponse)
            }
            guard let self, !Task.isCancelled,
                  let index = incidents.firstIndex(where: { $0.id == id }) else { return }
            analysisTasks.removeValue(forKey: instrument.id)
            incidents[index].analysis = result
            if case .result(let assessment) = result {
                analysisCache.removeAll { $0.key == key }
                analysisCache.insert(CachedAnalysis(key: key, assessment: assessment), at: 0)
                if analysisCache.count > 32 { analysisCache.removeLast(analysisCache.count - 32) }
                defaults.set(try? JSONEncoder().encode(analysisCache), forKey: Self.cacheKey)
            }
        }
    }
}

@MainActor
private final class MarketMoveStream {
    var detector = MarketMoveDetector()
    var latest: (trade: Trade, received: ContinuousClock.Instant)?
}
