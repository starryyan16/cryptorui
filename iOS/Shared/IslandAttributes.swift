import ActivityKit

struct IslandAttributes: ActivityAttributes {
    typealias ContentState = PerpetualQuote

    let usesBroadcast: Bool
    let paused: Bool?

    var isPaused: Bool { paused == true }
}
