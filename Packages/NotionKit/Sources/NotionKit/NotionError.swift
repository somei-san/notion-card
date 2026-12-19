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
