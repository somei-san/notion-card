import UIKit

/// 署名の確認だけに使う、中身の無い共有の拡張（マージしない）。
final class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        extensionContext?.completeRequest(returningItems: nil)
    }
}
