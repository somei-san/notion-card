import NoteStore
import NotionKit
import SwiftUI
import UIKit

/// 共有ボタンから NotionCard を選んだときの入口（docs/editing.md 2.11）。
///
/// 透明な画面の上に、小さなシートを出す。シートは下へ払って閉じても残り、捨てるのは「やめる」だけ。
/// 端末に残したらすぐ閉じ、Notionへは裏で送る。送り切れなかった分は、次にアプリが同期するときに送る。
final class ShareViewController: UIViewController, UIAdaptivePresentationControllerDelegate {
    private let container = ShareContainer.appGroup()
    private let tokenStore = KeychainTokenStore()
    private let workDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
    private lazy var model = ShareModel(
        container: container, isConnected: tokenStore.hasToken, authenticate: DeviceOwner.authenticate
    )
    private var loading: Task<Void, Never>?
    private var isClosing = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        loading = Task { [model, workDirectory] in
            try? FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
            model.finishLoading(await SharedItemLoader.load(items, into: workDirectory))
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if presentedViewController == nil, !isClosing { presentSheet() }
    }

    private func presentSheet() {
        let sheet = UIHostingController(rootView: ShareSheetView(
            model: model,
            onCancel: { [weak self] in self?.close(saves: false) },
            onDone: { [weak self] in self?.close(saves: true) }
        ))
        sheet.sheetPresentationController?.detents = [.medium(), .large()]
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        sheet.presentationController?.delegate = self
        present(sheet, animated: true)
    }

    /// 下へ払って閉じたとき。
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        close(saves: true)
    }

    private func close(saves: Bool) {
        guard !isClosing else { return }
        isClosing = true
        Task {
            if saves {
                await loading?.value
                do {
                    if try model.save() { sendInBackground() }
                } catch {
                    isClosing = false
                    if presentedViewController == nil { presentSheet() }
                    model.errorMessage = error.localizedDescription
                    return
                }
            }
            loading?.cancel()
            try? FileManager.default.removeItem(at: workDirectory)
            if presentedViewController != nil {
                await withCheckedContinuation { done in dismiss(animated: true) { done.resume() } }
            }
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    /// 画面を閉じたあとも、iOSが許す間だけ送り続ける。
    private func sendInBackground() {
        guard let container else { return }
        let sender = ShareSender(client: NotionClient(tokenProvider: tokenStore), container: container)
        let sending = Task.detached { _ = try? await sender.flush() }
        ProcessInfo.processInfo.performExpiringActivity(withReason: "共有したノートをNotionへ送る") { expired in
            if expired {
                sending.cancel()
                return
            }
            // このブロックを抜けると止められるので、送り終わるまで待つ
            let finished = DispatchSemaphore(value: 0)
            Task.detached {
                await sending.value
                finished.signal()
            }
            finished.wait()
        }
    }
}
