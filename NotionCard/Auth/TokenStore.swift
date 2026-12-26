import Foundation
import NotionKit
import Security

/// トークンの保存先。本番はKeychain、テストではメモリ。
protocol TokenStore: NotionTokenProvider {
    func save(_ token: String) throws
    func read() throws -> String?
    func delete() throws
}

extension TokenStore {
    func token() async throws -> String {
        guard let token = try read(), !token.isEmpty else { throw NotionError.missingToken }
        return token
    }

    var hasToken: Bool {
        ((try? read()) ?? nil) != nil
    }
}

struct KeychainError: LocalizedError, Equatable {
    let status: OSStatus

    var errorDescription: String? {
        "Keychainに保存できませんでした（\(status)）。"
    }
}

/// トークンをKeychainに保存する（仕様5.2）。
/// `AfterFirstUnlockThisDeviceOnly`：バックグラウンド同期で読めて、バックアップや他の端末には移らない。
struct KeychainTokenStore: TokenStore {
    let service: String
    let account: String

    init(
        service: String = "io.github.somei-san.NotionCard.notion",
        account: String = "integration-token"
    ) {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func save(_ token: String) throws {
        try delete()
        var query = baseQuery
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func read() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }

    /// 共有の拡張からも読める場所（共有のアクセスグループ）へ、前の版が保存したトークンを移す。
    /// 新しい場所に書けてから元を消すので、途中で止まってもトークンは失くならない。
    func moveToSharedGroup() {
        guard let token = (try? read()) ?? nil else { return }
        var query = baseQuery
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecReturnAttributes as String] = true
        var item: CFTypeRef?
        // グループを指定しないと、エンタイトルメントの先頭（共有のグループ）に入る。もう入っていれば重複で失敗する
        guard SecItemAdd(query as CFDictionary, &item) == errSecSuccess,
              let shared = (item as? [String: Any])?[kSecAttrAccessGroup as String] as? String else { return }

        var all = baseQuery
        all[kSecReturnAttributes as String] = true
        all[kSecMatchLimit as String] = kSecMatchLimitAll
        var items: CFTypeRef?
        guard SecItemCopyMatching(all as CFDictionary, &items) == errSecSuccess else { return }
        for case let group as String in (items as? [[String: Any]] ?? []).map({ $0[kSecAttrAccessGroup as String] }) where group != shared {
            var old = baseQuery
            old[kSecAttrAccessGroup as String] = group
            SecItemDelete(old as CFDictionary)
        }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}

/// テストとプレビュー用。
final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    init(_ value: String? = nil) {
        self.value = value
    }

    func save(_ token: String) throws { lock.withLock { value = token } }
    func read() throws -> String? { lock.withLock { value } }
    func delete() throws { lock.withLock { value = nil } }
}
