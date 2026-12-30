import SwiftUI

@main
struct ParBuddyApp: App {
    init() {
        PBTheme.applyTabBarAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
