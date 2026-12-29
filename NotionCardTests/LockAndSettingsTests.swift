import LocalAuthentication
import XCTest
@testable import NotionCard

@MainActor
final class AppLockTests: XCTestCase {
    func testUnlocksWhenAuthenticated() async {
        let lock = AppLock(lockedAtLaunch: true) { _ in .success(()) }
        await lock.unlock()
        XCTAssertFalse(lock.isLocked)
    }

    func testStaysLockedWhenCancelled() async {
        let lock = AppLock(lockedAtLaunch: true) { _ in .failure(LAError(.userCancel)) }
        await lock.unlock()
        XCTAssertTrue(lock.isLocked)
        XCTAssertNil(lock.errorMessage, "キャンセルはエラーとして出さない")
    }

    func testLocksOnlyWhenEnabled() {
        let lock = AppLock(lockedAtLaunch: false) { _ in .success(()) }
        lock.lockIfNeeded(enabled: false)
        XCTAssertFalse(lock.isLocked)
        lock.lockIfNeeded(enabled: true)
        XCTAssertTrue(lock.isLocked)
        lock.disable()
        XCTAssertFalse(lock.isLocked)
    }
}

final class AppSettingsCompatibilityTests: XCTestCase {
    func testOldSettingsFileStillLoads() throws {
        let old = #"{"databases":[],"currentDataSourceID":"ds-1"}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.currentDataSourceID, "ds-1")
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertFalse(settings.lockEnabled)
        XCTAssertTrue(settings.groupCheckedToDos, "チェック済みをまとめるのは、はじめはオン")
        XCTAssertFalse(settings.sinksCheckedInNotion, "Notionの行を作り直す設定は、はじめはオフ")
        XCTAssertFalse(settings.skipsMoveWarning, "並び替えの確認は、はじめは出す")
        XCTAssertFalse(settings.toldAboutReminder, "リマインドの知らせは、まだ出していない")
    }

    /// 文字の大きさ：まん中がはじめの大きさ。知らない段階が保存されていたら、はじめの大きさにする（issue #142）
    func testTextSizeStep() throws {
        XCTAssertEqual(TextScale.scale(step: TextScale.standard), 1)
        XCTAssertEqual(TextScale.standard, TextScale.steps.count / 2)
        XCTAssertEqual(TextScale.steps, TextScale.steps.sorted())
        var settings = AppSettings()
        settings.textSizeStep = 5
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)), settings)
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"textSizeStep":99}"#.utf8))
        XCTAssertEqual(unknown.textSizeStep, TextScale.standard)
        XCTAssertEqual(ListText.scaled(10, for: .large, scale: 1.2), 12)
        XCTAssertEqual(ListText.scaled(10, for: .large, scale: 0.9), 9, "アプリの設定では小さくもできる")
    }

    func testAppearanceAndLockRoundTrip() throws {
        var settings = AppSettings()
        settings.appearance = .dark
        settings.lockEnabled = true
        settings.groupCheckedToDos = false
        settings.toldAboutReminder = true
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }
}
