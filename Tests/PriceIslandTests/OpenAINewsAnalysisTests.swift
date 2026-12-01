import AppKit
import Foundation
import Testing
@testable import PriceIsland

private let article = BloombergHeadline(
    title: "Bitcoin spot ETFs see new inflows",
    url: URL(string: "https://www.bloomberg.com/news/bitcoin")!,
    publishedAt: Date(timeIntervalSince1970: 1_800_000_000)
)

private let assessment = NewsAssessment(impact: .bullish, rationale: "净流入可能增加现货需求。",
                                         uncertainty: "标题未说明规模和持续性。", sourceIDs: [1])

@Test func sendsOnlyPublicNewsToTheResponsesEndpointWithStrictOutput() throws {
    let request = try OpenAINewsAnalysis.makeRequest(instrument: .initial, headlines: [article], key: "sk-test-fixture")
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-fixture")
    let body = try #require(request.httpBody)
    let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(payload["model"] as? String == "gpt-6.2-astra")
    #expect(payload["store"] as? Bool == false)
    #expect(payload["tools"] == nil)
    let input = try #require(payload["input"] as? String)
    #expect(input.contains(article.title))
    #expect(input.contains("\"asset\":\"BTC\""))
    #expect(!String(decoding: body, as: UTF8.self).contains("sk-test-fixture"))
    let text = try #require(payload["text"] as? [String: Any])
    let format = try #require(text["format"] as? [String: Any])
    #expect(format["type"] as? String == "json_schema")
    #expect(format["strict"] as? Bool == true)
    #expect(throws: OpenAINewsError.badResponse) {
        try OpenAINewsAnalysis.makeRequest(instrument: .initial, headlines: [], key: "sk-test-fixture")
    }
}

@Test func acceptsStructuredOutputAndRejectsUncitedOrIncompleteAnalysis() throws {
    func response(_ output: NewsAssessment, status: String = "completed", type: String = "output_text") throws -> Data {
        let text = String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
        let envelope: [String: Any] = [
            "status": status,
            "output": [
                ["type": "reasoning"],
                ["type": "message", "content": [["type": type, "text": text]]]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: envelope)
    }
    #expect(try OpenAINewsAnalysis.parse(response(assessment), sourceCount: 1) == assessment)
    #expect(throws: OpenAINewsError.badResponse) {
        try OpenAINewsAnalysis.parse(response(assessment, status: "incomplete"), sourceCount: 1)
    }
    #expect(throws: OpenAINewsError.badResponse) {
        try OpenAINewsAnalysis.parse(response(assessment, type: "refusal"), sourceCount: 1)
    }
    let uncited = NewsAssessment(impact: .bearish, rationale: "理由", uncertainty: "未知", sourceIDs: [2])
    #expect(throws: OpenAINewsError.badResponse) {
        try OpenAINewsAnalysis.parse(response(uncited), sourceCount: 1)
    }
    let insufficient = NewsAssessment(impact: .insufficient, rationale: "证据不足", uncertainty: "未知", sourceIDs: [])
    #expect(try OpenAINewsAnalysis.parse(response(insufficient), sourceCount: 1) == insufficient)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func analyzesMatchingNewsAndReusesTheSameAnalysisForAnotherMove() async throws {
    let suite = "OpenAINewsTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let (trades, ticks) = AsyncStream.makeStream(of: Trade.self)
    let (calls, analyzed) = AsyncStream.makeStream(of: [BloombergHeadline].self)
    let (lookups, fetched) = AsyncStream.makeStream(of: Bool.self)
    let time = Date(timeIntervalSince1970: 1_800_000_000)
    var callsCount = 0
    let watch = MarketNewsWatch(defaults: defaults, lookup: { _ in
        fetched.yield(true)
        return [article]
    }, history: { _ in
        [MarketCandle(openTime: time.addingTimeInterval(-3_660), open: 100, high: 100, low: 100, close: 100)]
    }, stream: { _, receive in
        for await trade in trades { receive(trade) }
    }, analyze: { instrument, headlines in
        #expect(instrument == .initial)
        callsCount += 1
        analyzed.yield(headlines)
        return assessment
    })
    watch.toggle(.initial)
    watch.setActive(true)
    defer { watch.setActive(false) }

    ticks.yield(Trade(id: 1, price: 104, time: time))
    var analysisEvents = calls.makeAsyncIterator()
    #expect(await analysisEvents.next() == [article])

    func waitForAssessment(change: Decimal) async throws {
        for _ in 0..<40 {
            if let latest = watch.incidents.first, latest.change == change,
               case .result(let value) = latest.analysis {
                #expect(value == assessment)
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("No analysis appeared for the triggered incident")
    }

    try await waitForAssessment(change: Decimal(4) / 100)
    ticks.yield(Trade(id: 2, price: 96, time: time.addingTimeInterval(1)))
    var lookupEvents = lookups.makeAsyncIterator()
    #expect(await lookupEvents.next() == true)
    #expect(await lookupEvents.next() == true)
    try await waitForAssessment(change: -Decimal(4) / 100)
    #expect(callsCount == 1)
}

@Test @MainActor func registersCommandVForTheActiveTextField() throws {
    let shortcut = try #require(PriceIslandApp.makeMainMenu().items
        .compactMap(\.submenu).flatMap(\.items).first { $0.keyEquivalent == "v" })
    #expect(shortcut.keyEquivalentModifierMask == .command)
    #expect(shortcut.action == #selector(NSText.paste(_:)))
    #expect(shortcut.target == nil)
}

@Test @MainActor func importsOnlyCompleteSingleLineKeysFromTheClipboard() {
    #expect(OpenAIAnalysisSettings.normalizedAPIKey("  sk-fixture-paste-test\r\n") == "sk-fixture-paste-test")
    for invalid in [nil, "", "sk-", "not-an-api-key", "sk-abc def", "sk-test\nsk-test"] {
        #expect(OpenAIAnalysisSettings.normalizedAPIKey(invalid) == nil)
    }
}
