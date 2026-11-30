import ActivityKit

struct IslandAttributes: ActivityAttributes {
    typealias ContentState = PerpetualQuote

    let usesBroadcast: Bool
    let paused: Bool?
    var instrument: MarketInstrument? = nil

    var isPaused: Bool { paused == true }
    var marketInstrument: MarketInstrument { instrument ?? .initial }
}
