import SwiftUI
import TideModels
import UIKit

struct ContentView: View {
    @Bindable var store: TideIOSStore
    @State private var selectedTab: AppTab = .overview
    @State private var capturedScreenshot: UIImage?
    @State private var quickBillRequest: BillPresentationRequest?

    private enum AppTab: Hashable {
        case overview
        case analytics
        case settings
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                OverviewView(store: store)
                    .tabItem {
                        Label("概览", systemImage: "gauge.with.dots.needle.67percent")
                    }
                    .tag(AppTab.overview)

                AnalyticsView(store: store)
                    .tabItem {
                        Label("分析", systemImage: "chart.bar.xaxis")
                    }
                    .tag(AppTab.analytics)

                SettingsView(store: store)
                    .tabItem {
                        Label("设置", systemImage: "gearshape.fill")
                    }
                    .tag(AppTab.settings)
            }
            .onAppear {
                if !store.isConfigured {
                    selectedTab = .settings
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
