import SwiftUI

@main
struct StoriesHLGApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Color(red: 1.0, green: 0.56, blue: 0.08))
        }
    }
}
