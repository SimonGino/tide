import SwiftUI

struct ContentView: View {
    @Bindable var store: TideIOSStore
    @State private var selectedTab: AppTab = .overview

    private enum AppTab: Hashable {
        case overview
        case analytics
        case settings
    }

    var body: some View {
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
    }
}
