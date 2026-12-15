import SwiftUI

@main
struct VeloxApp: App {
    @State private var bleManager = GoProBLEManager()
    @State private var tempCache = TempCacheManager.shared
    @State private var presetStore = PresetStore.shared

    init() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 22/255, green: 24/255, blue: 28/255, alpha: 1)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(bleManager)
                .environment(tempCache)
                .environment(presetStore)
                .preferredColorScheme(.dark)
        }
    }
}
