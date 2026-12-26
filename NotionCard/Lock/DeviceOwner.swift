import LocalAuthentication

/// 端末の持ち主かを確かめる。アプリと共有の拡張の両方で使う。
enum DeviceOwner {
    /// Face ID（使えなければパスコード）で確かめる。
    @MainActor
    static func authenticate(reason: String) async -> Result<Void, Error> {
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
