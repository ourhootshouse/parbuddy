import Foundation
import Combine

@MainActor
final class OnboardingState: ObservableObject {
    static let dismissedKey = "parbuddy.introDismissed.v1"
    private let defaults: UserDefaults
    @Published var isPresented = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasDismissed: Bool {
        defaults.bool(forKey: Self.dismissedKey)
    }

    func presentIfNeeded() {
        if !hasDismissed {
            isPresented = true
        }
    }

    func reopen() {
        isPresented = true
    }

    func dismiss() {
        defaults.set(true, forKey: Self.dismissedKey)
        isPresented = false
    }
}
