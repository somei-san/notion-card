import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// HTTP通信の差し替え口。本番は `URLSessionTransport`、テストではモックを使う。
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NotionError.invalidResponse
        }
        return (data, http)
    }
}
