import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NotionKit

/// 決めておいたレスポンスを順に返し、受け取ったリクエストを記録する。
final class MockTransport: HTTPTransport, @unchecked Sendable {
    struct Stub {
        var status: Int
        var body: Data
        var headers: [String: String] = [:]
    }

    private let lock = NSLock()
    private var stubs: [Stub]
    private var _requests: [URLRequest] = []

    init(_ stubs: [Stub]) {
        self.stubs = stubs
    }

    var requests: [URLRequest] {
        lock.withLock { _requests }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let stub: Stub = lock.withLock {
            _requests.append(request)
            return stubs.removeFirst()
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: stub.status,
            httpVersion: "HTTP/1.1",
            headerFields: stub.headers
        )!
        return (stub.body, response)
    }
}

/// 呼ばれた待ち時間を記録するだけで、実際には待たない。
final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _durations: [Duration] = []

    var durations: [Duration] {
        lock.withLock { _durations }
    }

    var sleep: RateLimiter.Sleep {
        { [self] duration in
            lock.withLock { _durations.append(duration) }
        }
    }
}

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try XCTUnwrapURL(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private static func XCTUnwrapURL(_ url: URL?) throws -> URL {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        return url
    }
}

extension MockTransport.Stub {
    static func json(_ string: String, status: Int = 200, headers: [String: String] = [:]) -> Self {
        .init(status: status, body: Data(string.utf8), headers: headers)
    }

    static func fixture(_ name: String) throws -> Self {
        .init(status: 200, body: try Fixture.data(name))
    }
}
