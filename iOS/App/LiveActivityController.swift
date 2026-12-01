import ActivityKit
@preconcurrency import BackgroundTasks
import UIKit
import Foundation
import Observation

@MainActor
@Observable
final class LiveActivityController {
    private typealias QuoteActivity = Activity<IslandAttributes>

    private(set) var isOn = false
    private(set) var pausedQuote: PerpetualQuote?
    private(set) var isReplacing = false
    private(set) var instrument = MarketInstrument.saved()
    private var generation = 0
    private(set) var usesBroadcast = false
    private(set) var lastQuote = PerpetualQuote.connecting
    private(set) var message: String?
    private(set) var refreshNotice: String?
    private var activityID: String?
    private var exchangeClock: ExchangeClockSample?
    @ObservationIgnored private var lastClockRetry: ContinuousClock.Instant?
    @ObservationIgnored private var attempts = OpeningQuoteAttempts()
    @ObservationIgnored private var openingFetch: Task<Void, Never>?
    @ObservationIgnored private var openingLease = UIBackgroundTaskIdentifier.invalid

    private let channel: String? = {
        let value = Bundle.main.object(forInfoDictionaryKey: "PriceIslandBroadcastChannel") as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }()

    func reconcileOnOpen() async {
        guard !isReplacing else { return }
        let activities = QuoteActivity.activities
        let candidates = activities.filter { $0.activityState == .active || $0.activityState == .stale }
        let keepID = ActivitySession.restoredID(in: candidates.map(\.id))
        if let activity = candidates.first(where: { $0.id == keepID }) {
            restore(activity)
            isOn = true
            retryPlaceholderOnOpen(activity)
            scheduleLocalRefresh()
        } else if activityID != nil {
            clearSession()
        }
        // Older versions could leave live, paused or broadcast activities behind.
        await Self.endActivities(ids: activities.map(\.id).filter { $0 != keepID })
    }

    func open() {
        guard !isOn else { return }
        isOn = true
        message = nil
        lastQuote = .connecting
        let existing = QuoteActivity.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if let id = ActivitySession.restoredID(in: existing.map(\.id)),
           let restored = existing.first(where: { $0.id == id }) {
            restore(restored)
            retryPlaceholderOnOpen(restored)
            scheduleLocalRefresh()
            return
        }
        request(.connecting, paused: false)
    }

    private func restore(_ activity: QuoteActivity) {
        activityID = activity.id
        instrument = activity.attributes.marketInstrument
        usesBroadcast = activity.attributes.usesBroadcast
        lastQuote = activity.content.state
        if let sample = lastQuote.exchangeClock, sample.isUsable() { exchangeClock = sample }
        pausedQuote = activity.attributes.isPaused ? lastQuote : nil
    }

    private func retryPlaceholderOnOpen(_ activity: QuoteActivity) {
        guard !activity.attributes.isPaused,
              activity.content.state.date == nil || exchangeClock?.isUsable() != true else { return }
        fetchOpeningQuote(id: activity.id, source: "restore")
    }

    func align(_ quote: PerpetualQuote) -> PerpetualQuote {
        guard quote.exchangeClock == nil, let exchangeClock, exchangeClock.isUsable() else { return quote }
        var aligned = quote
        aligned.exchangeClock = exchangeClock
        return aligned
    }

    func renewClockIfNeeded() {
        guard !instrument.market.isStock, isOn, pausedQuote == nil, let activityID, openingFetch == nil,
              exchangeClock?.isUsable() != true else { return }
        if let lastClockRetry, lastClockRetry.duration(to: .now) < .seconds(60) { return }
        fetchOpeningQuote(id: activityID, source: "clock")
    }

    func enterBackground() {
        attempts.enterBackground()
        scheduleLocalRefresh()
    }

    func select(_ selection: MarketInstrument) async {
        guard instrument != selection, !isReplacing else { return }
        let previousID = activityID
        let wasPaused = pausedQuote != nil
        isReplacing = isOn
        let revision = generation
        finishOpeningFetch()
        BackgroundQuoteRefresh.cancel()
        ActivitySession.store(nil)
        activityID = nil
        usesBroadcast = false
        exchangeClock = nil
        lastClockRetry = nil
        attempts = OpeningQuoteAttempts()
        lastQuote = .connecting
        pausedQuote = wasPaused ? .connecting : nil
        message = nil
        refreshNotice = nil
        instrument = selection
        selection.save()
        if let previousID { await Self.endActivities(ids: [previousID]) }
        guard generation == revision, isOn else { return }
        request(.connecting, paused: wasPaused)
        isReplacing = false
    }

