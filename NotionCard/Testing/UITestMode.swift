#if DEBUG
import Foundation
import NoteStore
import NotionKit
import SwiftUI
import UIKit

/// 画面のテスト（NotionCardUITests）用の起動。
///
/// 起動引数 `-uiTesting` があるときだけ、見本のデータを持つ偽のNotion（`DemoNotion`）につなぐ。
/// 本物のNotion・Keychain・保存済みのノートには触らない。リリースのビルドには入らない。
/// 保存先はテストが渡すフォルダーで、同じフォルダーを渡せば、起動し直しても前の続きになる。
enum UITestMode {
    private static let environment = ProcessInfo.processInfo.environment
    private static let arguments = ProcessInfo.processInfo.arguments

    static let isEnabled = arguments.contains("-uiTesting")
    /// つながっていない端末として動かす。
    static let isOffline = arguments.contains("-uiTestingOffline")

    @MainActor
    static func makeModel() -> AppModel? {
        guard isEnabled, let path = environment["UITEST_DIRECTORY"] else { return nil }
        // 画面が動き終わるのを待つ時間を減らす
        UIView.setAnimationsEnabled(false)
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let notion = DemoNotion(url: directory.appendingPathComponent("notion.json"), isOffline: isOffline)
        let tokenStore = UITestTokenStore(url: directory.appendingPathComponent("token.txt"))
        let settingsStore = FileSettingsStore(url: directory.appendingPathComponent("settings.json"))
        if !FileManager.default.fileExists(atPath: settingsStore.url.path) {
            var settings = AppSettings()
            settings.appearance = arguments.contains("-uiTestingDark") ? .dark : .light
            // `-uiTestingFresh` は、まだ接続していない状態から始める
            if !arguments.contains("-uiTestingFresh") {
                try? tokenStore.save(DemoNotion.token)
                settings.databases = notion.dataSources().map(RegisteredDatabase.init(dataSource:))
                for index in settings.databases.indices where settings.databases[index].tagProperty == .notChosen {
                    settings.databases[index].setTagProperty(.unused)
                }
                settings.currentDataSourceID = settings.databases.first?.dataSourceID
            }
            try? settingsStore.save(settings)
        }
        guard let store = try? NoteStore(url: directory.appendingPathComponent("notes.sqlite")) else { return nil }
        return AppModel(
            tokenStore: tokenStore,
            settingsStore: settingsStore,
            noteStore: store,
            imageCache: ImageCache(directory: directory.appendingPathComponent("Images", isDirectory: true)),
            imageTransport: notion,
            shareContainer: ShareContainer(directory: directory.appendingPathComponent("Share", isDirectory: true)),
            makeClient: {
                NotionClient(tokenProvider: $0, transport: notion, rateLimiter: RateLimiter(minimumInterval: .zero))
            }
        )
    }
}

/// 共有の拡張はほかのアプリから開くので、画面のテストでは押せない。同じ画面をアプリの中で出して確かめる。
/// 起動引数 `-uiTestingShare page`（ページ）か `-uiTestingShare photo`（写真）。
struct UITestShareSheet: ViewModifier {
    let model: AppModel
    @State private var sheet: ShareModel?

    func body(content: Content) -> some View {
        content
            .task {
                guard UITestMode.isEnabled, let kind = UserDefaults.standard.string(forKey: "uiTestingShare") else { return }
                await model.syncNow()
                let sheet = ShareModel(container: model.shareContainer, isConnected: true) { _ in .success(()) }
                sheet.finishLoading(Self.received(kind))
                self.sheet = sheet
            }
            .sheet(isPresented: Binding(get: { sheet != nil }, set: { if !$0 { sheet = nil } })) {
                if let sheet {
                    ShareSheetView(model: sheet, onCancel: { self.sheet = nil }, onDone: {
                        _ = try? sheet.save()
                        self.sheet = nil
                        model.startSync()
                    })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
            }
    }

    private static func received(_ kind: String) -> ShareModel.Received {
        guard kind == "photo" else {
            return .init(content: SharedContent(
                pageTitle: "基本のカレーの作り方", url: URL(string: "https://recipe.example/curry"), selection: "弱火で30分煮込む。"
            ))
        }
        let directory = FileManager.default.temporaryDirectory
        let source = directory.appendingPathComponent("source-\(UUID().uuidString).png")
        try? DemoData.imagePNG().write(to: source)
        return .init(images: [try? ShareImage.prepare(source, in: directory, name: UUID().uuidString)].compactMap { $0 })
    }
}

/// 見本のトークンをテストのフォルダーに置く（本物のトークンが入るKeychainには触らない）。
struct UITestTokenStore: TokenStore {
    let url: URL

    func save(_ token: String) throws { try token.write(to: url, atomically: true, encoding: .utf8) }
    func read() throws -> String? { try? String(contentsOf: url, encoding: .utf8) }
    func delete() throws { try? FileManager.default.removeItem(at: url) }
}
#endif
