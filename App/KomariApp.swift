import SwiftUI

@main
struct KomariApp: App {
    @State private var app = AppModel()
    @AppStorage(PrefKey.appearance) private var appearance: Appearance = .system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(Palette.accent)
                .preferredColorScheme(appearance.colorScheme)
        }
    }
}
