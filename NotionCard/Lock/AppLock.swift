import LocalAuthentication
import Observation
import SwiftUI

/// Face IDロック（仕様5.2）。オンのとき、アプリが裏に回ったら画面を隠し、戻るときにFace IDを求める。
@MainActor
@Observable
final class AppLock {
    /// 画面を隠しているか。
    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    private(set) var errorMessage: String?

    private let authenticate: @MainActor (String) async -> Result<Void, Error>

    init(
        lockedAtLaunch: Bool,
        authenticate: @escaping @MainActor (String) async -> Result<Void, Error> = AppLock.deviceOwnerAuthentication
    ) {
        isLocked = lockedAtLaunch
        self.authenticate = authenticate
    }

    /// 裏に回ったとき。
    func lockIfNeeded(enabled: Bool) {
        if enabled { isLocked = true }
    }

    /// ロックをオフにしたとき。
    func disable() {
        isLocked = false
        errorMessage = nil
    }

    /// 前に戻ったとき・「ロックを解除」を押したとき。
    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        switch await authenticate("ノートを開くためにロックを解除します") {
        case .success:
            isLocked = false
            errorMessage = nil
        case let .failure(error):
            if let laError = error as? LAError, [.userCancel, .systemCancel, .appCancel].contains(laError.code) {
                errorMessage = nil
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Face ID（使えなければパスコード）で確かめる。
    static func deviceOwnerAuthentication(reason: String) async -> Result<Void, Error> {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // パスコードも設定されていない端末ではロックできないので通す
            return .success(())
        }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return .success(())
        } catch {
            return .failure(error)
        }
    }
}

/// ロック中に出す画面。アプリスイッチャーにも中身を出さない。
struct LockCover: View {
    @Environment(AppLock.self) private var lock

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(Palette.sub)
            Text("ロックされています")
                .font(.headline)
                .foregroundStyle(Palette.text)
            if let message = lock.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Palette.sub)
                    .multilineTextAlignment(.center)
            }
            Button("ロックを解除") {
                Task { await lock.unlock() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(lock.isAuthenticating)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
    }
}
