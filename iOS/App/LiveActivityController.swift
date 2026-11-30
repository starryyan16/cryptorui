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
    private var generation = 0
    private(set) var usesBroadcast = false
    private(set) var lastQuote = PerpetualQuote.connecting
    private(set) var message: String?
    private(set) var refreshNotice: String?
    private var activityID: String?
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
            scheduleLocalRefresh()
            return
        }
        request(.connecting, paused: false)
    }

    private func restore(_ activity: QuoteActivity) {
        activityID = activity.id
        usesBroadcast = activity.attributes.usesBroadcast
        lastQuote = activity.content.state
        pausedQuote = activity.attributes.isPaused ? lastQuote : nil
    }

    private func request(_ quote: PerpetualQuote, paused: Bool) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            message = "实时活动未获允许。可在此查看行情，或在 iPhone 设置中开启实时活动。"
            return
        }
        do {
            let subscription = paused ? nil : channel
            let deadline = paused ? nil : quote.staleDate(usesBroadcast: subscription != nil)
            let activity = try QuoteActivity.request(
                attributes: IslandAttributes(usesBroadcast: subscription != nil, paused: paused ? true : nil),
                content: ActivityContent(state: quote, staleDate: deadline),
                pushType: subscription.map { PushType.channel($0) }
            )
            restore(activity)
            ActivitySession.store(activity.id)
            scheduleLocalRefresh()
            if !paused && !quote.isRecent() { fetchOpeningQuote(id: activity.id) }
        } catch {
            message = "无法显示系统实时活动。\(error.localizedDescription)"
        }
    }

    // Allow the first, bounded request to finish if the user immediately locks the phone.
    private func fetchOpeningQuote(id: String) {
        finishOpeningFetch()
        openingLease = UIApplication.shared.beginBackgroundTask(withName: "Opening BTCUSDT quote") { [weak self] in
            guard self?.activityID == id else { return }
            self?.finishOpeningFetch()
        }
        openingFetch = Task {
            defer { if activityID == id { finishOpeningFetch() } }
            _ = try? await ActivitySession.refresh(id: id, currentID: { self.activityID },
                fetch: { try await PerpetualQuote.latestFuturesTrade() },
                publish: { quote in await self.update(quote) })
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
        guard isOn, activityID != nil,
              ActivitySession.permitsLocalRefresh(paused: pausedQuote != nil, broadcasts: usesBroadcast) else { return }
        guard UIApplication.shared.backgroundRefreshStatus == .available else {
            refreshNotice = "后台 App 刷新当前不可用。可检查 iPhone 的后台 App 刷新设置和低电量模式。"
            return
        }
        do {
            try BackgroundQuoteRefresh.schedule()
            refreshNotice = nil
        } catch {
            refreshNotice = "后台刷新暂时无法安排。\(error.localizedDescription)"
        }
    }

    func update(_ quote: PerpetualQuote) async {
        guard isOn, pausedQuote == nil, quote.isRecent(),
              (quote.tradeTime ?? 0) > (lastQuote.tradeTime ?? 0) else { return }
        lastQuote = quote
        guard let activityID else { return }
        await Self.updateActivity(id: activityID, with: quote)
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

    fileprivate nonisolated static func updateActivity(id: String, with quote: PerpetualQuote) async {
        guard ActivitySession.restoredID(in: [id]) == id, !Task.isCancelled,
              let activity = QuoteActivity.activities.first(where: { $0.id == id }),
              !activity.attributes.isPaused, (quote.tradeTime ?? 0) > (activity.content.state.tradeTime ?? 0) else { return }
        let deadline = quote.staleDate(usesBroadcast: activity.attributes.usesBroadcast)
        await activity.update(ActivityContent(state: quote, staleDate: deadline))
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

    private static func localActivityID() -> String? {
        let eligible = Activity<IslandAttributes>.activities.filter {
            ActivitySession.permitsLocalRefresh(paused: $0.attributes.isPaused, broadcasts: $0.attributes.usesBroadcast)
                && ($0.activityState == .active || $0.activityState == .stale)
        }
        return ActivitySession.restoredID(in: eligible.map(\.id))
    }

    private static func handle(_ task: BGTask) {
        guard let id = localActivityID() else {
            task.setTaskCompleted(success: true)
            return
        }
        // Each BGAppRefreshTaskRequest is one-shot. iOS chooses when the next one runs.
        try? schedule()
        let operation = Task { @MainActor in
            let success: Bool
            do {
                success = try await ActivitySession.refresh(
                    id: id, currentID: localActivityID,
                    fetch: { try await PerpetualQuote.latestFuturesTrade() },
                    publish: { quote in
                        await LiveActivityController.updateActivity(id: id, with: quote)
                    }
                )
            } catch {
                success = false
            }
            task.setTaskCompleted(success: success)
        }
        work = operation
        task.expirationHandler = { operation.cancel() }
    }
}
