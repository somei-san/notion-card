import Foundation
import NotionKit

/// 共有の画面に出すもの。アプリが書き、共有の拡張が読む。
public struct ShareContext: Codable, Equatable, Sendable {
    public struct Note: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let preview: String

        public init(id: String, title: String, preview: String) {
            self.id = id
            self.title = title
            self.preview = preview
        }
    }

    public let dataSourceID: String
    public let tagPropertyID: String?
    public let tags: [SelectOption]
    /// 入れる先に選べるノート。新しい順。
    public let notes: [Note]
    /// Face IDロックがオン。今あるノートを見せる前に確かめる。
    public let lockEnabled: Bool

    public init(dataSourceID: String, tagPropertyID: String?, tags: [SelectOption], notes: [Note], lockEnabled: Bool) {
        self.dataSourceID = dataSourceID
        self.tagPropertyID = tagPropertyID
        self.tags = tags
        self.notes = notes
        self.lockEnabled = lockEnabled
    }

    /// 入れる先を探す。
    public func notes(matching query: String) -> [Note] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return notes }
        return notes.filter {
            $0.title.range(of: query, options: [.caseInsensitive, .widthInsensitive]) != nil
                || $0.preview.range(of: query, options: [.caseInsensitive, .widthInsensitive]) != nil
        }
    }
}

/// アプリ本体と共有の拡張の両方から見えるフォルダー（App Group）。
///
/// 受け取った1件ごとに `Inbox/<ID>/` を作り、`note.json` と画像を入れる。送り終えたら消す。
/// 本体のデータベース（SQLite）は共有しない。2つのプロセスから同時に書いたり、同じ編集を2回送ったりしないため。
public struct ShareContainer: Sendable {
    public static let appGroupID = "group.io.github.somei-san.NotionCard"

    let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    #if canImport(Darwin)
    /// 署名に App Group が無ければ nil。
    public static func appGroup() -> ShareContainer? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            .map { ShareContainer(directory: $0.appendingPathComponent("Share", isDirectory: true)) }
    }
    #endif

    private var contextURL: URL { directory.appendingPathComponent("context.json") }
    private var inboxURL: URL { directory.appendingPathComponent("Inbox", isDirectory: true) }

    // MARK: - 共有の画面に出すもの

    public func saveContext(_ context: ShareContext?) throws {
        guard let context else {
            if FileManager.default.fileExists(atPath: contextURL.path) { try FileManager.default.removeItem(at: contextURL) }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(JSONEncoder().encode(context), to: contextURL)
    }

    public func context() -> ShareContext? {
        (try? Data(contentsOf: contextURL)).flatMap { try? JSONDecoder().decode(ShareContext.self, from: $0) }
    }

    // MARK: - 受け取ったもの

    /// 1件を残す。書きかけのものを送らないよう、別の名前で作ってから入れ替える。
    /// - Parameter files: `note.images` と同じ順の画像。
    public func add(_ note: SharedNote, files: [URL]) throws {
        let work = directory.appendingPathComponent("Work-\(note.id)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            for (image, file) in zip(note.images, files) {
                try write(Data(contentsOf: file, options: .mappedIfSafe), to: work.appendingPathComponent(image.filename))
            }
            try write(JSONEncoder().encode(note), to: work.appendingPathComponent("note.json"))
            try FileManager.default.createDirectory(at: inboxURL, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: work, to: folder(note.id))
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    /// まだ送っていないもの。古い順。
    public func pending() -> [SharedNote] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: inboxURL.path)) ?? []
        return names.compactMap(note(id:)).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    func note(id: String) -> SharedNote? {
        (try? Data(contentsOf: folder(id).appendingPathComponent("note.json")))
            .flatMap { try? JSONDecoder().decode(SharedNote.self, from: $0) }
    }

    func update(_ note: SharedNote) throws {
        try write(JSONEncoder().encode(note), to: folder(note.id).appendingPathComponent("note.json"))
    }

    func imageData(_ image: SharedNote.Image, of note: SharedNote) throws -> Data {
        try Data(contentsOf: folder(note.id).appendingPathComponent(image.filename), options: .mappedIfSafe)
    }

    func remove(_ id: String) throws {
        try FileManager.default.removeItem(at: folder(id))
    }

    /// 接続を解除したとき。
    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 送る番

    /// 送っている間に止められたときに、番を取り直せるまでの時間。
    static let claimTimeout: TimeInterval = 120

    /// 同じ1件を、アプリと拡張が同時に送らないようにする。取れなければ false。
    /// ロック（flock）は、持ったまま裏で止まるとiOSにアプリを落とされるので使わない。
    func claim(_ id: String, now: Date = Date()) -> Bool {
        let url = folder(id).appendingPathComponent("sending")
        if let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
           now.timeIntervalSince(date) > Self.claimTimeout {
            try? FileManager.default.removeItem(at: url)
        }
        return (try? Data().write(to: url, options: .withoutOverwriting)) != nil
    }

    /// まだ送っている最中だと知らせる。
    func renewClaim(_ id: String) {
        let url = folder(id).appendingPathComponent("sending")
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    func releaseClaim(_ id: String) {
        try? FileManager.default.removeItem(at: folder(id).appendingPathComponent("sending"))
    }

    // MARK: -

    private func folder(_ id: String) -> URL { inboxURL.appendingPathComponent(id, isDirectory: true) }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}
