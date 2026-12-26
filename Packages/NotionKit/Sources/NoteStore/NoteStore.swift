import Foundation
import NotionKit

/// 端末に保存したノート（SQLite）。一覧も全文も、ここから読んで表示する（仕様4.8）。
///
/// - pages：ページの一覧と、本文を取ったときの `last_edited_time`（差分同期に使う）
/// - blocks：本文のブロックを、Notionが返したJSONのまま保存（親と順番つき）
/// - data_sources：タグのチップと色を出すためのスキーマ
public actor NoteStore {
    static let schemaVersion = 9

    let db: SQLiteConnection
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    /// 一覧の＋で作り、まだ画面を閉じていないノート（仮のID）。何か書くまでは作成を送らない（空なら作らないため）。
    /// アプリを終了したら忘れる。
    var heldNewPages: Set<String> = []
    /// 前にアプリが終了したとき、まだNotionに作っていなかったノート（仮のID）。
    /// 画面を閉じたときの片付けが済んでいないかもしれないので、最初に使うときに `finishLeftNotes` で済ませる。
    var leftNewPages: Set<String>
    /// いま送っている操作。同時に2か所から送らない（同じページやブロックが2つできないように）。
    var sendingSeq: Int?
    /// 全文画面でキーボードを出して書いているノート。
    var editingPageID: String?
    /// 書いている間に競合が見つかったノート。キーボードを閉じるまで送るのを待つ（docs/editing.md 3.4）。
    var deferredPages: Set<String> = []

    /// - Parameter url: SQLiteのファイル。親フォルダーは作る。
    public init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        db = try SQLiteConnection(path: url.path)
        try Self.migrate(db)
        leftNewPages = try Self.unsentNewPages(db)
    }

    private static func migrate(_ db: SQLiteConnection) throws {
        try migrateVersions(db)
        try addBodyUnsettledColumn(db)
    }

    private static func migrateVersions(_ db: SQLiteConnection) throws {
        let version = try db.userVersion
        guard version < schemaVersion else { return }
        if version < 1 { try migrateToV1(db) }
        if version < 2 { try migrateToV2(db) }
        if version < 3 { try migrateToV3(db) }
        if version < 5 { try migrateToV5(db) }
        if version < 6 { try migrateToV6(db) }
        // V4（M8のブロック）、V7（段組み）、V8（日付）、V9（カードの長さ）は、どれも冒頭と検索用の文字列の作り直し
        if version < 9 { try rebuildSummaries(db) }
        try db.execute("PRAGMA user_version = \(schemaVersion)")
    }

    /// 本文を取ったあとも、`last_edited_time` が変わらないまま編集されうるページの印（issue #56）。
    /// 版の番号ではなく列があるかで判断する（冒頭の作り直しで番号を上げる変更と、順番に左右されないように）。
    private static func addBodyUnsettledColumn(_ db: SQLiteConnection) throws {
        let column = try db.prepare("SELECT 1 FROM pragma_table_info('pages') WHERE name = 'body_unsettled'")
        guard try !column.step() else { return }
        try db.transaction {
            try db.execute("ALTER TABLE pages ADD COLUMN body_unsettled INTEGER NOT NULL DEFAULT 0")
            // すでに届いていない編集があるかもしれないので、アプリの同期ができた日（2026-12-19 UTC）から後に
            // 編集されたページは一度だけ取り直す。それより前に編集されたページでは起きない。
            try db.execute("UPDATE pages SET body_unsettled = 1 WHERE last_edited_time >= 1797638400")
        }
    }

    /// 新しいノート（M11）：端末で振った仮のIDから、Notionで振られた本当のIDへの対応。
    /// 開いたままの全文画面や、送る途中に書いた分が、付け替えのあとも同じノート・行を指せるようにする。
    private static func migrateToV6(_ db: SQLiteConnection) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS id_aliases (
            old_id TEXT PRIMARY KEY,
            new_id TEXT NOT NULL
        );
        """)
    }

    /// 入力・編集（M9）：送信待ちの編集と、Notionを優先して送らなかった自分の文章（docs/editing.md 3章）。
    private static func migrateToV5(_ db: SQLiteConnection) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS pending_edits (
            seq INTEGER PRIMARY KEY,
            page_id TEXT NOT NULL,
            block_id TEXT,
            payload BLOB NOT NULL,
            last_error TEXT
        );
        CREATE INDEX IF NOT EXISTS pending_edits_by_page ON pending_edits (page_id);
        CREATE TABLE IF NOT EXISTS kept_edits (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            page_id TEXT NOT NULL,
            label TEXT NOT NULL,
            mine TEXT NOT NULL,
            notion TEXT NOT NULL,
            created_at REAL NOT NULL
        );
        """)
    }

    /// 読めるブロックを増やしたとき（M8のトグル・コールアウト・表・画像、issue #44の段組み）に使う。
    /// 本文はJSONのまま保存してあるので、取り直さずにカードの冒頭と検索用の文字列だけ作り直す。
    private static func rebuildSummaries(_ db: SQLiteConnection) throws {
        let pages = try db.prepare("SELECT id FROM pages WHERE body_edited_time IS NOT NULL")
        var ids: [String] = []
        while try pages.step() { ids.append(pages.text(0)) }
        guard !ids.isEmpty else { return }

        let blocks = try db.prepare("SELECT parent_id, json FROM blocks WHERE page_id = ? ORDER BY position")
        let update = try db.prepare("UPDATE pages SET preview = ?, body_text = ? WHERE id = ?")
        let encoder = JSONEncoder()
        try db.transaction {
            for id in ids {
                try blocks.bind(.text(id))
                var rows: [(parentID: String, block: Block)] = []
                while try blocks.step() {
                    guard let block = try? Block.decode(json: blocks.blob(1)) else { continue }
                    rows.append((blocks.text(0), block))
                }
                let topLevel = BodySummary.topLevel(pageID: id, rows: rows)
                try update.run(
                    .blob(try encoder.encode(BodySummary.preview(of: topLevel))),
                    .text(BodySummary.searchText(of: rows.map(\.block))),
                    .text(id)
                )
            }
            // 検索の索引も作り直す
            try db.execute("""
            DELETE FROM notes_fts;
            INSERT INTO notes_fts (rowid, title, body) SELECT rowid, title, COALESCE(body_text, '') FROM pages;
            """)
        }
    }

    /// 検索用の全文索引（M7）。trigramで日本語も部分一致で探せる。行は pages の rowid とそろえる。
    private static func migrateToV3(_ db: SQLiteConnection) throws {
        try db.execute("""
        CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(title, body, tokenize = 'trigram');
        INSERT INTO notes_fts (rowid, title, body) SELECT rowid, title, COALESCE(body_text, '') FROM pages;
        """)
    }

    /// 送信待ちのチェックと、全文に出すお知らせ（M5）。
    private static func migrateToV2(_ db: SQLiteConnection) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS pending_checks (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            block_id TEXT NOT NULL UNIQUE,
            page_id TEXT NOT NULL,
            checked INTEGER NOT NULL,
            before_json BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS notices (
            page_id TEXT PRIMARY KEY,
            message TEXT NOT NULL
        );
        """)
    }

    private static func migrateToV1(_ db: SQLiteConnection) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS data_sources (
            id TEXT PRIMARY KEY,
            snapshot BLOB NOT NULL,
            total_count INTEGER NOT NULL DEFAULT 0,
            last_synced_at REAL
        );
        CREATE TABLE IF NOT EXISTS pages (
            id TEXT PRIMARY KEY,
            data_source_id TEXT NOT NULL,
            title TEXT NOT NULL,
            url TEXT NOT NULL,
            created_time REAL NOT NULL,
            last_edited_time REAL NOT NULL,
            multi_selects BLOB NOT NULL,
            body_edited_time REAL,
            preview BLOB,
            body_text TEXT
        );
        CREATE INDEX IF NOT EXISTS pages_by_source ON pages (data_source_id, last_edited_time DESC);
        CREATE TABLE IF NOT EXISTS blocks (
            page_id TEXT NOT NULL,
            id TEXT NOT NULL,
            parent_id TEXT NOT NULL,
            position INTEGER NOT NULL,
            json BLOB NOT NULL,
            PRIMARY KEY (page_id, id)
        );
        CREATE INDEX IF NOT EXISTS blocks_by_parent ON blocks (page_id, parent_id, position);
        """)
    }

    // MARK: - データソース

    public func saveSnapshot(_ snapshot: DataSourceSnapshot) throws {
        try db.prepare("""
        INSERT INTO data_sources (id, snapshot) VALUES (?, ?)
        ON CONFLICT (id) DO UPDATE SET snapshot = excluded.snapshot
        """).run(.text(snapshot.id), .blob(try encoder.encode(snapshot)))
    }

    public func snapshot(dataSourceID: String) throws -> DataSourceSnapshot? {
        let statement = try db.prepare("SELECT snapshot FROM data_sources WHERE id = ?")
        try statement.bind(.text(dataSourceID))
        guard try statement.step() else { return nil }
        return try decoder.decode(DataSourceSnapshot.self, from: statement.blob(0))
    }

    /// ページの一覧を取り終えたことを記録する。
    public func markListed(dataSourceID: String, totalCount: Int, at date: Date) throws {
        try db.prepare("UPDATE data_sources SET total_count = ?, last_synced_at = ? WHERE id = ?")
            .run(.int(totalCount), .date(date), .text(dataSourceID))
    }

    public func status(dataSourceID: String) throws -> SyncStatus {
        let source = try db.prepare("SELECT total_count, last_synced_at FROM data_sources WHERE id = ?")
        try source.bind(.text(dataSourceID))
        guard try source.step() else { return .empty }
        let total = source.int(0)
        let lastSynced = source.isNull(1) ? nil : Date(timeIntervalSince1970: source.double(1))

        let stored = try db.prepare("""
        SELECT COUNT(*) FROM pages WHERE data_source_id = ? AND body_edited_time = last_edited_time
        """)
        try stored.bind(.text(dataSourceID))
        _ = try stored.step()
        return SyncStatus(totalCount: total, storedCount: stored.int(0), lastSyncedAt: lastSynced)
    }

    // MARK: - ページ

    /// ページの一覧を保存する。本文の列はそのまま残す（変わったかは `last_edited_time` で判断する）。
    public func upsertPages(_ pages: [NotionPage], dataSourceID: String) throws {
        let statement = try db.prepare("""
        INSERT INTO pages (id, data_source_id, title, url, created_time, last_edited_time, multi_selects)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET
            data_source_id = excluded.data_source_id,
            title = excluded.title,
            url = excluded.url,
            created_time = excluded.created_time,
            last_edited_time = excluded.last_edited_time,
            multi_selects = excluded.multi_selects
        """)
        let currentTitle = try db.prepare("SELECT title FROM pages WHERE id = ?")
        // 送れていない編集があるページは、端末の内容を残す（送り終えたら次の同期で取り直す）
        let editing = try pageIDsKeepingLocalContent()
        try db.transaction {
            for page in pages where !page.inTrash && !editing.contains(page.id) {
                try currentTitle.bind(.text(page.id))
                let needsIndex = try !currentTitle.step() || currentTitle.text(0) != page.title
                try statement.run(
                    .text(page.id),
                    .text(dataSourceID),
                    .text(page.title),
                    .text(page.url),
                    .date(page.createdTime),
                    .date(page.lastEditedTime),
                    .blob(try encoder.encode(page.multiSelectsByPropertyID))
                )
                if needsIndex { try reindex(pageID: page.id) }
            }
        }
    }

    /// 1ページ分の検索の索引を作り直す。
    func reindex(pageID: String) throws {
        try db.prepare("DELETE FROM notes_fts WHERE rowid = (SELECT rowid FROM pages WHERE id = ?)").run(.text(pageID))
        try db.prepare("""
        INSERT INTO notes_fts (rowid, title, body) SELECT rowid, title, COALESCE(body_text, '') FROM pages WHERE id = ?
        """).run(.text(pageID))
    }

    /// 一覧に無かったページ（Notionで消された・ゴミ箱に入れられた）を端末から消す。消した数を返す。
    /// - Parameter listedAt: 一覧を取り始めた時刻。その直前からあとに作ったページは、一覧に間に合っていないだけなので消さない。
    @discardableResult
    public func deletePages(dataSourceID: String, keeping ids: Set<String>, listedAt: Date? = nil) throws -> Int {
        // Notionの日時は分単位なので、余裕を見る
        let newest = listedAt?.addingTimeInterval(-120)
        let editing = try editingPageID.map(resolvedID)
        let existing = try db.prepare("SELECT id, created_time FROM pages WHERE data_source_id = ?")
        try existing.bind(.text(dataSourceID))
        var removed: [String] = []
        while try existing.step() {
            let id = existing.text(0)
            // 端末で作ってまだNotionに送っていないページは残す
            if ids.contains(id) || PendingEdit.isLocalID(id) || id == editing { continue }
            if let newest, Date(timeIntervalSince1970: existing.double(1)) >= newest { continue }
            removed.append(id)
        }
        guard !removed.isEmpty else { return 0 }
        let deletePage = try db.prepare("DELETE FROM pages WHERE id = ?")
        let deleteBlocks = try db.prepare("DELETE FROM blocks WHERE page_id = ?")
        try db.transaction {
            for id in removed {
                try deleteBlocks.run(.text(id))
                try db.prepare("DELETE FROM notes_fts WHERE rowid = (SELECT rowid FROM pages WHERE id = ?)").run(.text(id))
                try deletePage.run(.text(id))
            }
        }
        return removed.count
    }

    /// `last_edited_time` は分単位なので、その1分が過ぎるまでは、編集されても値が変わらない。
    /// 端末とNotionの時計のずれも考えて余裕を見る。
    static let editedTimeSettlesAfter: TimeInterval = 120

    /// 本文を取り直す必要があるページ（日時が変わったか、取ったのが編集の直後だったもの）。最終更新が新しい順（新しいものから開けるようにする）。
    public func pagesNeedingBody(dataSourceID: String) throws -> [(id: String, lastEditedTime: Date)] {
        let statement = try db.prepare("""
        SELECT id, last_edited_time FROM pages
        WHERE data_source_id = ? AND (body_edited_time IS NULL OR body_edited_time != last_edited_time OR body_unsettled = 1)
        ORDER BY last_edited_time DESC
        """)
        try statement.bind(.text(dataSourceID))
        let editing = try pageIDsKeepingLocalContent()
        var result: [(id: String, lastEditedTime: Date)] = []
        while try statement.step() {
            // 送れていない編集があるページは、取り直すと書いたものが消えるので後回し
            if editing.contains(statement.text(0)) { continue }
            result.append((id: statement.text(0), lastEditedTime: Date(timeIntervalSince1970: statement.double(1))))
        }
        return result
    }

    /// 1ページ分の本文を入れ替える。
    /// - Parameter editedTime: 一覧を取ったときの、このページの `last_edited_time`。
    ///   取っている間に端末で書き換えていたら、書いたものが消えないよう保存しない（次の同期で取り直す）。
    /// - Parameter fetchedAt: 本文を取り始めた時刻。編集の直後なら、次の同期でもう一度取る。
    public func saveBody(pageID: String, editedTime: Date, fetchedAt: Date, blocks: [BlockRow]) throws {
        guard try !pageIDsKeepingLocalContent().contains(pageID) else { return }
        let current = try db.prepare("SELECT last_edited_time FROM pages WHERE id = ?")
        try current.bind(.text(pageID))
        if try current.step(), abs(current.double(0) - editedTime.timeIntervalSince1970) > 0.001 { return }

        let rows = blocks
            .sorted { $0.position < $1.position }
            .compactMap { row in (try? Block.decode(json: row.json)).map { (parentID: row.parentID, block: $0) } }
        let topLevel = BodySummary.topLevel(pageID: pageID, rows: rows)
        let all = blocks.compactMap { try? Block.decode(json: $0.json) }
        let preview = BodySummary.preview(of: topLevel)
        let searchText = BodySummary.searchText(of: all)

        let deleteBlocks = try db.prepare("DELETE FROM blocks WHERE page_id = ?")
        let insertBlock = try db.prepare("""
        INSERT OR REPLACE INTO blocks (page_id, id, parent_id, position, json) VALUES (?, ?, ?, ?, ?)
        """)
        let updatePage = try db.prepare("""
        UPDATE pages SET body_edited_time = ?, body_unsettled = ?, preview = ?, body_text = ? WHERE id = ?
        """)
        let isUnsettled = fetchedAt < editedTime.addingTimeInterval(Self.editedTimeSettlesAfter)
        let previewData = try encoder.encode(preview)
        try db.transaction {
            try deleteBlocks.run(.text(pageID))
            for row in blocks {
                try insertBlock.run(.text(pageID), .text(row.id), .text(row.parentID), .int(row.position), .blob(row.json))
            }
            try updatePage.run(.date(editedTime), .int(isUnsettled ? 1 : 0), .blob(previewData), .text(searchText), .text(pageID))
            try reindex(pageID: pageID)
        }
        // 送れていないチェックがあれば、取り直した本文の上にもう一度のせる
        let pending = try pendingChecks().filter { $0.pageID == pageID }
        if !pending.isEmpty {
            for check in pending {
                try setLocalChecked(pageID: pageID, blockID: check.blockID, checked: check.checked)
            }
            try recomputePreview(pageID: pageID)
        }
    }

    // MARK: - 読む

    /// 端末にあるすべてのページのID（保存した画像の片付けに使う）。
    public func allPageIDs() throws -> Set<String> {
        let statement = try db.prepare("SELECT id FROM pages")
        var ids: Set<String> = []
        while try statement.step() { ids.insert(statement.text(0)) }
        return ids
    }

    /// カード一覧。最終更新の新しい順。
    public func notes(dataSourceID: String) throws -> [NoteSummary] {
        finishLeftNotes()
        let statement = try db.prepare("""
        SELECT \(Self.summaryColumns)
        FROM pages WHERE data_source_id = ?
        ORDER BY last_edited_time DESC
        """)
        try statement.bind(.text(dataSourceID))
        var notes: [NoteSummary] = []
        while try statement.step() {
            notes.append(summary(statement))
        }
        return notes
    }

    private static let summaryColumns =
        "pages.id, pages.title, pages.url, pages.created_time, pages.last_edited_time, pages.multi_selects, pages.preview, pages.body_edited_time"

    private func summary(_ statement: SQLiteConnection.Statement) -> NoteSummary {
        let preview = statement.isNull(6)
            ? []
            : (try? decoder.decode([PreviewLine].self, from: statement.blob(6))) ?? []
        return NoteSummary(
            id: statement.text(0),
            title: statement.text(1),
            url: URL(string: statement.text(2)),
            createdTime: Date(timeIntervalSince1970: statement.double(3)),
            lastEditedTime: Date(timeIntervalSince1970: statement.double(4)),
            multiSelects: (try? decoder.decode([String: [SelectOption]].self, from: statement.blob(5))) ?? [:],
            preview: preview,
            isBodyStored: !statement.isNull(7)
        )
    }

    // MARK: - 検索（仕様4.10）

    /// 今のDBのタイトルと本文を探す。空白で区切った語をすべて含むノートを、最終更新の新しい順に。
    /// 3文字以上の語だけなら全文索引（trigram）、2文字以下の語があれば LIKE で探す。
    public func search(dataSourceID: String, query: String, limit: Int = 200) throws -> [SearchResult] {
        let terms = SearchQuery.terms(query)
        guard !terms.isEmpty else { return [] }

        let statement: SQLiteConnection.Statement
        if terms.allSatisfy({ $0.count >= 3 }) {
            statement = try db.prepare("""
            SELECT \(Self.summaryColumns), pages.body_text
            FROM notes_fts JOIN pages ON pages.rowid = notes_fts.rowid
            WHERE notes_fts MATCH ? AND pages.data_source_id = ?
            ORDER BY pages.last_edited_time DESC LIMIT ?
            """)
            try statement.bind(.text(SearchQuery.ftsExpression(terms)), .text(dataSourceID), .int(limit))
        } else {
            let conditions = terms.map { _ in "(pages.title LIKE ? ESCAPE '\\' OR pages.body_text LIKE ? ESCAPE '\\')" }
            statement = try db.prepare("""
            SELECT \(Self.summaryColumns), pages.body_text
            FROM pages
            WHERE pages.data_source_id = ? AND \(conditions.joined(separator: " AND "))
            ORDER BY pages.last_edited_time DESC LIMIT ?
            """)
            var values: [SQLValue] = [.text(dataSourceID)]
            for term in terms {
                let pattern = SearchQuery.likePattern(term)
                values += [.text(pattern), .text(pattern)]
            }
            values.append(.int(limit))
            try statement.bind(values)
        }

        var results: [SearchResult] = []
        while try statement.step() {
            let body = statement.isNull(8) ? "" : statement.text(8)
            results.append(SearchResult(note: summary(statement), snippet: SearchQuery.snippet(in: body, terms: terms)))
        }
        return results
    }

    /// 1ページの本文（子ブロックつき）。保存していなければ空。
    public func blocks(pageID rawPageID: String) throws -> [StoredBlock] {
        let pageID = try resolvedID(rawPageID)
        let statement = try db.prepare("""
        SELECT id, parent_id, json FROM blocks WHERE page_id = ? ORDER BY position
        """)
        try statement.bind(.text(pageID))
        var byParent: [String: [Block]] = [:]
        while try statement.step() {
            guard let block = try? Block.decode(json: statement.blob(2)) else { continue }
            byParent[statement.text(1), default: []].append(block)
        }
        func build(_ parentID: String, depth: Int) -> [StoredBlock] {
            // 念のため深さに上限をつける（循環していても止まるように）
            guard depth < 32 else { return [] }
            return (byParent[parentID] ?? []).map { block in
                StoredBlock(block: block, children: build(block.id, depth: depth + 1))
            }
        }
        return build(pageID, depth: 0)
    }

    // MARK: - チェック（仕様4.7・4.8.1）

    /// 全文でToDoをタップしたとき。端末の本文をすぐ変え、送信待ちに入れる。
    /// 同じブロックへの操作が続いたら最後の1件だけ残し、変える前の内容は最初のものを残す。
    /// 元の状態に戻したら送信待ちから外す。
    public func toggleCheck(pageID rawPageID: String, blockID rawBlockID: String, checked: Bool) throws {
        let pageID = try resolvedID(rawPageID)
        let blockID = try resolvedID(rawBlockID)
        // 書き換えや追加が送信待ちのブロックは、その編集にチェックもまとめる（送る順番が前後しないように）
        if try hasPendingEdit(blockID: blockID), var block = try editableBlock(pageID: pageID, blockID: blockID) {
            block.checked = checked
            try updateBlock(pageID: pageID, blockID: blockID, to: block)
            return
        }
        guard let currentJSON = try blockJSON(pageID: pageID, blockID: blockID) else { return }
        let existing = try db.prepare("SELECT before_json FROM pending_checks WHERE block_id = ?")
        try existing.bind(.text(blockID))
        let before: Data = try existing.step() ? existing.blob(0) : currentJSON
        let beforeChecked = (try? Block.decode(json: before)).flatMap(Self.checkedValue) ?? !checked

        try db.transaction {
            if beforeChecked == checked {
                try db.prepare("DELETE FROM pending_checks WHERE block_id = ?").run(.text(blockID))
            } else {
                try db.prepare("""
                INSERT INTO pending_checks (block_id, page_id, checked, before_json) VALUES (?, ?, ?, ?)
                ON CONFLICT (block_id) DO UPDATE SET checked = excluded.checked
                """).run(.text(blockID), .text(pageID), .int(checked ? 1 : 0), .blob(before))
            }
            try setLocalChecked(pageID: pageID, blockID: blockID, checked: checked)
        }
        try recomputePreview(pageID: pageID)
    }

    /// 送信待ち（古い順）。
    public func pendingChecks() throws -> [PendingCheck] {
        let statement = try db.prepare("SELECT block_id, page_id, checked, before_json FROM pending_checks ORDER BY seq")
        var result: [PendingCheck] = []
        while try statement.step() {
            result.append(PendingCheck(
                blockID: statement.text(0),
                pageID: statement.text(1),
                checked: statement.int(2) != 0,
                before: statement.blob(3)
            ))
        }
        return result
    }

    /// あるページで送信待ちのブロック（「送信待ち」の印に使う）。
    public func pendingBlockIDs(pageID rawPageID: String) throws -> Set<String> {
        let pageID = try resolvedID(rawPageID)
        let statement = try db.prepare("SELECT block_id FROM pending_checks WHERE page_id = ?")
        try statement.bind(.text(pageID))
        var ids = Set<String>()
        while try statement.step() { ids.insert(statement.text(0)) }
        return ids
    }

    /// 送信待ちの1件を片付ける。
    /// - Parameters:
    ///   - remoteJSON: Notionの今のブロック。あれば端末の本文をこれに合わせる。
    ///   - notice: 全文に出すお知らせ。
    ///   - refetchPage: 本文を次の同期で取り直す（ブロックが消えていたとき）。
    public func resolvePending(_ check: PendingCheck, remoteJSON: Data?, notice: String?, refetchPage: Bool) throws {
        try db.transaction {
            try db.prepare("DELETE FROM pending_checks WHERE block_id = ?").run(.text(check.blockID))
            if let remoteJSON {
                try db.prepare("UPDATE blocks SET json = ? WHERE page_id = ? AND id = ?")
                    .run(.blob(remoteJSON), .text(check.pageID), .text(check.blockID))
            }
            if refetchPage {
                try db.prepare("UPDATE pages SET body_edited_time = NULL WHERE id = ?").run(.text(check.pageID))
            }
            if let notice {
                try db.prepare("""
                INSERT INTO notices (page_id, message) VALUES (?, ?)
                ON CONFLICT (page_id) DO UPDATE SET message = excluded.message
                """).run(.text(check.pageID), .text(notice))
            }
        }
        try recomputePreview(pageID: check.pageID)
    }

    public func notice(pageID rawPageID: String) throws -> String? {
        let pageID = try resolvedID(rawPageID)
        let statement = try db.prepare("SELECT message FROM notices WHERE page_id = ?")
        try statement.bind(.text(pageID))
        return try statement.step() ? statement.text(0) : nil
    }

    /// Notionの内容に合わせた知らせがあるページ（一覧の「Notionに合わせました」：issue #25）。
    public func pageIDsWithNotices() throws -> Set<String> {
        let statement = try db.prepare("SELECT page_id FROM notices")
        var ids = Set<String>()
        while try statement.step() { ids.insert(statement.text(0)) }
        return ids
    }

    public func clearNotice(pageID rawPageID: String) throws {
        let pageID = try resolvedID(rawPageID)
        try db.prepare("DELETE FROM notices WHERE page_id = ?").run(.text(pageID))
    }

    func blockJSON(pageID: String, blockID: String) throws -> Data? {
        let statement = try db.prepare("SELECT json FROM blocks WHERE page_id = ? AND id = ?")
        try statement.bind(.text(pageID), .text(blockID))
        return try statement.step() ? statement.blob(0) : nil
    }

    private func setLocalChecked(pageID: String, blockID: String, checked: Bool) throws {
        guard let json = try blockJSON(pageID: pageID, blockID: blockID) else { return }
        try db.prepare("UPDATE blocks SET json = ? WHERE page_id = ? AND id = ?")
            .run(.blob(try Self.settingChecked(json, checked)), .text(pageID), .text(blockID))
    }

    /// カードの冒頭を作り直す（チェックの状態が変わったとき）。
    func recomputePreview(pageID: String) throws {
        let statement = try db.prepare("SELECT parent_id, json FROM blocks WHERE page_id = ? ORDER BY position")
        try statement.bind(.text(pageID))
        var rows: [(parentID: String, block: Block)] = []
        while try statement.step() {
            if let block = try? Block.decode(json: statement.blob(1)) { rows.append((statement.text(0), block)) }
        }
        let topLevel = BodySummary.topLevel(pageID: pageID, rows: rows)
        try db.prepare("UPDATE pages SET preview = ? WHERE id = ?")
            .run(.blob(try encoder.encode(BodySummary.preview(of: topLevel))), .text(pageID))
    }

    static func checkedValue(_ block: Block) -> Bool? {
        if case let .toDo(toDo) = block.content { return toDo.checked }
        return nil
    }

    /// ToDoブロックのJSONの `to_do.checked` を書き換える。
    static func settingChecked(_ json: Data, _ checked: Bool) throws -> Data {
        guard var object = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              var toDo = object["to_do"] as? [String: Any]
        else { return json }
        toDo["checked"] = checked
        object["to_do"] = toDo
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    // MARK: - 消す

    /// DBをアプリから外したとき。
    public func deleteDataSource(_ dataSourceID: String) throws {
        try db.transaction {
            try db.prepare("DELETE FROM notes_fts WHERE rowid IN (SELECT rowid FROM pages WHERE data_source_id = ?)")
                .run(.text(dataSourceID))
            for table in ["blocks", "pending_checks", "notices", "pending_edits", "kept_edits"] {
                try db.prepare("DELETE FROM \(table) WHERE page_id IN (SELECT id FROM pages WHERE data_source_id = ?)")
                    .run(.text(dataSourceID))
            }
            try db.prepare("DELETE FROM pages WHERE data_source_id = ?").run(.text(dataSourceID))
            try db.prepare("DELETE FROM data_sources WHERE id = ?").run(.text(dataSourceID))
        }
    }

    /// 接続を解除したとき。
    public func deleteAll() throws {
        try db.execute("""
        DELETE FROM blocks; DELETE FROM pages; DELETE FROM data_sources;
        DELETE FROM pending_checks; DELETE FROM notices; DELETE FROM notes_fts;
        DELETE FROM pending_edits; DELETE FROM kept_edits; DELETE FROM id_aliases;
        """)
    }
}

/// 保存する1ブロック。
public struct BlockRow: Equatable, Sendable {
    public let id: String
    /// 親ブロックのID。いちばん上のブロックはページのID。
    public let parentID: String
    /// 親の中での順番。
    public let position: Int
    /// Notionが返したJSON。
    public let json: Data

    public init(id: String, parentID: String, position: Int, json: Data) {
        self.id = id
        self.parentID = parentID
        self.position = position
        self.json = json
    }
}
