import BackgroundTasks
import SwiftUI

@main
struct NotionCardApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel
    @State private var lock: AppLock

    init() {
        #if DEBUG
        let model = UITestMode.makeModel() ?? Self.makeModel()
        #else
        let model = Self.makeModel()
        #endif
        _model = State(initialValue: model)
        _lock = State(initialValue: AppLock(lockedAtLaunch: model.settings.lockEnabled && model.phase != .needsToken))
    }

    private static func makeModel() -> AppModel {
        let tokenStore = KeychainTokenStore()
        tokenStore.moveToSharedGroup()
        return AppModel(tokenStore: tokenStore, shareContainer: .appGroup())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(lock)
                .modifier(WindowAppearance(appearance: model.settings.appearance))
                .environment(\.textScale, TextScale.scale(step: model.settings.textSizeStep))
                .overlay {
                    if lock.isLocked { LockCover().environment(lock) }
                }
                #if DEBUG
                .modifier(UITestShareSheet(model: model))
                #endif
                .task {
                    if lock.isLocked { await lock.unlock() }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                lock.lockIfNeeded(enabled: model.settings.lockEnabled)
                BackgroundRefresh.schedule()
                let time = BackgroundTime(name: "shareContext")
                Task {
                    await model.saveShareContext()
                    time.end()
                }
            case .active:
                Task { await lock.unlock() }
            default:
                break
            }
        }
        // バックグラウンド更新（仕様4.8。iOSの都合で実行時刻は保証されない）
        .backgroundTask(.appRefresh(AppModel.backgroundRefreshID)) { [model] in
            BackgroundRefresh.schedule()
            await model.backgroundRefresh()
        }
    }
}

enum BackgroundRefresh {
    /// 早くても1時間後に、次の更新を頼む。
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: AppModel.backgroundRefreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

extension Appearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
