import Foundation
import Testing
@testable import PriceIsland

@Test func ibkrRelayPairingOnlyAcceptsSecureLocalEndpointAndFixedLengthCredentials() throws {
    let token = String(repeating: "a", count: 64)
    let pin = String(repeating: "b", count: 64)
    let code = "cryptorui-ibkr-1|Test-Mac.local|49123|\(pin)|\(token)"
    let pairing = try #require(IBKRRelayPairing(code: " \(code)\n"))
    let request = pairing.request(operation: "search", argument: "BRK B&USD")
    let url = try #require(request.url)
    #expect(url.scheme == "https")
    #expect(url.host == "Test-Mac.local")
    #expect(url.port == 49_123)
    #expect(url.path == "/market/search")
    #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ==
            [URLQueryItem(name: "value", value: "BRK B&USD")])
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(!url.absoluteString.contains(token))
    #expect(IBKRRelayPairing(code: code.replacingOccurrences(of: ".local", with: ".com")) == nil)
    #expect(IBKRRelayPairing(code: code.replacingOccurrences(of: "49123", with: "65536")) == nil)
    #expect(IBKRRelayPairing(code: code.replacingOccurrences(of: pin, with: "bad")) == nil)
}