    private func request(_ quote: PerpetualQuote, paused: Bool) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            message = "实时活动未获允许。可在此查看行情，或在系统设置中开启实时活动。"
            return
        }
        do {
            let subscription = !paused && instrument.isLegacyBroadcastMarket ? channel : nil
            let deadline = paused ? nil : quote.staleDate(usesBroadcast: subscription != nil)
            let activity = try QuoteActivity.request(
                attributes: IslandAttributes(usesBroadcast: subscription != nil, paused: paused ? true : nil,
                                             instrument: instrument),
                content: ActivityContent(state: quote, staleDate: deadline),
                pushType: subscription.map { PushType.channel($0) }
            )
            restore(activity)
            ActivitySession.store(activity.id)
            scheduleLocalRefresh()
            if !paused && !quote.isRecent() { fetchOpeningQuote(id: activity.id, source: "opening") }
        } catch {
            message = "无法显示系统实时活动。\(error.localizedDescription)"
        }
    }

    // Allow the first, bounded request to finish if the user immediately locks the phone.
    private func fetchOpeningQuote(id: String, source: String) {
        guard openingFetch == nil, source == "clock" || attempts.begin(id: id) else { return }
        lastClockRetry = .now
        QuoteRefreshDiagnostic("started").record(source: source)
        openingLease = UIApplication.shared.beginBackgroundTask(withName: "Opening market quote") { [weak self] in
            guard self?.activityID == id else { return }
            QuoteRefreshDiagnostic("expired").record(source: source)
            self?.finishOpeningFetch()
        }
        openingFetch = Task { [instrument] in
            defer { if activityID == id { finishOpeningFetch() } }
            do {
                let quote = try await MobileMarketQuote.latest(for: instrument, allowOlder: true)
                guard !Task.isCancelled, activityID == id, pausedQuote == nil else { return }
                await update(quote, source: source, allowOlder: true)
            } catch {
                guard !Task.isCancelled, activityID == id, pausedQuote == nil else { return }
                let diagnostic = QuoteRefreshDiagnostic(error: error)
                diagnostic.record(source: source)
                // A working socket may already have supplied the opening price.
                guard lastQuote.date == nil else { return }
                lastQuote.problem = (error as? IBKRMarketError)?.text ?? (error as? HithinkFinanceError)?.text ?? diagnostic.problemLabel
                await Self.updateActivity(id: id, with: lastQuote)
            }
        }
    }

    private func finishOpeningFetch() {
        openingFetch?.cancel()
        openingFetch = nil
        if openingLease != .invalid {
            UIApplication.shared.endBackgroundTask(openingLease)
            openingLease = .invalid
        }
    }

    func togglePause(_ displayed: PerpetualQuote) async {
        guard isOn, !isReplacing else { return }
        let freezing = pausedQuote == nil
        let snapshot = pausedQuote ?? displayed
        pausedQuote = freezing ? snapshot : nil
        lastQuote = snapshot
        message = nil
        refreshNotice = nil
        finishOpeningFetch()
        BackgroundQuoteRefresh.cancel()

        // An ActivityKit push subscription is immutable. A paused replacement is
        // always local so an APNs update cannot overwrite the frozen price.
        guard let previousID = activityID else {
            if !freezing { request(snapshot, paused: false) }
            return
        }
        isReplacing = true
        let revision = generation
        activityID = nil
        ActivitySession.store(nil)
        await Self.endActivities(ids: [previousID])
        guard revision == generation, isOn else { return } // Closed while awaiting dismissal.
        request(snapshot, paused: freezing)
        isReplacing = false
    }

    func scheduleLocalRefresh() {
        guard isOn, activityID != nil, pausedQuote == nil else { return }
        guard ActivitySession.permitsLocalRefresh(paused: false, broadcasts: usesBroadcast)
                || !PriceAlerts.shared.armedInstruments.isEmpty else { return }
        guard UIApplication.shared.backgroundRefreshStatus == .available else {
            refreshNotice = "后台 App 刷新当前不可用。可检查后台 App 刷新设置和低电量模式。"
            return
        }
        do {
            try BackgroundQuoteRefresh.schedule()
            refreshNotice = nil
        } catch {
            refreshNotice = "后台刷新暂时无法安排。\(error.localizedDescription)"
        }
    }

    func update(_ incoming: PerpetualQuote, source: String = "stream", allowOlder: Bool = false) async {
        guard isOn, pausedQuote == nil, !Task.isCancelled else { return }
        if let sample = incoming.exchangeClock, sample.isUsable() { exchangeClock = sample }
        let quote = align(incoming)
        let age = quote.deviceTradeDate.map { Date.now.timeIntervalSince($0) }
        guard quote.canDisplay(allowOlder: allowOlder) else {
            if lastQuote.date == nil, lastQuote.problem != "成交时间异常", let activityID {
                lastQuote.problem = "成交时间异常"
                QuoteRefreshDiagnostic("trade_time_out_of_range", ageSeconds: age).record(source: source)
                await Self.updateActivity(id: activityID, with: lastQuote)
            }
            return
        }
        if (quote.tradeTime ?? 0) >= (lastQuote.tradeTime ?? 0) { lastQuote = quote }
        guard let activityID else { return }
        let outcome = await Self.updateActivity(id: activityID, with: lastQuote)
        if !Task.isCancelled, self.activityID == activityID {
            QuoteRefreshDiagnostic(outcome, ageSeconds: age, clockOffsetSeconds: quote.exchangeClock?.offset).record(source: source)
        }
    }

    func streamDisconnected() async {
        guard isOn, pausedQuote == nil, lastQuote.date == nil, lastQuote.problem == nil, let activityID else { return }
        lastQuote.problem = "行情连接失败"
        QuoteRefreshDiagnostic("socket_reconnecting").record(source: "stream")
        await Self.updateActivity(id: activityID, with: lastQuote)
    }

    func close() async {
        let ids = QuoteActivity.activities.map(\.id) + [activityID].compactMap { $0 }
        clearSession()
        await Self.endActivities(ids: ids)
    }

    private func clearSession() {
        generation += 1
        isReplacing = false
        pausedQuote = nil
        ActivitySession.store(nil)
        finishOpeningFetch()
        BackgroundQuoteRefresh.cancel()
        refreshNotice = nil
        activityID = nil
        usesBroadcast = false
        lastQuote = .connecting
        message = nil
        isOn = false
    }

    @discardableResult
    fileprivate nonisolated static func updateActivity(id: String, with quote: PerpetualQuote) async -> String {
        // A newly returned activity can briefly be absent from the global activity list.
        for attempt in 0..<6 {
            guard ActivitySession.restoredID(in: [id]) == id, !Task.isCancelled else { return "cancelled" }
            if let activity = QuoteActivity.activities.first(where: { $0.id == id }) {
                guard !activity.attributes.isPaused else { return "paused" }
                let prior = activity.content.state
                guard quote.supersedes(prior) else { return "already_current" }
                let deadline = quote.staleDate(usesBroadcast: activity.attributes.usesBroadcast)
                await activity.update(ActivityContent(state: quote, staleDate: deadline))
                return "submitted"
            }
            if attempt < 5 { try? await Task.sleep(for: .milliseconds(250)) }
        }
        return "activity_not_listed"
    }

    private nonisolated static func endActivities(ids: [String]) async {
        for activity in QuoteActivity.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

@MainActor
final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PriceAlertNotifications.register()
        BackgroundQuoteRefresh.register()
        return true
    }
}

