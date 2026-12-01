import CryptoKit
import Foundation
import Security

struct IBKRRelayPairing: Sendable {
    static let credential = KeychainCredential(service: "local.priceisland.app.ibkr", account: "read-only-relay")
    let host: String
    let port: Int
    let fingerprint: String
    let token: String

    init?(code: String) {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|")
        guard parts.count == 5, parts[0] == "cryptorui-ibkr-1",
              parts[1].count <= 253,
              parts[1].wholeMatch(of: /[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.local/) != nil,
              let port = Int(parts[2]), (1...65_535).contains(port),
              parts[3].wholeMatch(of: /[a-f0-9]{64}/) != nil,
              parts[4].wholeMatch(of: /[a-f0-9]{64}/) != nil else { return nil }
        self.host = String(parts[1])
        self.port = port
        self.fingerprint = String(parts[3])
        self.token = String(parts[4])
    }

    static func saved() -> Self? {
        (try? credential.read()).flatMap(Self.init(code:))
    }

    func request(operation: String, argument: String) -> URLRequest {
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.port = port
        url.path = "/market/" + operation
        url.queryItems = [URLQueryItem(name: "value", value: argument)]
        var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 19)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    func load(operation: String, argument: String) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: Pin(pairing: self), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request(operation: operation, argument: argument))
            guard let http = response as? HTTPURLResponse else { throw IBKRMarketError.relay }
            if http.statusCode == 401 { throw IBKRMarketError.pairing }
            guard http.statusCode == 200, data.count <= 131_072 else { throw IBKRMarketError.relay }
            return data
        } catch let error as IBKRMarketError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw IBKRMarketError.relay
        }
    }

    private final class Pin: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
        let pairing: IBKRRelayPairing

        init(pairing: IBKRRelayPairing) { self.pairing = pairing }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
            async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  challenge.protectionSpace.host.caseInsensitiveCompare(pairing.host) == .orderedSame,
                  challenge.protectionSpace.port == pairing.port,
                  let trust = challenge.protectionSpace.serverTrust,
                  let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = chain.first else { return (.cancelAuthenticationChallenge, nil) }
            let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
                .map { String(format: "%02x", $0) }.joined()
            guard fingerprint == pairing.fingerprint else { return (.cancelAuthenticationChallenge, nil) }
            return (.useCredential, URLCredential(trust: trust))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
