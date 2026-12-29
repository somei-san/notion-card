import Foundation

/// ノートに足した画像を、Notionに送り終わるまで置く場所（docs/editing.md 2.14）。端末のデータベースと同じフォルダーに置く。
///
/// ファイルの名前は行のID。送ったあとは本当のIDでも置き、画面が次に出すときに `ImageCache` へ移す。
/// 仮のIDの分は、開いている画面がまだ使うので、次の起動で片付ける（`prune`）。
public struct PendingImages: Sendable {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// 置いてあるファイル。無ければ nil。
    public func file(blockID: String) -> URL? {
        let url = url(blockID)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 画面に行を出す前に置く。あとから置くと、行が先に読みに来て「読み込めませんでした」になる。
    public func save(_ data: Data, blockID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: url(blockID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url(blockID), options: .atomic)
        #endif
    }

    /// 送れたとき。
    func copy(_ localID: String, to newID: String) {
        guard let file = file(blockID: localID) else { return }
        try? FileManager.default.copyItem(at: file, to: url(newID))
    }

    public func remove(blockID: String) {
        try? FileManager.default.removeItem(at: url(blockID))
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 送り終わった分と、送る前にやめた分を消す。
    func prune(keeping blockIDs: Set<String>) {
        let kept = Set(blockIDs.map(ImageCache.safeName))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where !kept.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private func url(_ blockID: String) -> URL {
        directory.appendingPathComponent(ImageCache.safeName(blockID))
    }
}
