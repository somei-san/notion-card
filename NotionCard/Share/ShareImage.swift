import Foundation
import ImageIO
import NoteStore
import NotionKit
import UIKit
import UniformTypeIdentifiers

/// 共有された写真を、Notionに送れる形にしたもの（docs/editing.md 2.11）。
///
/// 写真（HEICとJPEG）はJPEGに作り直す。NotionをブラウザーのChromeなどで開いても見えるようにするためと、撮った場所などの情報を外すため。
/// 作り直しは、共有の拡張で使えるメモリーが少ないので、元の大きさのまま広げずに縮めながら読む。
struct ShareImage: Identifiable {
    enum Failure: Error {
        case unreadable
    }

    let image: SharedNote.Image
    let file: URL
    let thumbnail: UIImage

    var id: String { image.filename }

    /// 長い辺の上限。iPhoneの12メガピクセルの写真（4032）はそのまま入る。
    private static let maxPixels = 4096

    /// - Parameters:
    ///   - directory: 作ったファイルを置く場所。
    ///   - name: 拡張子を除いたファイル名。
    static func prepare(
        _ source: URL, in directory: URL, name: String, maxBytes: Int = NotionClient.maxUploadBytes
    ) throws -> ShareImage {
        guard let reader = CGImageSourceCreateWithURL(source as CFURL, nil),
              let type = CGImageSourceGetType(reader).flatMap({ UTType($0 as String) }),
              let thumbnail = scaled(reader, maxPixels: 900)
        else { throw Failure.unreadable }

        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        // 画面の写し（PNG）と動く画像（GIF）は、大きすぎなければそのまま送る
        if [UTType.png, .gif].contains(type), size <= maxBytes, let suffix = type.preferredFilenameExtension {
            let file = directory.appendingPathComponent("\(name).\(suffix)")
            try FileManager.default.copyItem(at: source, to: file)
            let image = SharedNote.Image(filename: file.lastPathComponent, contentType: type.preferredMIMEType ?? "image/png")
            return ShareImage(image: image, file: file, thumbnail: UIImage(cgImage: thumbnail))
        }

        let file = directory.appendingPathComponent("\(name).jpg")
        var pixels = maxPixels
        while pixels >= 512 {
            guard let scaled = scaled(reader, maxPixels: pixels) else { throw Failure.unreadable }
            for quality in [0.85, 0.7] {
                try writeJPEG(scaled, quality: quality, to: file)
                if let size = try URL(fileURLWithPath: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes {
                    let image = SharedNote.Image(filename: file.lastPathComponent, contentType: "image/jpeg")
                    return ShareImage(image: image, file: file, thumbnail: UIImage(cgImage: thumbnail))
                }
            }
            pixels = pixels * 3 / 4
        }
        throw Failure.unreadable
    }

    /// ほかのアプリから渡された画像（共有ボタン、クリップボード）。読めなければ nil。
    static func load(_ provider: NSItemProvider, in directory: URL, name: String) async -> ShareImage? {
        // 渡されたファイルは、この呼び出しの中でしか読めない
        let fromFile: ShareImage? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                continuation.resume(returning: url.flatMap { try? prepare($0, in: directory, name: name) })
            }
        }
        if let fromFile { return fromFile }
        // 画面の写しの編集画面などは、ファイルではなく画像そのものを渡す
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier),
              let data = (item as? UIImage)?.pngData() ?? item as? Data else { return nil }
        let file = directory.appendingPathComponent("\(name)-source")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? data.write(to: file)) != nil else { return nil }
        return try? prepare(file, in: directory, name: name)
    }

    /// 向きの情報を反映して、長い辺が `maxPixels` に収まるように読む。元より大きくはしない。
    private static func scaled(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }

    private static func writeJPEG(_ image: CGImage, quality: Double, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        guard let writer = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.unreadable }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw Failure.unreadable }
    }
}
