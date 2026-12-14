import SwiftUI
import TideCore

@main
struct TideApp: App {
    var body: some Scene {
        MenuBarExtra("Tide", systemImage: "water.waves") {
            Text("Tide \(ProviderID.allCases.count) providers")
                .padding()
        }
        .menuBarExtraStyle(.window)
    }
}
