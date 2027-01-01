import Foundation
import MWDATInputs

/// Backoff for restarting a glasses session after the glasses ended it.
///
/// Corey's Dec 31 logs: the glasses ended the session ("Session ended by device") and the
/// next HUD update restarted it within ~0.5 s. When the glasses ended the new session again
/// right away, this repeated several times a second and the display flickered on and off.
struct GlassesSessionReconnectPolicy: Equatable {
    /// Delay before automatic restart number 1, 2, 3, ... within one streak.
    static let delays: [TimeInterval] = [2, 5, 10, 20, 30]
    /// A session that stayed up this long ends the streak, so the next drop restarts quickly.
    static let stableSessionDuration: TimeInterval = 30

    private(set) var consecutiveDrops = 0
    private(set) var retryNotBefore: Date?
    private(set) var sessionStartedAt: Date?

    mutating func sessionStarted(now: Date) {
        sessionStartedAt = now
    }

    /// The device session stopped without the app asking. Starts or extends the backoff.
    mutating func sessionEndedByDevice(now: Date) {
        if let started = sessionStartedAt, now.timeIntervalSince(started) >= Self.stableSessionDuration {
            consecutiveDrops = 0
        }
        let index = min(consecutiveDrops, Self.delays.count - 1)
        retryNotBefore = now.addingTimeInterval(Self.delays[index])
        consecutiveDrops += 1
        sessionStartedAt = nil
    }

    /// The golfer explicitly connected or started a round: don't make them wait.
    mutating func userRequestedConnect() {
        retryNotBefore = nil
    }

    /// Seconds to wait before an automatic restart is allowed (0 = now).
    func automaticRetryDelay(now: Date) -> TimeInterval {
        guard let retryNotBefore else { return 0 }
        return max(0, retryNotBefore.timeIntervalSince(now))
    }

    /// Automatic restarts (HUD updates, display recovery) wait for the backoff.
    func allowsAutomaticStart(now: Date) -> Bool {
        automaticRetryDelay(now: now) <= 0
    }
}

/// Guards against score entry opening from stray or repeated glasses inputs.
enum GlassesInputGuard {
    /// Inputs that arrive right after a session or Inputs start can be stale or replayed.
    static let settleInterval: TimeInterval = 1.5
    /// The same action repeated faster than this is treated as one gesture.
    static let debounceInterval: TimeInterval = 0.35

    static func isSettling(inputsActiveSince: Date?, now: Date) -> Bool {
        guard let inputsActiveSince else { return true }
        return now.timeIntervalSince(inputsActiveSince) < settleInterval
    }

    static func isDuplicate(action: GlassesInputAction, lastAction: GlassesInputAction?, lastAt: Date?, now: Date) -> Bool {
        guard let lastAction, let lastAt, lastAction == action else { return false }
        return now.timeIntervalSince(lastAt) < debounceInterval
    }

    /// Whether a "confirm" input (tap / pinch / band tap) may OPEN score entry.
    /// Meta: a double tap on the temple touchpad arrives as Select, so captouch select is a
    /// deliberate double-tap. A Neural Band tap also arrives as Select, together with a
    /// zero-length drag, and Corey's logs show those opening score entry repeatedly.
    /// The action button opens score entry through its own action.
    static func selectMayOpenScoreEntry(source: InputSourceKind) -> Bool {
        source == .captouch
    }
}

/// Source of an input, decoupled from the SDK enum so the guard is easy to test.
enum InputSourceKind: Equatable {
    case captouch
    case neuralBand
    case captureButton
    case actionButton
    case neuralBandDrag
    case other

    init(_ source: MWDATInputs.InputSource) {
        switch source {
        case .captouch: self = .captouch
        case .neuralBand: self = .neuralBand
        case .captureButton: self = .captureButton
        case .actionButton: self = .actionButton
        case .neuralBandDrag: self = .neuralBandDrag
        default: self = .other
        }
    }
}

/// Safe fallback when the glasses keep ending the session.
///
/// Corey's Dec 31 evening logs (Inputs working for the first time) show the glasses ending
/// the session every 10–30 s. Whether Inputs causes that is not proven, so when the session
/// drops twice within about a minute ParBuddy stops using Inputs for the rest of the round:
/// display-only, yardage HUD only, phone controls unchanged.
struct GlassesDisplayOnlyFallback: Equatable {
    static let window: TimeInterval = 60
    static let dropThreshold = 2

    private(set) var dropTimes: [Date] = []

    /// Records a session the glasses ended. Returns true when display-only mode should start.
    mutating func recordDrop(now: Date) -> Bool {
        dropTimes.append(now)
        dropTimes.removeAll { now.timeIntervalSince($0) > Self.window }
        return dropTimes.count >= Self.dropThreshold
    }

    mutating func reset() {
        dropTimes.removeAll()
    }
}

/// The "Glasses controls (beta)" setting.
enum GlassesControlsSetting {
    static let key = "parbuddy.glassesControlsBeta"

    /// Default on: glasses controls stay available until the golfer or the fallback turns them off.
    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: key)
    }
}