@MainActor
private enum BackgroundQuoteRefresh {
    private static var identifier: String { Bundle.main.bundleIdentifier! + ".quote-refresh" }
    private static var work: Task<Void, Never>?

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { handle(task) }
        }
    }

    static func schedule() throws {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        try BGTaskScheduler.shared.submit(request)
    }

    static func cancel() {
        work?.cancel()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }

    private static func activeActivity() -> Activity<IslandAttributes>? {
        let eligible = Activity<IslandAttributes>.activities.filter {
            !$0.attributes.isPaused && ($0.activityState == .active || $0.activityState == .stale)
        }
        let id = ActivitySession.restoredID(in: eligible.map(\.id))
        return eligible.first { $0.id == id }
    }

    private static func handle(_ task: BGTask) {
        guard let activity = activeActivity() else {
            task.setTaskCompleted(success: true)
            return
        }
        let id = activity.id
        let instrument = activity.attributes.marketInstrument
        let updatesActivity = ActivitySession.permitsLocalRefresh(paused: activity.attributes.isPaused,
                                                                  broadcasts: activity.attributes.usesBroadcast)
        // Each BGAppRefreshTaskRequest is one-shot. iOS chooses when the next one runs.
        if updatesActivity || !PriceAlerts.shared.armedInstruments.isEmpty { try? schedule() }
        let operation = Task { @MainActor in
            async let alertsChecked: Void = checkPriceAlerts(
                activityID: id, excluding: updatesActivity ? instrument.id : nil
            )
            guard updatesActivity else {
                await alertsChecked
                task.setTaskCompleted(success: !Task.isCancelled)
                return
            }
            let success: Bool
            do {
                success = try await ActivitySession.refresh(
                    id: id, currentID: { activeActivity()?.id },
                    allowOlder: true,
                    fetch: { try await MobileMarketQuote.latest(for: instrument, allowOlder: true) },
                    publish: { quote in
                        if MobileMarketQuote.canTriggerAlert(quote), let price = quote.decimalPrice {
                            PriceAlerts.shared.observe(price, for: instrument, tradedAt: quote.deviceTradeDate)
                        }
                        let outcome = await LiveActivityController.updateActivity(id: id, with: quote)
                        QuoteRefreshDiagnostic(outcome, ageSeconds: quote.deviceTradeDate.map { Date().timeIntervalSince($0) },
                                               clockOffsetSeconds: quote.exchangeClock?.offset).record(source: "background")
                    }
                )
            } catch {
                if !Task.isCancelled, activeActivity()?.id == id {
                    let diagnostic = QuoteRefreshDiagnostic(error: error)
                    diagnostic.record(source: "background")
                    var placeholder = PerpetualQuote.connecting
                    placeholder.problem = (error as? IBKRMarketError)?.text ?? (error as? HithinkFinanceError)?.text ?? diagnostic.problemLabel
                    await LiveActivityController.updateActivity(id: id, with: placeholder)
                }
                success = false
            }
            await alertsChecked
            task.setTaskCompleted(success: success && !Task.isCancelled)
        }
        work = operation
        task.expirationHandler = { operation.cancel() }
    }

    private static func checkPriceAlerts(activityID: String, excluding instrumentID: String?) async {
        let instruments = PriceAlerts.shared.armedInstruments.filter { $0.id != instrumentID }
        await withTaskGroup(of: (MarketInstrument, PerpetualQuote)?.self) { group in
            for instrument in instruments {
                _ = group.addTaskUnlessCancelled {
                    guard let quote = try? await MobileMarketQuote.latest(for: instrument) else { return nil }
                    return (instrument, quote)
                }
            }
            for await result in group {
                guard !Task.isCancelled, activeActivity()?.id == activityID else {
                    group.cancelAll()
                    return
                }
                if let (instrument, quote) = result, MobileMarketQuote.canTriggerAlert(quote), let price = quote.decimalPrice {
                    PriceAlerts.shared.observe(price, for: instrument, tradedAt: quote.deviceTradeDate)
                }
            }
        }
    }
}

enum MobileMarketQuote {
    static func latest(for instrument: MarketInstrument, allowOlder: Bool = false) async throws -> PerpetualQuote {
        guard instrument.market.isStock else {
            return try await PerpetualQuote.latestTrade(for: instrument, allowOlder: allowOlder)
        }
        let snapshot = try await (instrument.market == .aShares
            ? HithinkFinance.snapshot(for: instrument) : IBKRMarket.snapshot(for: instrument))
        return stock(snapshot)
    }

    static func stock(_ snapshot: StockSnapshot) -> PerpetualQuote {
        let trade = snapshot.trade
        let time = trade.time == .distantPast ? nil : Int64((trade.time.timeIntervalSince1970 * 1_000).rounded())
        return PerpetualQuote(price: trade.price.description, tradeTime: time,
                              stockStatus: snapshot.ibkrStatus?.label ?? "行情快照")
    }

    static func canTriggerAlert(_ quote: PerpetualQuote) -> Bool {
        guard let stockStatus = quote.stockStatus else { return quote.isRecent() }
        guard stockStatus == "行情快照" || stockStatus == IBKRQuoteStatus.live.label,
              let date = quote.deviceTradeDate else { return false }
        return (-5...90).contains(Date.now.timeIntervalSince(date))
    }
}
