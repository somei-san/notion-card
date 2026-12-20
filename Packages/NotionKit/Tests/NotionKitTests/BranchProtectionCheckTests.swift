import XCTest

final class BranchProtectionCheckTests: XCTestCase {
    func test必ず失敗する() {
        XCTFail("ブランチ保護の確認用。mainには入れない")
    }
}
