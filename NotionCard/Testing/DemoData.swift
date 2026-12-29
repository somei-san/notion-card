#if DEBUG
import Foundation
import UIKit

/// 画面のテストの見本のデータ。どれも作り物で、本人のノートは入れない。
/// 日付は過ぎた年にする（今年の日付だと、年が変わったときに表示も変わって画像が合わなくなる）。
enum DemoData {
    typealias JSON = DemoNotion.JSON

    static var initialState: JSON {
        let notes = [
            page("curry", "基本のカレー", tags: [料理], edited: "2024-12-18T09:30:00.000Z"),
            page("shopping", "週末の買い物", tags: [買い物], edited: "2024-12-17T03:10:00.000Z"),
            page("meeting", "定例の準備", tags: [仕事], edited: "2024-12-16T00:00:00.000Z"),
            page("books", "読みたい本", tags: [読書], edited: "2024-12-14T12:45:00.000Z"),
            page("trip", "旅行の計画", tags: [], edited: "2024-12-10T08:20:00.000Z"),
            page("toast", "朝のトースト", tags: [料理, 買い物], edited: "2024-12-08T22:05:00.000Z"),
        ]
        let work = [page("minutes", "打ち合わせのメモ", tags: [], edited: "2024-12-12T05:00:00.000Z", source: "work")]
        return [
            "next_id": 0,
            "data_sources": [
                dataSource("notes", "ノート", icon: "📔", ["タグ": [料理, 買い物, 仕事, 読書]]),
                dataSource("work", "仕事メモ", ["種類": [option("minutes", "議事録", "blue")], "状態": [option("done", "済み", "gray")]]),
            ],
            "pages": notes + work,
            "children": children,
        ]
    }

    // MARK: - 中身

    private static let 料理 = option("cooking", "料理", "orange")
    private static let 買い物 = option("shopping", "買い物", "green")
    private static let 仕事 = option("work", "仕事", "blue")
    private static let 読書 = option("reading", "読書", "purple")

    private static var children: [String: [JSON]] {
        [
            "curry": [
                line("curry-intro", "paragraph", "弱火で30分煮込むのがこつ。"),
                line("curry-heading", "heading_2", "材料"),
                line("curry-1", "bulleted_list_item", "玉ねぎ 2個"),
                line("curry-2", "bulleted_list_item", "にんじん 1本"),
                line("curry-3", "bulleted_list_item", "じゃがいも 3個"),
                line("curry-steps", "heading_2", "作り方"),
                line("curry-4", "numbered_list_item", "野菜を切って炒める"),
                line("curry-5", "numbered_list_item", "水を入れて煮込む"),
            ],
            "shopping": [
                toDo("milk", "牛乳"), toDo("egg", "卵"), toDo("bread", "食パン"),
                toDo("soap", "洗剤", checked: true),
            ],
            "meeting": [
                block("meeting-date", "paragraph", ["rich_text": [date("2024-12-20"), text("までに資料を出す")]]),
                block("meeting-bold", "paragraph", ["rich_text": [
                    text("大事なのは"), text("最初の5分", ["bold": true]), text("。"),
                ]]),
                line("meeting-quote", "quote", "結論から話す"),
                block("meeting-callout", "callout", [
                    "rich_text": [text("会議室は3階")], "icon": ["type": "emoji", "emoji": "💡"], "color": "yellow_background",
                ]),
                block("meeting-table", "table", [
                    "table_width": 2, "has_column_header": true, "has_row_header": false,
                ], hasChildren: true),
                block("meeting-code", "code", ["rich_text": [text("let minutes = 5")], "language": "swift", "caption": [JSON]()]),
                block("meeting-divider", "divider", [:]),
                block("meeting-toggle", "toggle", ["rich_text": [text("前回のメモ")], "color": "default"], hasChildren: true),
                block("meeting-image", "image", [
                    "type": "external", "external": ["url": "https://example.com/demo.png"], "caption": [text("会場の写真")],
                ]),
            ],
            "meeting-table": [
                block("meeting-row-1", "table_row", ["cells": [[text("担当")], [text("内容")]]]),
                block("meeting-row-2", "table_row", ["cells": [[text("田中")], [text("進み具合")]]]),
            ],
            "meeting-toggle": [line("meeting-toggle-1", "paragraph", "次は1月")],
            "books": [
                line("books-1", "bulleted_list_item", "星の図鑑"),
                line("books-2", "bulleted_list_item", "はじめての編み物"),
            ],
            "trip": [line("trip-1", "paragraph", "海の近くに泊まって、朝は市場へ行く。帰りに温泉にも寄りたい。")],
            "toast": [line("toast-1", "paragraph", "バターは焼く前にぬる。"), toDo("butter", "バターを買う")],
            "minutes": [
                line("minutes-1", "paragraph", "来月の予定を決めた。"),
                block("minutes-columns", "column_list", [:], hasChildren: true),
            ],
            "minutes-columns": [
                block("minutes-left", "column", [:], hasChildren: true),
                block("minutes-right", "column", [:], hasChildren: true),
            ],
            "minutes-left": [line("minutes-left-1", "bulleted_list_item", "会場を探す")],
            "minutes-right": [line("minutes-right-1", "paragraph", "案内を送る")],
        ]
    }

