import SwiftUI

@main
struct ParBuddyApp: App {
    @UIApplicationDelegateAdaptor(ParBuddyAppDelegate.self) private var appDelegate

    init() {
        PBTheme.applyTabBarAppearance()
    }

    var body: some Scene {
        WindowGroup {
            UpdateGateContainer {
                RootView()
            }
        }
    }
}
