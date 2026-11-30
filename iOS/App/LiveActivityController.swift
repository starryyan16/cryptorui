import ActivityKit
import Foundation
import Observation

@MainActor
@Observable
final class LiveActivityController {
    typealias QuoteActivity = Activity<IslandAttributes>

    private(set) var activity: QuoteActivity?
    private(set) var pause = DisplayPause.load()
    private(set) var isChanging = false
    var message: String?

    private let channel: String? = {
        let value = Bundle.main.object(forInfoDictionaryKey: "PriceIslandBroadcastChannel") as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }()

    var usesBroadcast: Bool { activity?.attributes.usesBroadcast ?? (channel != nil) }

    private var activeActivities: [QuoteActivity] {
        QuoteActivity.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    func restore() {
        guard !isChanging else { return }
        let current = activeActivities.first { $0.attributes.isPaused == (pause != nil) }
        if activity?.id != current?.id { activity = current }
    }

    func reconcileOnOpen() async {
        guard !isChanging else { return }
        restore()
        // A termination during replacement can leave the previous channel subscribed.
        let obsolete = activeActivities.map(\.id).filter { $0 != activity?.id }
        guard !obsolete.isEmpty else { return }
        isChanging = true
        for id in obsolete { await Self.endActivity(id: id) }
        isChanging = false
    }

    func start(_ state: PerpetualQuote) {
        restore()
        guard activity == nil, pause == nil, !isChanging, state.isRecent() else { return }
        request(state, paused: false)
    }

    private func request(_ state: PerpetualQuote, paused: Bool) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            message = "请在 iPhone 设置中允许此 App 使用实时活动。"
            return
        }
        let subscription = paused ? nil : channel
        let deadline = paused ? nil : state.staleDate(usesBroadcast: subscription != nil)
        do {
            activity = try QuoteActivity.request(
                attributes: IslandAttributes(usesBroadcast: subscription != nil, paused: paused ? true : nil),
                content: ActivityContent(state: state, staleDate: deadline),
                pushType: subscription.map { PushType.channel($0) }
            )
            message = nil
        } catch {
            message = "无法开启实时活动。\(error.localizedDescription)"
        }
    }

    func togglePause(displayedQuote: PerpetualQuote?) async {
        guard !isChanging else { return }
        restore()
        let previousID = activity?.id
        let quote = pause?.quote ?? displayedQuote ?? activity?.content.state
        let willPause = pause == nil
        if willPause {
            let snapshot = DisplayPause(quote: quote)
            snapshot.save()
            pause = snapshot
        } else {
            DisplayPause.clear()
            pause = nil
        }
        message = nil
        guard let previousID else { return }

        // The push subscription is fixed at creation. End the subscribed activity so
        // background APNs updates cannot overwrite a frozen quote.
        isChanging = true
        await Self.endActivity(id: previousID)
        activity = nil
        if let quote { request(quote, paused: willPause) }
        isChanging = false
    }

    func update(from state: PerpetualQuote) async {
        guard pause == nil, let activityID = activity?.id, !isChanging, state.isRecent() else { return }
        await Self.updateActivity(id: activityID, with: state)
    }

    func stop() async {
        guard let activityID = activity?.id, !isChanging else { return }
        isChanging = true
        await Self.endActivity(id: activityID)
        activity = nil
        isChanging = false
        message = nil
    }

    private nonisolated static func updateActivity(id: String, with state: PerpetualQuote) async {
        guard let activity = QuoteActivity.activities.first(where: { $0.id == id }),
              !activity.attributes.isPaused, state.tradeTime > activity.content.state.tradeTime else { return }
        let deadline = state.staleDate(usesBroadcast: activity.attributes.usesBroadcast)
        await activity.update(ActivityContent(state: state, staleDate: deadline))
    }

    private nonisolated static func endActivity(id: String) async {
        guard let activity = QuoteActivity.activities.first(where: { $0.id == id }) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }
}
