import Foundation

/// Why a glasses inputs attach ended, reduced to what the retry policy needs.
enum GlassesInputsFailure: Equatable {
    case permissionDenied
    case transient
}

/// Decides whether ParBuddy should attach the beta Inputs capability again.
///
/// Meta's Inputs guide: "There is no class of error you can recover from by
/// immediately re-adding the capability", and a permission-denied error "will
/// keep failing until the app is permitted to receive input events". Repeated
/// add/remove cycles also churn the shared glasses channel the display uses.
struct GlassesInputsRetryPolicy: Equatable {
    static let maxTransientRetries = 3

    /// Set after permissionDenied. Cleared only when a new device session starts.
    private(set) var blockedForSession = false
    private(set) var transientFailures = 0

    /// Whether an attach may be attempted now (session start, HUD refresh, retry timer, worn again).
    var allowsAttach: Bool { !blockedForSession }

    /// Whether a retry timer should be scheduled after a failure.
    mutating func recordFailure(_ failure: GlassesInputsFailure) -> Bool {
        switch failure {
        case .permissionDenied:
            blockedForSession = true
            return false
        case .transient:
            transientFailures += 1
            return !blockedForSession && transientFailures <= Self.maxTransientRetries
        }
    }

    mutating func recordActive() {
        transientFailures = 0
    }

    /// A new device session: try inputs once more.
    mutating func newSession() {
        blockedForSession = false
        transientFailures = 0
    }
}

/// What the glasses display is currently showing, used to skip redundant sends.
enum GlassesDisplayContent: Equatable {
    case hud(HUDSnapshot, fallbackButtons: Bool)
    case cleared
}

/// Pure rules for keeping the HUD on the glasses.
enum GlassesDisplayPolicy {
    /// Minimum spacing between two display sends. Meta replaces the whole view on
    /// every send, which also resets button focus, so bursts are coalesced.
    static let minimumSendInterval: TimeInterval = 0.35

    /// The HUD may only be cleared for sleep when glasses inputs are active, because
    /// only raw input events can wake it. Without inputs, the on-display buttons are
    /// the only controls, and clearing the display removes them, so the HUD would
    /// stay blank until the round is restarted.
    static func allowsSleepClear(inputsActive: Bool) -> Bool {
        inputsActive
    }

    /// Skip a send when the display already shows exactly this content.
    static func shouldSend(_ next: GlassesDisplayContent, current: GlassesDisplayContent?) -> Bool {
        next != current
    }

    /// Delay before the next send is allowed, given the last send time.
    static func delayBeforeSend(lastSend: Date?, now: Date) -> TimeInterval {
        guard let lastSend else { return 0 }
        let elapsed = now.timeIntervalSince(lastSend)
        return elapsed >= minimumSendInterval ? 0 : minimumSendInterval - elapsed
    }
}
