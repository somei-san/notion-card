import Foundation

/// トークンを持つ層。M1でKeychainの実装を足す。
/// 後でOAuth（サーバーでのトークン交換）に切り替えても、ここを差し替えるだけで済むように分けている。
public protocol NotionTokenProvider: Sendable {
    /// 保存されたトークンを返す。無ければ `NotionError.missingToken` を投げる。
    func token() async throws -> String
}

/// テストや開発用の固定トークン。本番のトークンをソースコードに書かないこと。
public struct StaticTokenProvider: NotionTokenProvider {
    private let value: String

    public init(_ value: String) {
        self.value = value
    }

    public func token() async throws -> String {
        guard !value.isEmpty else { throw NotionError.missingToken }
        return value
    }
}
