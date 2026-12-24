import NoteStore
import NotionKit
import SwiftUI
import XCTest
@testable import NotionCard

/// 見た目を確かめるための一時的なテスト（mainには入れない）
@MainActor
final class ScreenProbe: XCTestCase {
    func testShots() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let transport = StubTransport()
        let names = ["料理", "筋トレ", "買い物", "旅行", "読書メモ", "仕事", "英語", "とても長い名前のタグをつけたときの見え方を確かめるためのタグです", "音楽", "映画", "健康", "家計"]
        let colors = ["blue", "green", "orange", "purple", "red", "yellow", "pink", "brown", "gray", "default", "blue", "green"]
        let options = zip(names, colors).enumerated().map { #"{"id":"o\#($0.offset)","name":"\#($0.element.0)","color":"\#($0.element.1)"}"# }
        let property = #""タグ":{"id":"tag","name":"タグ","type":"multi_select","multi_select":{"options":[\#(options.joined(separator: ","))]}}"#
        func page(_ i: Int) -> String {
            #"{"object":"page","id":"p\#(i)","created_time":"2026-12-\#(10 + i)T00:00:00.000Z","last_edited_time":"2026-12-\#(24 - i)T00:00:00.000Z","in_trash":false,"url":"https://www.notion.so/p\#(i)","properties":{"名前":{"id":"title","type":"title","title":[\#(Samples.richText("ノート\(i)"))]},"タグ":{"id":"tag","type":"multi_select","multi_select":[\#(options[i])]}}}"#
        }
        for (id, title) in [("ds-1", "ノート"), ("ds-2", "買い物リストと旅行の計画をまとめたとても長い名前のデータベース")] {
            transport.stub("GET", "/v1/data_sources/\(id)", json: Samples.dataSource(id: id, title: title, multiSelects: [property]))
            transport.stub("POST", "/v1/data_sources/\(id)/query", json: #"{"object":"list","results":[\#((0..<8).map(page).joined(separator: ","))],"next_cursor":null,"has_more":false}"#)
        }
        for i in 0..<8 {
            transport.stub("GET", "/v1/blocks/p\(i)/children", json: #"{"object":"list","results":[\#(Samples.paragraph(id: "b\(i)", text: "本文です"))],"next_cursor":null,"has_more":false}"#)
        }
        let tokens = InMemoryTokenStore()
        try tokens.save("x")
        let model = AppModel(
            tokenStore: tokens, settingsStore: InMemorySettingsStore(),
            noteStore: try NoteStore(url: directory.appendingPathComponent("n.sqlite")),
            imageCache: ImageCache(directory: directory.appendingPathComponent("i")), imageTransport: transport
        ) { NotionClient(tokenProvider: $0, transport: transport, rateLimiter: RateLimiter(minimumInterval: .zero), sleep: { _ in }) }
        try await model.addDatabase(dataSourceID: "ds-1")
        await model.syncNow(dataSourceID: "ds-1")
        try await show(HomeView().environment(model), "home")
        try model.setNoteSort(.created, for: "ds-1")
        try model.setTagSort(.recent, for: "ds-1")
        try model.setSelectedTag("旅行", for: "ds-1")
        try model.setSelectedTag("買い物", for: "ds-1")
        try model.setSelectedTag(nil, for: "ds-1")
        try await show(HomeView().environment(model), "home-created-recent")
        let options2 = NoteListLogic.tagOptions(snapshot: model.snapshot, propertyID: "tag", notes: model.notes)
        let sheet = TagListSheet(options: options2, counts: NoteListLogic.tagCounts(model.notes, propertyID: "tag"), totalCount: 8, selected: "買い物") { _ in }
        try model.setCardLayout(.stack, for: "ds-1")
        try await show(HomeView().environment(model), "home-stack")
        try model.setCardLayout(.grid, for: "ds-1")
        try await show(SettingsSheet(dataSourceID: "ds-1").environment(model), "settings-sheet")
        let note = try XCTUnwrap(model.notes.first)
        try await show(NavigationStack { NoteDetailView(note: note, tagPropertyID: "tag") }.environment(model).environment(NetworkMonitor()), "detail")
        model.rememberSearch("本文")
        try await show(NavigationStack { SearchView(dataSourceID: "ds-1", tagPropertyID: "tag") }.environment(model), "search")
        try await show(Text(SearchHighlight.attributed("牛乳とパンの本文です", query: "本文 牛乳")), "highlight")
        try await show(Text(RichTextRenderer.dateText(DateMention(start: "2026-12-25"), font: .body) + RichTextRenderer.userText("@山田", font: .body) + AttributedString("に渡す")), "mention")
        try await show(sheet, "tags-light")
        try await show(sheet.preferredColorScheme(.dark), "tags-dark", dark: true)
        try await show(NavigationStack { DatabaseSettingsView(dataSourceID: "ds-1") }.environment(model), "settings")
        try await model.addDatabase(dataSourceID: "ds-2")
        await model.syncNow(dataSourceID: "ds-2")
        try await show(HomeView().environment(model), "home-long-title")
        try await show(DatabaseSwitcherSheet().environment(model), "switcher")
        try await show(NavigationStack { DatabaseSettingsView(dataSourceID: "ds-2") }.environment(model), "settings-long")
    }

    private func show(_ view: some View, _ name: String, dark: Bool = false) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(2))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let out = URL(fileURLWithPath: "/tmp/shots")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")-\(name).png"))
        window.isHidden = true
    }
}
