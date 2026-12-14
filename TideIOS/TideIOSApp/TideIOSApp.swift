import BackgroundTasks
import SwiftUI

@main
struct TideIOSApp: App {
    private static let refreshTaskIdentifier = "com.tide.ios.refresh"

    @State private var store = TideIOSStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(store: store)
                .task {
                    if store.isConfigured {
                        await store.refreshAll()
                    }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if store.isConfigured {
                    Task { await store.refreshAll() }
                }
            case .background:
                Self.scheduleBackgroundRefresh()
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(Self.refreshTaskIdentifier)) {
            await store.refreshAll()
            Self.scheduleBackgroundRefresh()
        }
    }

    private nonisolated static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
