import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Notion APIのクライアント。
///
/// - すべてのリクエストに `Authorization` と `Notion-Version` を付ける。
/// - `RateLimiter` で間隔を空けて送る。
/// - 429が返ったら `Retry-After` 秒だけ待って送り直す。
/// - 401は `NotionError.unauthorized` にする（呼び出し側で同期を止める）。
public final class NotionClient: Sendable {
    /// 使うAPIのバージョン。2025-09-03 以降、DBの中身は「データソース」経由で読む。
    /// 2026-12-01 はクエリ結果のプロパティを `filter_properties` で指定する必要があるため、
    /// 動作を確かめてから上げる。
    public static let defaultVersion = "2026-03-11"
    public static let defaultBaseURL = URL(string: "https://api.notion.com/v1/")!

    private let tokenProvider: NotionTokenProvider
    private let transport: HTTPTransport
    private let rateLimiter: RateLimiter
    private let baseURL: URL
    private let version: String
    private let maxRetries: Int
    private let sleep: RateLimiter.Sleep

    public init(
        tokenProvider: NotionTokenProvider,
        transport: HTTPTransport = URLSessionTransport(),
        rateLimiter: RateLimiter = RateLimiter(),
        baseURL: URL = NotionClient.defaultBaseURL,
        version: String = NotionClient.defaultVersion,
        maxRetries: Int = 3,
        sleep: @escaping RateLimiter.Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.tokenProvider = tokenProvider
        self.transport = transport
        self.rateLimiter = rateLimiter
        self.baseURL = baseURL
        self.version = version
        self.maxRetries = maxRetries
        self.sleep = sleep
    }

    // MARK: - Endpoints

    /// トークンの確認用。`GET /v1/users/me`
    public func me() async throws -> NotionUser {
        try await send(Endpoint(method: "GET", path: "users/me"))
    }

    /// インテグレーションに共有されているデータソースを探す（DBの追加画面用）。`POST /v1/search`
    public func searchDataSources(
        query: String? = nil,
        startCursor: String? = nil,
        pageSize: Int = 100
    ) async throws -> NotionList<DataSource> {
        let body = SearchBody(
            query: query,
            filter: .init(property: "object", value: "data_source"),
            startCursor: startCursor,
            pageSize: pageSize
        )
        return try await send(Endpoint(method: "POST", path: "search", body: try encode(body)))
    }

    /// DB（データソースの入れ物）を取る。`GET /v1/databases/{id}`
    public func database(id: String) async throws -> NotionDatabase {
        try await send(Endpoint(method: "GET", path: "databases/\(id)"))
    }

    /// データソースのスキーマ（プロパティの一覧）を取る。`GET /v1/data_sources/{id}`
    public func dataSource(id: String) async throws -> DataSource {
        try await send(Endpoint(method: "GET", path: "data_sources/\(id)"))
    }

    /// データソースのページを取る。`POST /v1/data_sources/{id}/query`
    /// - Parameter filterProperties: 返してほしいプロパティの名前かID。空なら指定しない。
    public func queryDataSource(
        id: String,
        filterProperties: [String] = [],
        sorts: [QuerySort] = [.lastEditedDescending],
        startCursor: String? = nil,
        pageSize: Int = 100
    ) async throws -> NotionList<NotionPage> {
        let body = QueryBody(sorts: sorts, startCursor: startCursor, pageSize: pageSize)
        let query = filterProperties.map { URLQueryItem(name: "filter_properties", value: $0) }
        return try await send(Endpoint(
            method: "POST",
            path: "data_sources/\(id)/query",
            query: query,
            body: try encode(body)
        ))
    }

    /// ブロック（ページ本文）の子を1ページ分取る。`GET /v1/blocks/{id}/children`
    /// 子を持つブロックは呼び出し側で再帰的に取る（M2の同期で実装）。
    public func blockChildren(
        blockID: String,
        startCursor: String? = nil,
        pageSize: Int = 100
    ) async throws -> NotionList<Block> {
        var query = [URLQueryItem(name: "page_size", value: String(pageSize))]
        if let startCursor {
            query.append(URLQueryItem(name: "start_cursor", value: startCursor))
        }
        return try await send(Endpoint(method: "GET", path: "blocks/\(blockID)/children", query: query))
    }

