import Foundation
import Observation
import UserNotifications

enum PriceAlertDirection: String, CaseIterable, Codable {
    case automatic, above, below

    var title: String {
        switch self {
        case .automatic: "自动"
        case .above: "涨至"
        case .below: "跌至"
        }
    }

    static func toward(_ target: Decimal, from price: Decimal) -> Self {
        target >= price ? .above : .below
    }
}

struct PriceAlert: Codable, Identifiable {
    var id = UUID()
    let instrument: MarketInstrument
    let target: Decimal
    var direction: PriceAlertDirection
    var createdAt = Date.now
    var triggeredAt: Date? // Used to discard completed alerts saved by older versions.

    // Keep the precision entered by the user even when it exceeds the exchange tick size.
    var targetText: String { target.formatted(.number.precision(.fractionLength(0...38))) }

    static func parseTarget(_ input: String, locale: Locale = .current) -> Decimal? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let normalized = input.replacingOccurrences(of: separator, with: ".")
        guard normalized.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              normalized.filter(\.isNumber).count <= 38,
              let target = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              target > 0, !target.isNaN else { return nil }
        return target
    }
}

@MainActor @Observable
final class PriceAlerts {
    static let shared = PriceAlerts(notify: PriceAlertNotifications.send)

    private(set) var rules: [PriceAlert]
    private(set) var monitoring = false
    private let defaults: UserDefaults
    private let notify: @MainActor (PriceAlert, Decimal) -> Void
    private static let key = "PriceIsland.priceAlerts"
    @ObservationIgnored private var streams: [String: Task<Void, Never>] = [:]

    init(defaults: UserDefaults = .standard, notify: @escaping @MainActor (PriceAlert, Decimal) -> Void) {
        self.defaults = defaults
        self.notify = notify
        let saved = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([PriceAlert].self, from: $0) } ?? []
        rules = saved.filter { $0.triggeredAt == nil }
        if rules.count != saved.count { save() }
    }

    var armedInstruments: [MarketInstrument] {
        var seen = Set<String>()
        return rules.compactMap { rule in
            guard seen.insert(rule.instrument.id).inserted else { return nil }
            return rule.instrument
        }
    }

    func add(for instrument: MarketInstrument, target: Decimal, direction: PriceAlertDirection,
             reference: Decimal?) {
        guard target > 0, !target.isNaN else { return }
        let resolved = direction == .automatic
            ? reference.map { PriceAlertDirection.toward(target, from: $0) } ?? .automatic
            : direction
        rules.insert(PriceAlert(instrument: instrument, target: target, direction: resolved), at: 0)
        save()
        updateStreams()
    }

    func remove(_ id: UUID) {
        rules.removeAll { $0.id == id }
        save()
        updateStreams()
    }

    func setMonitoring(_ enabled: Bool) {
        monitoring = enabled
        updateStreams()
    }

    func observe(_ price: Decimal, for instrument: MarketInstrument, tradedAt: Date? = nil) {
        guard price > 0, !price.isNaN else { return }
        var updated = rules
        var triggered: [PriceAlert] = []
        var changed = false
        for index in updated.indices {
            guard updated[index].instrument.id == instrument.id else { continue }
            if let tradedAt, tradedAt < updated[index].createdAt { continue }
            let target = updated[index].target
            if updated[index].direction == .automatic {
                updated[index].direction = .toward(target, from: price)
                changed = true
            }
            let reached = updated[index].direction == .above ? price >= target : price <= target
            if reached {
                triggered.append(updated[index])
                changed = true
            }
        }
        guard changed else { return }
        let completed = Set(triggered.map(\.id))
        rules = updated.filter { !completed.contains($0.id) }
        save()
        for alert in triggered { notify(alert, price) }
        updateStreams()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(rules), forKey: Self.key)
    }

    private func updateStreams() {
        let instruments = monitoring ? armedInstruments : []
        let wanted = Set(instruments.map(\.id))
        for id in Array(streams.keys) where !wanted.contains(id) {
            streams.removeValue(forKey: id)?.cancel()
        }
        for instrument in instruments where streams[instrument.id] == nil {
            streams[instrument.id] = Task { [weak self] in
                let feed = QuoteFeed(instrument: instrument)
                await feed.follow(onTrade: { [weak self] trade in
                    guard let self, monitoring, !Task.isCancelled else { return }
                    observe(trade.price, for: instrument, tradedAt: trade.time)
                })
            }
        }
    }
}

@MainActor
final class PriceAlertNotifications: NSObject, UNUserNotificationCenterDelegate {
    private static let delegate = PriceAlertNotifications()

    static func register() {
        UNUserNotificationCenter.current().delegate = delegate
    }

    static func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    static func send(_ alert: PriceAlert, _ price: Decimal) {
        #if os(macOS)
        MacPriceAlertTimer.startIfEnabled()
        #elseif canImport(AlarmKit)
        if #available(iOS 26.0, *) { MobilePriceAlertAlarm.ringIfEnabled(for: alert.instrument.symbol) }
        #endif
        let content = UNMutableNotificationContent()
        content.title = "\(alert.instrument.symbol) 价格提醒"
        content.body = "\(alert.instrument.subtitle) · \(alert.direction.title) \(alert.targetText) \(alert.instrument.quote)，当前成交价 \(alert.instrument.format(price)) \(alert.instrument.quote)"
        content.sound = .default
        let request = UNNotificationRequest(identifier: alert.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { NSLog("Price alert notification failed: %@", error.localizedDescription) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
