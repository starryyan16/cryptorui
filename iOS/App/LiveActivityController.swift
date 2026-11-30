import ActivityKit
import Foundation
import Observation

@MainActor
@Observable
final class LiveActivityController {
    typealias QuoteActivity = Activity<IslandAttributes>

    private(set) var activity: QuoteActivity?
    private(set) var isStopping = false
    var message: String?

    private let channel: String? = {
        let value = Bundle.main.object(forInfoDictionaryKey: "PriceIslandBroadcastChannel") as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }()

    var usesBroadcast: Bool { activity?.attributes.usesBroadcast ?? (channel != nil) }

    func restore() {
        let current = QuoteActivity.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
        if activity?.id != current?.id { activity = current }
    }

    func start(_ state: PerpetualQuote) {
        restore()
        guard activity == nil, !isStopping, state.isRecent() else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            message = "请在 iPhone 设置中允许此 App 使用实时活动。"
            return
        }

        do {
            activity = try QuoteActivity.request(
                attributes: IslandAttributes(usesBroadcast: channel != nil),
                content: ActivityContent(state: state, staleDate: state.staleDate(usesBroadcast: channel != nil)),
                pushType: channel.map { PushType.channel($0) }
            )
            message = nil
        } catch {
            message = "无法开启实时活动。\(error.localizedDescription)"
        }
    }

    func update(from state: PerpetualQuote) async {
        guard let activityID = activity?.id, !isStopping, state.isRecent() else { return }
        await Self.updateActivity(id: activityID, with: state)
    }

    func stop() async {
        guard let activityID = activity?.id, !isStopping else { return }
        isStopping = true
        await Self.endActivity(id: activityID)
        activity = nil
        isStopping = false
        message = nil
    }

    // Resolve ActivityKit handles outside the main actor so only value types cross the boundary.
    private nonisolated static func updateActivity(id: String, with state: PerpetualQuote) async {
        guard let activity = QuoteActivity.activities.first(where: { $0.id == id }),
              state.tradeTime > activity.content.state.tradeTime else { return }
        let deadline = state.staleDate(usesBroadcast: activity.attributes.usesBroadcast)
        await activity.update(ActivityContent(state: state, staleDate: deadline))
    }

    private nonisolated static func endActivity(id: String) async {
        guard let activity = QuoteActivity.activities.first(where: { $0.id == id }) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }
}