    /// `blockChildren` と同じだが、各ブロックの元のJSONも返す。
    /// 端末にはJSONのまま保存し、後で対応するブロックを増やしたとき（M8）に取り直さなくて済むようにする。
    public func blockChildrenRaw(
        blockID: String,
        startCursor: String? = nil,
        pageSize: Int = 100
    ) async throws -> RawBlockList {
        var query = [URLQueryItem(name: "page_size", value: String(pageSize))]
        if let startCursor {
            query.append(URLQueryItem(name: "start_cursor", value: startCursor))
        }
        let data = try await sendData(Endpoint(method: "GET", path: "blocks/\(blockID)/children", query: query))
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = object["results"] as? [[String: Any]]
            else { throw NotionError.decoding("results がありません") }
            let blocks = try results.map { result in
                let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                return RawBlock(block: try Block.decode(json: json), json: json)
            }
            return RawBlockList(
                results: blocks,
                nextCursor: object["next_cursor"] as? String,
                hasMore: object["has_more"] as? Bool ?? false
            )
        } catch let error as NotionError {
            throw error
        } catch {
            throw NotionError.decoding(String(describing: error))
        }
    }

    /// ToDoブロックのチェックを切り替える。`PATCH /v1/blocks/{id}`
    public func setToDoChecked(blockID: String, checked: Bool) async throws -> Block {
        let body = ToDoUpdateBody(toDo: .init(checked: checked))
        return try await send(Endpoint(method: "PATCH", path: "blocks/\(blockID)", body: try encode(body)))
    }

    /// 1ブロックを元のJSONつきで取る。`GET /v1/blocks/{id}`（送る直前の確認に使う）
    public func blockRaw(id: String) async throws -> RawBlock {
        try rawBlock(from: try await sendData(Endpoint(method: "GET", path: "blocks/\(id)")))
    }

    /// `setToDoChecked` と同じだが、返ってきたブロックを元のJSONつきで返す。
    public func setToDoCheckedRaw(blockID: String, checked: Bool) async throws -> RawBlock {
        let body = ToDoUpdateBody(toDo: .init(checked: checked))
        return try rawBlock(from: try await sendData(
            Endpoint(method: "PATCH", path: "blocks/\(blockID)", body: try encode(body))
        ))
    }

    func rawBlock(from data: Data) throws -> RawBlock {
        do {
            return RawBlock(block: try Block.decode(json: data), json: data)
        } catch {
            throw NotionError.decoding(String(describing: error))
        }
    }

    // MARK: - Sending

    struct Endpoint {
        var method: String
        var path: String
        var query: [URLQueryItem] = []
        var body: Data? = nil
        var contentType = "application/json"
    }

    func makeRequest(_ endpoint: Endpoint, token: String) throws -> URLRequest {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(endpoint.path),
            resolvingAgainstBaseURL: false
        ) else {
            throw NotionError.invalidResponse
        }
        if !endpoint.query.isEmpty {
            components.queryItems = endpoint.query
        }
        guard let url = components.url else { throw NotionError.invalidResponse }

        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(version, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = endpoint.body {
            request.httpBody = body
            request.setValue(endpoint.contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    func send<Response: Decodable>(_ endpoint: Endpoint) async throws -> Response {
        try decode(Response.self, from: try await sendData(endpoint))
    }

    func sendData(_ endpoint: Endpoint) async throws -> Data {
        let token = try await tokenProvider.token()
        let request = try makeRequest(endpoint, token: token)

        var attempt = 0
        while true {
            try await rateLimiter.waitForTurn()
            let (data, response) = try await transport.send(request)

            switch response.statusCode {
            case 200..<300:
                return data
            case 401:
                throw NotionError.unauthorized
            case 429:
                let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0) }
                guard attempt < maxRetries else {
                    throw NotionError.rateLimited(retryAfter: retryAfter)
                }
                attempt += 1
                try await sleep(.milliseconds(Int((retryAfter ?? 1) * 1000)))
            default:
                if let body = try? NotionJSON.decoder.decode(NotionErrorBody.self, from: data) {
                    throw NotionError.api(status: body.status, code: body.code, message: body.message)
                }
                throw NotionError.api(status: response.statusCode, code: "unknown", message: "")
            }
        }
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try NotionJSON.decoder.decode(type, from: data)
        } catch {
            throw NotionError.decoding(String(describing: error))
        }
    }

    func encode<T: Encodable>(_ value: T) throws -> Data {
        try NotionJSON.encoder.encode(value)
    }
}

// MARK: - Raw blocks

public struct RawBlock: Sendable {
    public let block: Block
    /// Notionが返した1ブロック分のJSON。
    public let json: Data
}

public struct RawBlockList: Sendable {
    public let results: [RawBlock]
    public let nextCursor: String?
    public let hasMore: Bool
}

// MARK: - Request bodies

public struct QuerySort: Encodable, Equatable, Sendable {
    public var timestamp: String?
    public var property: String?
    public var direction: String

    public static let lastEditedDescending = QuerySort(timestamp: "last_edited_time", property: nil, direction: "descending")
}

struct QueryBody: Encodable {
    var sorts: [QuerySort]
    var startCursor: String?
    var pageSize: Int

    enum CodingKeys: String, CodingKey {
        case sorts
        case startCursor = "start_cursor"
        case pageSize = "page_size"
    }
}

struct SearchBody: Encodable {
    struct Filter: Encodable {
        var property: String
        var value: String
    }

    var query: String?
    var filter: Filter
    var startCursor: String?
    var pageSize: Int

    enum CodingKeys: String, CodingKey {
        case query, filter
        case startCursor = "start_cursor"
        case pageSize = "page_size"
    }
}

struct ToDoUpdateBody: Encodable {
    struct ToDo: Encodable {
        var checked: Bool
    }

    var toDo: ToDo

    enum CodingKeys: String, CodingKey {
        case toDo = "to_do"
    }
}
