import Foundation
import NoteStore
import UIKit
import UniformTypeIdentifiers

/// 共有元のアプリから渡されたものを読む。
enum SharedItemLoader {
    static let maxImages = 10

    @MainActor
    static func load(_ items: [NSExtensionItem], into directory: URL) async -> ShareModel.Received {
        var received = ShareModel.Received()
        var page: [String: String] = [:]
        var url: URL?
        var text = items.lazy.compactMap { $0.attributedContentText?.string }.first { !$0.isEmpty }

        for provider in items.flatMap({ $0.attachments ?? [] }) {
            if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
                let item = try? await provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? NSDictionary
                page = item?[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: String] ?? page
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                guard received.images.count < maxImages else { continue }
                let name = "photo-\(received.images.count + received.unreadableImages + 1)"
                if let image = await image(provider, in: directory, name: name) {
                    received.images.append(image)
                } else {
                    received.unreadableImages += 1
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                url = (try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL) ?? url
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                text = (try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String) ?? text
            }
        }
        received.content = SharedContent(
            pageTitle: page["title"], url: page["url"].flatMap(URL.init(string:)) ?? url, selection: page["selection"], text: text
        )
        return received
    }

    private static func image(_ provider: NSItemProvider, in directory: URL, name: String) async -> ShareImage? {
        // 渡されたファイルは、この呼び出しの中でしか読めない
        let fromFile: ShareImage? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                continuation.resume(returning: url.flatMap { try? ShareImage.prepare($0, in: directory, name: name) })
            }
        }
        if let fromFile { return fromFile }
        // 画面の写しの編集画面などは、ファイルではなく画像そのものを渡す
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier),
              let data = (item as? UIImage)?.pngData() ?? item as? Data else { return nil }
        let file = directory.appendingPathComponent("\(name)-source")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? data.write(to: file)) != nil else { return nil }
        return try? ShareImage.prepare(file, in: directory, name: name)
    }
}
