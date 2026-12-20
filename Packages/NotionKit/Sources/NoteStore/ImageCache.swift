import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NotionKit

/// 全文で開いた画像を端末に保存しておく場所（仕様4.8）。
///
/// NotionのファイルURLは約1時間で切れるので、URLではなく画像そのものを保存する。
/// ファイルは `<フォルダー>/<ページID>/<ブロックID>-<ブロックの最終更新>` に置き、
/// 画像が差し替えられた（ブロックの最終更新が変わった）ら古いファイルを消す。
public actor ImageCache {
    public let directory: URL
    private let fileManager = FileManager.default

    public init(directory: URL) {
        self.directory = directory
    }

    /// 保存済みならそのファイル。
    public func cached(pageID: String, blockID: String, version: Date) -> URL? {
        let url = fileURL(pageID: pageID, blockID: blockID, version: version)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// 画像を保存して、そのファイルを返す。同じブロックの古い版は消す。
    @discardableResult
    public func save(_ data: Data, pageID: String, blockID: String, version: Date) throws -> URL {
        let folder = pageFolder(pageID)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        removeVersions(of: blockID, in: folder)
        let url = fileURL(pageID: pageID, blockID: blockID, version: version)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        return url
    }

    /// 端末に無くなったページの画像を消す。
    public func prune(keepingPages pageIDs: Set<String>) {
        guard let folders = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return }
        for name in folders where !pageIDs.contains(name) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// 接続を解除したとき。
    public func removeAll() {
        try? fileManager.removeItem(at: directory)
    }

    /// 保存している画像の合計の大きさ（バイト）。
    public func totalSize() -> Int {
        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total = 0
        for case let url as URL in enumerator {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    private func pageFolder(_ pageID: String) -> URL {
        directory.appendingPathComponent(Self.safeName(pageID), isDirectory: true)
    }

    private func fileURL(pageID: String, blockID: String, version: Date) -> URL {
        let stamp = Int(version.timeIntervalSince1970)
        return pageFolder(pageID).appendingPathComponent("\(Self.safeName(blockID))-\(stamp)")
    }

    private func removeVersions(of blockID: String, in folder: URL) {
        let prefix = "\(Self.safeName(blockID))-"
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix(prefix) {
            try? fileManager.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// IDをファイル名に使えるようにする（念のため英数字とハイフン以外を落とす）。
    static func safeName(_ id: String) -> String {
        String(id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
    }
}

/// 画像を読み込む。保存済みなら端末から、無ければダウンロードして保存する。
///
/// Notionに上げた画像は、保存してあるURLの期限が切れていることが多い。
/// 期限切れ、またはダウンロードが失敗したら、ブロックを取り直して新しいURLで試す。
public struct ImageLoader: Sendable {
    public enum LoadError: Error, Equatable {
        /// URLの無い画像
        case noSource
        /// 取れなかった（オフラインなど）
        case downloadFailed
        /// 大きすぎる
        case tooLarge
    }

    /// 1枚の上限。これより大きい画像は保存しない。
    public static let maxBytes = 25 * 1024 * 1024

    private let cache: ImageCache
    private let client: NotionClient
    private let transport: HTTPTransport
    private let now: @Sendable () -> Date

    /// - Parameter transport: 画像そのものを取る通信。Notionのトークンは付けない。
    public init(
        cache: ImageCache,
        client: NotionClient,
        transport: HTTPTransport = URLSessionTransport(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.cache = cache
        self.client = client
        self.transport = transport
        self.now = now
    }

    /// 保存済みのファイルだけを返す（オフラインのときなど、通信しない）。
    public func cachedFile(pageID: String, block: Block) async -> URL? {
        await cache.cached(pageID: pageID, blockID: block.id, version: block.lastEditedTime)
    }

    /// 画像のファイル。保存済みならそれ、無ければ取ってきて保存する。
    public func load(pageID: String, block: Block) async throws -> URL {
        if let file = await cachedFile(pageID: pageID, block: block) {
            return file
        }
        guard case let .image(image) = block.content else { throw LoadError.noSource }

        switch image.source {
        case let .external(url):
            return try await save(try await download(url), pageID: pageID, block: block)
        case let .file(url, expiry):
            // 期限が残っていれば、まず保存してあるURLで試す
            if let expiry, expiry > now().addingTimeInterval(30) {
                if let data = try? await download(url) {
                    return try await save(data, pageID: pageID, block: block)
                }
            }
            return try await loadWithFreshURL(pageID: pageID, block: block)
        case .none:
            // 保存したJSONが読めなくても、取り直せば読めることがある
            return try await loadWithFreshURL(pageID: pageID, block: block)
        }
    }

    private func loadWithFreshURL(pageID: String, block: Block) async throws -> URL {
        let fresh: RawBlock
        do {
            fresh = try await client.blockRaw(id: block.id)
        } catch {
            throw LoadError.downloadFailed
        }
        guard case let .image(image) = fresh.block.content else { throw LoadError.noSource }
        let url: URL
        switch image.source {
        case let .file(fileURL, _): url = fileURL
        case let .external(externalURL): url = externalURL
        case .none: throw LoadError.noSource
        }
        // 版は全文に出しているブロックにそろえる（次に開いたとき見つかるように）
        return try await save(try await download(url), pageID: pageID, block: block)
    }

    private func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw LoadError.downloadFailed
        }
        guard (200..<300).contains(response.statusCode), !data.isEmpty else { throw LoadError.downloadFailed }
        guard data.count <= Self.maxBytes else { throw LoadError.tooLarge }
        return data
    }

    private func save(_ data: Data, pageID: String, block: Block) async throws -> URL {
        try await cache.save(data, pageID: pageID, blockID: block.id, version: block.lastEditedTime)
    }
}
