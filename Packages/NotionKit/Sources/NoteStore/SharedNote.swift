import Foundation

/// ほかのアプリの共有ボタンから受け取った1件（docs/editing.md 2.11）。
public struct SharedNote: Codable, Equatable, Sendable, Identifiable {
    /// 入れる先。
    public enum Destination: Codable, Equatable, Sendable {
        case newNote
        /// 今あるノートの末尾。
        case existing(pageID: String, title: String)
    }

    public struct Image: Codable, Equatable, Sendable {
        public let filename: String
        public let contentType: String

        public init(filename: String, contentType: String) {
            self.filename = filename
            self.contentType = contentType
        }
    }

    public let id: String
    public let createdAt: Date
    /// 新しいノートを作るデータベース。
    public let dataSourceID: String
    public let destination: Destination
    public let tagPropertyID: String?
    public let tags: [String]
    public let content: SharedContent
    public let memo: String
    public let images: [Image]
    /// Notionに書き込み始めた時刻。途中で止まったときに、届いていたかを確かめるために残す。
    public internal(set) var attemptedAt: Date?
    /// Notionに断られた理由。
    public internal(set) var failure: String?

    public init(
        id: String = UUID().uuidString,
        createdAt: Date = Date(),
        dataSourceID: String,
        destination: Destination,
        tagPropertyID: String? = nil,
        tags: [String] = [],
        content: SharedContent,
        memo: String = "",
        images: [Image] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.dataSourceID = dataSourceID
        self.destination = destination
        self.tagPropertyID = tagPropertyID
        self.tags = tags
        self.content = content
        self.memo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        self.images = images
    }

    /// 新しいノートのタイトル。ページの題名、無ければ本文の1行目、写真だけなら撮り込んだ日時。
    public var noteTitle: String {
        if let title = content.title { return title }
        let fallback = NoteStore.fallbackTitle(from: [content.quote ?? "", memo])
        if !fallback.isEmpty { return fallback }
        if let url = content.url { return url.host ?? url.absoluteString }
        return Self.photoTitle(createdAt)
    }

    /// 写真だけのノートのタイトル。
    static func photoTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M/d H:mm"
        return "写真 \(formatter.string(from: date))"
    }

    /// Notionに送る本文。
    /// - Parameters:
    ///   - uploadIDs: 送り終えた画像のID（`images` と同じ順）。
    ///   - isNewNote: 新しいノートなら題名はタイトルに入るので、リンクの文字はURLにする。
    func blocks(uploadIDs: [String], isNewNote: Bool) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        if let quote = content.quote { blocks.append(Self.block("quote", text: quote)) }
        if let url = content.url {
            let text = isNewNote ? url.absoluteString : content.title ?? url.absoluteString
            blocks.append(Self.block("paragraph", text: text, link: url))
        }
        blocks += uploadIDs.map(Self.imageBody)
        let lines = memo.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // 1回で送れるのは100ブロックまで。長いメモは1つの段落にまとめる
        blocks += (lines.count <= 80 ? lines : [lines.joined(separator: "\n")]).map { Self.block("paragraph", text: $0) }
        return blocks
    }

    /// 送り終えた画像を、行として足すときの形。
    static func imageBody(uploadID: String) -> [String: Any] {
        ["object": "block", "type": "image", "image": ["type": "file_upload", "file_upload": ["id": uploadID]] as [String: Any]]
    }

    static func richText(_ text: String, link: URL? = nil) -> [[String: Any]] {
        EditableBlock.chunks(text).map { chunk in
            var content: [String: Any] = ["content": chunk]
            if let link { content["link"] = ["url": link.absoluteString] }
            return ["type": "text", "text": content]
        }
    }

    private static func block(_ type: String, text: String, link: URL? = nil) -> [String: Any] {
        ["object": "block", "type": type, type: ["rich_text": richText(text, link: link)]]
    }
}

/// 共有された文字の中身。アプリによって渡し方が違うので、ここでそろえる。
public struct SharedContent: Codable, Equatable, Sendable {
    /// ページの題名
    public let title: String?
    public let url: URL?
    /// 選んだ文章
    public let quote: String?

    public var isEmpty: Bool { title == nil && url == nil && quote == nil }

    /// - Parameters:
    ///   - pageTitle: Safariのページから読んだ題名。
    ///   - selection: Safariのページで選んでいた文章。
    ///   - text: 共有元のアプリが渡した文章。
    public init(pageTitle: String? = nil, url: URL? = nil, selection: String? = nil, text: String? = nil) {
        var title = Self.trimmed(pageTitle)
        var url = url.flatMap(Self.webURL)
        var text = Self.trimmed(text)
        if url == nil, let candidate = text, let found = URL(string: candidate).flatMap(Self.webURL) {
            // URLを文字として渡すアプリがある
            url = found
            text = nil
        }
        if text == title || text == url?.absoluteString { text = nil }
        if title == nil, url != nil, let candidate = text, candidate.count <= 100, !candidate.contains(where: \.isNewline) {
            // Safariのほかのアプリは、題名を文章として渡す
            title = candidate
            text = nil
        }
        self.title = title.map { String($0.prefix(EditableBlock.maxTextLength / 2)) }
        self.url = url
        quote = Self.trimmed(selection) ?? text
    }

    private static func trimmed(_ text: String?) -> String? {
        let result = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return result.isEmpty ? nil : result
    }

    /// Notionでリンクにできるのは、http(s) の2,000文字まで。
    private static func webURL(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil,
              url.absoluteString.count <= EditableBlock.maxTextLength else { return nil }
        return url
    }
}
