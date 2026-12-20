import Foundation

public enum NotionError: Error, Equatable, Sendable {
    /// トークンが保存されていない。
    case missingToken
    /// 401。トークンが無効か取り消された。同期を止めて再接続を促す。
    case unauthorized
    /// 429をリトライし尽くした。
    case rateLimited(retryAfter: TimeInterval?)
    /// Notionが返したそれ以外のエラー。
    case api(status: Int, code: String, message: String)
    /// レスポンスがHTTPでない、など。
    case invalidResponse
    /// JSONを読めなかった。
    case decoding(String)
}

/// Notionのエラーレスポンス本文。
/// `{"object":"error","status":400,"code":"validation_error","message":"..."}`
struct NotionErrorBody: Decodable {
    let status: Int
    let code: String
    let message: String
}

extension NotionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Notionとの接続が設定されていません。"
        case .unauthorized:
            return "トークンが無効です。Notionのインテグレーションの設定を確かめて、もう一度貼り付けてください。"
        case .rateLimited:
            return "Notionへのアクセスが混み合っています。少し待ってからもう一度試してください。"
        case let .api(status, code, message):
            if code == "object_not_found" {
                return "見つかりませんでした。データベースがインテグレーションに共有されているか確かめてください。"
            }
            return "Notionがエラーを返しました（\(status) \(code)）。\(message)"
        case .invalidResponse:
            return "Notionから想定外の応答がありました。"
        case .decoding:
            return "Notionの応答を読めませんでした。"
        }
    }
}
