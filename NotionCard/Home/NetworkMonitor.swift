import Foundation
import Network
import Observation

/// つながっているかを見る。オフラインの帯に使う（仕様4.8）。
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isOnline = true
    private let monitor = NWPathMonitor()

    init() {
        #if DEBUG
        // 画面のテストでは、Macの通信の状態に左右されないように決め打ちにする
        if UITestMode.isEnabled {
            isOnline = !UITestMode.isOffline
            return
        }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.isOnline = online }
        }
        monitor.start(queue: DispatchQueue(label: "NetworkMonitor"))
    }

    deinit {
        monitor.cancel()
    }
}
