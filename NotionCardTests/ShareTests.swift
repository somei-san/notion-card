import ImageIO
import NoteStore
import NotionKit
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import NotionCard

/// 共有ボタンから入れる（docs/editing.md 2.11）。送る部分は NotionKit の ShareTests で確かめる。
@MainActor
final class ShareTests: XCTestCase {
    private var directory: URL!
    private var container: ShareContainer!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        container = ShareContainer(directory: directory.appendingPathComponent("Share"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func saveContext(lockEnabled: Bool = false) throws {
        try container.saveContext(ShareContext(
            dataSourceID: "ds-1", tagPropertyID: "tag",
            tags: [.init(id: "1", name: "料理", color: .orange), .init(id: "2", name: "仕事", color: .blue)],
            notes: [.init(id: "p1", title: "カレー", preview: "")], lockEnabled: lockEnabled
        ))
    }

    private func makeModel(unlocks: Bool = true) -> ShareModel {
        ShareModel(container: container, isConnected: true) { _ in
            unlocks ? .success(()) : .failure(CancellationError())
        }
    }

    private let page = ShareModel.Received(content: SharedContent(pageTitle: "題名", url: URL(string: "https://a.example")))

    // MARK: - 共有の画面

    func testSavesNewNoteWithTags() throws {
        try saveContext()
        let model = makeModel()
        model.finishLoading(page)
        model.tags = ["料理"]
        XCTAssertTrue(try model.save())
        XCTAssertFalse(try model.save(), "2回押しても1件だけ")
        let saved = container.pending()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.tags, ["料理"])
        XCTAssertEqual(saved.first?.dataSourceID, "ds-1")
    }

    func testExistingNoteKeepsItsTags() throws {
        try saveContext()
        let model = makeModel()
        model.finishLoading(page)
        model.tags = ["料理"]
        model.destination = .existing(pageID: "p1", title: "カレー")
        XCTAssertTrue(try model.save())
        XCTAssertEqual(container.pending().first?.tags, [])
    }

    func testNothingToSave() throws {
        try saveContext()
        let model = makeModel()
        model.finishLoading(.init())
        XCTAssertFalse(try model.save())
        XCTAssertNil(ShareModel(container: container, isConnected: false) { _ in .success(()) }.context)
    }

    func testLockHidesNotesUntilUnlocked() async throws {
        try saveContext(lockEnabled: true)
        let refused = await makeModel(unlocks: false).unlock()
        XCTAssertFalse(refused)
        let unlocked = await makeModel().unlock()
        XCTAssertTrue(unlocked)
    }

    // MARK: - アプリが渡すもの

    func testContextListsNotesNewestFirst() throws {
        let json = Samples.dataSource(id: "ds-1", title: "ノート", multiSelects: [Samples.multiSelect(id: "tag", name: "タグ", options: ["料理"])])
        let source = try NotionJSON.decoder.decode(DataSource.self, from: Data(json.utf8))
        func note(_ id: String, _ title: String, _ time: TimeInterval) -> NoteSummary {
            NoteSummary(
                id: id, title: title, url: nil, createdTime: .distantPast, lastEditedTime: Date(timeIntervalSince1970: time),
                multiSelects: [:], preview: [.text("冒頭")], isBodyStored: true
            )
        }
        let context = AppModel.shareContext(
            database: RegisteredDatabase(dataSource: source),
            notes: [note("p1", "古い", 1), note("p2", "", 2), note("local-1", "まだ無い", 3)],
            snapshot: DataSourceSnapshot(source), lockEnabled: true
        )
        XCTAssertEqual(context.notes.map(\.id), ["p2", "p1"])
        XCTAssertEqual(context.notes.map(\.title), ["冒頭", "古い"])
        XCTAssertEqual(context.notes.map(\.preview), ["", "冒頭"])
        XCTAssertEqual(context.tags.map(\.name), ["料理"])
        XCTAssertTrue(context.lockEnabled)
    }

    // MARK: - 写真

    private func writeImage(_ size: CGSize, type: UTType, location: Bool = false) throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            for x in stride(from: 0, to: size.width, by: 8) {
                for y in stride(from: 0, to: size.height, by: 8) {
                    UIColor(hue: .random(in: 0...1), saturation: 1, brightness: 1, alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 8, height: 8))
                }
            }
        }
        let url = directory.appendingPathComponent("source-\(UUID().uuidString)")
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        let gps = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N"]]
        CGImageDestinationAddImage(writer, try XCTUnwrap(image.cgImage), location ? gps as CFDictionary : nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return url
    }

    func testPhotoBecomesJPEGWithoutLocation() throws {
        let source = try writeImage(CGSize(width: 400, height: 200), type: .jpeg, location: true)
        let photo = try ShareImage.prepare(source, in: directory, name: "photo-1")
        XCTAssertEqual(photo.image, .init(filename: "photo-1.jpg", contentType: "image/jpeg"))
        let reader = try XCTUnwrap(CGImageSourceCreateWithURL(photo.file as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(reader, 0, nil) as? [CFString: Any]
        XCTAssertNil(properties?[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(properties?[kCGImagePropertyPixelWidth] as? Int, 400)
    }

    func testLargePhotoShrinksToLimit() throws {
        let source = try writeImage(CGSize(width: 1600, height: 1200), type: .png)
        let limit = 200_000
        XCTAssertGreaterThan(try Data(contentsOf: source).count, 20_000)
        let small = try ShareImage.prepare(source, in: directory, name: "small", maxBytes: 20_000_000)
        XCTAssertEqual(small.image.contentType, "image/png", "小さければそのまま")
        let photo = try ShareImage.prepare(try writeImage(CGSize(width: 1600, height: 1200), type: .jpeg), in: directory, name: "large", maxBytes: limit)
        XCTAssertLessThanOrEqual(try Data(contentsOf: photo.file).count, limit)
    }

    func testBrokenPhotoFails() throws {
        let file = directory.appendingPathComponent("broken")
        try Data("not an image".utf8).write(to: file)
        XCTAssertThrowsError(try ShareImage.prepare(file, in: directory, name: "x"))
    }
}
