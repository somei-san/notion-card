import Foundation

/// ページ送りつきの一覧。`next_cursor` を次の `start_cursor` に渡す。
public struct NotionList<Item: Decodable & Sendable>: Decodable, Sendable {
    public let results: [Item]
    public let nextCursor: String?
    public let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case results
        case nextCursor = "next_cursor"
        case hasMore = "has_more"
    }
}
