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
                if let image = await ShareImage.load(provider, in: directory, name: name) {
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
}
