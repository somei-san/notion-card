import Foundation

public struct NotionUser: Decodable, Equatable, Sendable {
    public let id: String
    public let type: String?
    public let name: String?
}
