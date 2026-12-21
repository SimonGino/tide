import SwiftUI
import TideModels
import UIKit

struct ContentView: View {
    @Bindable var store: TideIOSStore
    @State private var selectedTab: AppTab = .overview
    @State private var capturedScreenshot: UIImage?
    @State private var quickBillRequest: BillPresentationRequest?

    private enum AppTab: String, Hashable {
        case overview
        case analytics
        case routing
        case settings

        static var initial: AppTab {
            if let raw = ProcessInfo.processInfo.environment["TIDE_INITIAL_TAB"]?.lowercased(),
               let tab = AppTab(rawValue: raw) {
                return tab
            }
            return .overview
        }
    }

    init(store: TideIOSStore) {
        self.store = store
        self._selectedTab = State(initialValue: AppTab.initial)
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                OverviewView(store: store, onOpenSettings: { selectedTab = .settings })
                    .tabItem {
                        Label("概览", systemImage: "gauge.with.dots.needle.67percent")
                    }
                    .tag(AppTab.overview)

                AnalyticsView(store: store)
                    .tabItem {
                        Label("用量", systemImage: "chart.bar.xaxis")
                    }
                    .tag(AppTab.analytics)

                RoutingView(store: store, isActive: selectedTab == .routing)
                    .tabItem {
                        Label("路由", systemImage: "arrow.triangle.branch")
                    }
                    .tag(AppTab.routing)

                SettingsView(store: store)
                    .tabItem {
                        Label("设置", systemImage: "gearshape.fill")
                    }
                    .tag(AppTab.settings)
            }
            .onAppear {
                if !store.isConfigured && !store.isDemoMode {
                    selectedTab = .overview
                }
            }

            if let screenshot = capturedScreenshot {
                ScreenshotShareOverlay(
                    image: screenshot,
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            capturedScreenshot = nil
                        }
                    },
                    onOpenDailyBill: store.isConfigured ? {
                        quickBillRequest = BillPresentationRequest(dateKey: nil, periodKind: .daily)
                    } : nil
                )
                .transition(.opacity)
                .zIndex(100)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.88), value: capturedScreenshot != nil)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            guard !store.isPresentingBillSheet, capturedScreenshot == nil else { return }
            if let snapshot = WindowScreenshotCapture.captureKeyWindow() {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                capturedScreenshot = snapshot
            }
        }
        .sheet(item: $quickBillRequest) { req in
            DailyBillSheet(
                store: store,
                initialDateKey: req.dateKey,
                initialPeriodKind: req.periodKind
            )
        }
    }
}