    // MARK: - 形

    static let annotations: JSON = [
        "bold": false, "italic": false, "strikethrough": false, "underline": false, "code": false, "color": "default",
    ]

    private static func text(_ content: String, _ style: JSON = [:]) -> JSON {
        [
            "type": "text", "text": ["content": content] as JSON, "plain_text": content, "href": NSNull(),
            "annotations": annotations.merging(style) { $1 },
        ]
    }

    private static func date(_ start: String) -> JSON {
        [
            "type": "mention", "mention": ["type": "date", "date": ["start": start] as JSON] as JSON,
            "plain_text": start, "href": NSNull(), "annotations": annotations,
        ]
    }

    static func block(_ id: String, _ type: String, _ content: JSON, hasChildren: Bool = false) -> JSON {
        [
            "object": "block", "id": id, "type": type, "has_children": hasChildren, "in_trash": false,
            "created_time": "2024-12-01T00:00:00.000Z", "last_edited_time": "2024-12-01T00:00:00.000Z",
            type: content,
        ]
    }

    private static func line(_ id: String, _ type: String, _ content: String) -> JSON {
        block(id, type, ["rich_text": [text(content)], "color": "default"])
    }

    private static func toDo(_ id: String, _ content: String, checked: Bool = false) -> JSON {
        block(id, "to_do", ["rich_text": [text(content)], "checked": checked, "color": "default"])
    }

    private static func option(_ id: String, _ name: String, _ color: String) -> JSON {
        ["id": id, "name": name, "color": color]
    }

    private static func dataSource(_ id: String, _ title: String, icon: String? = nil, _ tags: [String: [JSON]]) -> JSON {
        var properties: JSON = ["名前": ["id": "title", "name": "名前", "type": "title", "title": JSON()] as JSON]
        for (name, options) in tags {
            properties[name] = [
                "id": "tag-\(name)", "name": name, "type": "multi_select", "multi_select": ["options": options],
            ] as JSON
        }
        return [
            "object": "data_source", "id": id, "title": [text(title)], "properties": properties,
            "parent": ["type": "database_id", "database_id": "database-\(id)"],
            "icon": icon.map { ["type": "emoji", "emoji": $0] as Any } ?? NSNull(),
        ]
    }

    private static func page(_ id: String, _ title: String, tags: [JSON], edited: String, source: String = "notes") -> JSON {
        var properties: JSON = ["名前": ["id": "title", "type": "title", "title": [text(title)]] as JSON]
        for name in source == "notes" ? ["タグ"] : ["種類", "状態"] {
            properties[name] = ["id": "tag-\(name)", "type": "multi_select", "multi_select": tags] as JSON
        }
        return [
            "object": "page", "id": id, "url": "https://www.notion.so/\(id)", "in_trash": false,
            "created_time": "2024-12-01T00:00:00.000Z", "last_edited_time": edited,
            "parent": ["type": "data_source_id", "data_source_id": source], "properties": properties,
        ]
    }

    /// 画像ブロックの見本：空と地面だけの絵。
    static func imagePNG() -> Data {
        let size = CGSize(width: 300, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(red: 0.6, green: 0.8, blue: 0.95, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.45, green: 0.65, blue: 0.4, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 110, width: 300, height: 50))
        }
    }
}
#endif
