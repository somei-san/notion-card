import NotionKit
import SwiftUI
import XCTest
@testable import NotionCard

@MainActor
final class FlowLayoutTests: XCTestCase {
    /// 長い名前のタグが、カードの外へはみ出さないこと
    func testItemWiderThanContainerIsLimitedToContainer() async throws {
        let long = String(repeating: "長い名前のタグ", count: 5)
        let shown = try await widths(of: ["短い", long], in: 120)

        // 省略は文字の切れ目で起きるので、幅ちょうどにはならない
        let limited = try XCTUnwrap(shown[long])
        XCTAssertLessThanOrEqual(limited, 120)
        XCTAssertGreaterThan(limited, 90, "入るところまでは文字を出す")
        let short = try XCTUnwrap(shown["短い"])
        XCTAssertGreaterThan(short, 0)
        XCTAssertLessThan(short, 60, "短いタグは中身の幅のまま")
    }

    private func widths(of names: [String], in width: CGFloat) async throws -> [String: CGFloat] {
        var result: [String: CGFloat] = [:]
        let view = FlowLayout {
            ForEach(names, id: \.self) { name in
                SmallTagChip(option: SelectOption(id: name, name: name, color: .default))
                    .background(GeometryReader { proxy in
                        Color.clear.onAppear { result[name] = proxy.size.width }
                    })
            }
        }
        .frame(width: width)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<50 where result.count < names.count {
            try await Task.sleep(for: .milliseconds(100))
        }
        return result
    }
}
