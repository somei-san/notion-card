import CoreGraphics
import UIKit
import XCTest

/// 画面を撮って、基準の画像（`__Snapshots__/`）と比べる。
///
/// 基準の画像はCIのMacで撮ったものだけを使う（撮る環境が違うと、同じ画面でも画素がずれる）。
/// 直し方は docs/development.md の「画面の画像」。
extension UITestCase {
    /// - Parameters:
    ///   - name: 画像の名前。
    ///   - masks: 塗りつぶして比べない場所（今日の日付など、撮るたびに変わるところ）。
    func assertScreen(
        _ name: String, masking masks: [CGRect] = [], file: StaticString = #filePath, line: UInt = #line
    ) {
        let baseline = SnapshotImage(contentsOf: Self.baselineDirectory.appendingPathComponent("\(name).png"))
        var previous: SnapshotImage?
        var current: SnapshotImage?
        // 画面の動きが止まるまで撮り直す。基準の画像と合えば、すぐ終わる
        for _ in 0 ..< 12 {
            let keyboard = app.keyboards.firstMatch
            let hidden = masks + [Self.statusBar] + (keyboard.exists ? [Self.keyboardArea(keyboard.frame)] : [])
            guard let shot = SnapshotImage(XCUIScreen.main.screenshot().image, masking: hidden) else { continue }
            if let baseline, shot.matches(baseline) { return }
            if baseline == nil, let previous, shot.matches(previous) {
                current = shot
                break
            }
            previous = shot
            current = shot
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        guard let current else { return XCTFail("画面を撮れない：\(name)", file: file, line: line) }
        save(current, "\(name).png")
        if let baseline {
            save(current.difference(from: baseline), "\(name).diff.png")
            let changed = String(format: "%.3f", current.changedRatio(from: baseline) * 100)
            record("基準の画像と違う：\(name)（\(changed)%）", file, line)
        } else {
            record("基準の画像が無い：\(name)", file, line)
        }
    }

    /// 1枚違っても、残りの画面も撮ってから落とす（1回のCIで全部の違いが分かるように）。
    private func record(_ message: String, _ file: StaticString, _ line: UInt) {
        let stops = continueAfterFailure
        continueAfterFailure = true
        XCTFail(message, file: file, line: line)
        continueAfterFailure = stops
    }

    private func save(_ image: SnapshotImage?, _ name: String) {
        guard let data = image?.pngData() else { return }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // CIでは成果物にするフォルダーへ出す（TEST_RUNNER_SNAPSHOT_OUTPUT）
        guard let output = ProcessInfo.processInfo.environment["SNAPSHOT_OUTPUT"] else { return }
        let folder = URL(fileURLWithPath: output, isDirectory: true).appendingPathComponent(Self.version, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(name))
    }

    private static var baselineDirectory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__/\(version)", isDirectory: true)
    }

    /// iOSの版で見た目が違うので、画像は版ごとに分ける（iOS18、iOS26）。
    private static var version: String { "iOS\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)" }

    /// キーボードは、予測の候補やキーの絵が揺れるので比べない。アプリが付けた上のバーは比べる。
    /// `app.keyboards` の枠には、上の予測の段と、地球やマイクのある下の段が入っていない。
    private static func keyboardArea(_ frame: CGRect) -> CGRect {
        let top = frame.minY - 46
        return CGRect(x: 0, y: top, width: 2000, height: XCUIScreen.main.screenshot().image.size.height - top)
    }

    /// 時刻や電池の表示。
    private static let statusBar = CGRect(x: 0, y: 0, width: 2000, height: 54)
}

/// 比べるための画像。画面の画素（3倍）の半分に縮める。1ptの線や文字の違いは残り、画像の大きさは4分の1になる。
struct SnapshotImage {
    private static let scale: CGFloat = 1.5
    /// 色の差がこれ以下なら同じとみなす（0〜255）。
    private static let tolerance = 24
    /// 違う画素がこれ以下なら同じとみなす。
    private static let allowedPixels = 60
    /// 違う画素が全部この大きさの中に収まれば、点滅するカーソルとみなす。
    private static let cursorSize = (width: 6, height: 45)

    let width: Int
    let height: Int
    private var pixels: [UInt8]

    init?(_ image: UIImage, masking masks: [CGRect] = []) {
        guard let cgImage = image.cgImage else { return nil }
        // UIImage の大きさはpt
        self.init(cgImage, width: Int(image.size.width * Self.scale), height: Int(image.size.height * Self.scale), masks: masks)
    }

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data)?.cgImage else { return nil }
        self.init(image, width: image.width, height: image.height, masks: [])
    }

    private init?(_ image: CGImage, width: Int, height: Int, masks: [CGRect]) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = Self.context(buffer.baseAddress, width: width, height: height) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            for mask in masks {
                // 左上が原点のptから、左下が原点の画素へ
                let rect = CGRect(
                    x: mask.minX * Self.scale, y: CGFloat(height) - mask.maxY * Self.scale,
                    width: mask.width * Self.scale, height: mask.height * Self.scale
                )
                context.fill(rect.integral)
            }
            return true
        }
        guard isDrawn else { return nil }
    }

    private static func context(_ data: UnsafeMutableRawPointer?, width: Int, height: Int) -> CGContext? {
        CGContext(
            data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private func changedPixels(from other: SnapshotImage) -> [Int] {
        guard width == other.width, height == other.height else { return Array(0 ..< width * height) }
        return pixels.withUnsafeBufferPointer { mine in
            other.pixels.withUnsafeBufferPointer { theirs in
                (0 ..< width * height).filter { index in
                    (0 ..< 3).contains { abs(Int(mine[index * 4 + $0]) - Int(theirs[index * 4 + $0])) > Self.tolerance }
                }
            }
        }
    }

    func matches(_ other: SnapshotImage) -> Bool {
        let changed = changedPixels(from: other)
        return changed.count <= Self.allowedPixels || isCursor(changed)
    }

    private func isCursor(_ changed: [Int]) -> Bool {
        guard changed.count <= Self.cursorSize.width * Self.cursorSize.height else { return false }
        let columns = changed.map { $0 % width }, rows = changed.map { $0 / width }
        guard let left = columns.min(), let right = columns.max(), let top = rows.min(), let bottom = rows.max() else { return true }
        return right - left < Self.cursorSize.width && bottom - top < Self.cursorSize.height
    }

    func changedRatio(from other: SnapshotImage) -> Double {
        Double(changedPixels(from: other).count) / Double(max(width * height, 1))
    }

    /// 違うところを赤くした画像。
    func difference(from other: SnapshotImage) -> SnapshotImage {
        var result = self
        for index in changedPixels(from: other) {
            result.pixels.replaceSubrange(index * 4 ..< index * 4 + 4, with: [255, 0, 0, 255])
        }
        return result
    }

    func pngData() -> Data? {
        var copy = pixels
        let image = copy.withUnsafeMutableBytes { Self.context($0.baseAddress, width: width, height: height)?.makeImage() }
        return image.flatMap { UIImage(cgImage: $0).pngData() }
    }
}
