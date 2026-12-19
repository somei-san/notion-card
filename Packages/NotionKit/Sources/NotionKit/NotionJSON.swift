import Foundation

/// NotionのJSONの読み書き。日時はミリ秒つきのISO 8601（例：2026-12-19T06:47:33.000Z）。
///
/// キーはスネークケースだが `convertFromSnakeCase` は使わない。プロパティ名（辞書のキー）まで
/// 変換されてしまうため。各型の `CodingKeys` で明示する。
enum NotionJSON {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "ISO 8601の日時として読めません: \(string)"
            )
        }
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
}
