import SwiftUI

@main
struct ParBuddyWatchApp: App {
    @StateObject private var manager = WatchSessionManager()

    var body: some Scene {
        WindowGroup {
            WatchRootView(manager: manager)
        }
    }
}
