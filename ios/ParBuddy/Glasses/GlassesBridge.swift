import Foundation

enum GlassesBridgeError: LocalizedError {
    case permissionDenied
    case notConnected
    case recordingFailed
    case invalidCallback

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Camera permission was denied. Shot clips stay off until you allow glasses camera access in Meta AI."
        case .notConnected:
            return "Connect Meta Ray-Ban glasses, or use Simulator mock mode."
        case .recordingFailed:
            return "The shot clip could not be recorded."
        case .invalidCallback:
            return "Ignored an unrecognized Meta AI callback."
        }
    }
}

@MainActor
protocol GlassesBridging: AnyObject {
    var statusText: String { get }
    var isConnected: Bool { get }
    var supportsDisplay: Bool { get }
    var permissionDenied: Bool { get }
    var onWake: (() -> Void)? { get set }
    var onCaptureGesture: (() -> Void)? { get set }
    var onScoreNudge: ((Int) -> Void)? { get set }
    var onScoreConfirm: (() -> Void)? { get set }
    var onScorePrompt: (() -> Void)? { get set }
    var onVoiceTrigger: (() -> Void)? { get set }
    /// Left/right glasses navigation: +1 for the next hole, −1 for the previous hole.
    var onHoleStep: ((Int) -> Void)? { get set }
    /// On-HUD fallback action to upload diagnostics immediately.
    var onSendLogs: (() -> Void)? { get set }

    var requiresPairingConfirmation: Bool { get }

    func configure()
    func handleOpenURL(_ url: URL) async
    func connect() async
    func beginRegistration() async
    func sendHUD(_ snapshot: HUDSnapshot) async
    func sendScorePrompt(hole: Int, par: Int, strokes: Int) async
    func sleepHUD() async
    func recordShotClip(to url: URL, seconds: TimeInterval, onFrame: ((Any) -> Void)?) async throws
}

extension GlassesBridging {
    var requiresPairingConfirmation: Bool { false }
    var onHoleStep: ((Int) -> Void)? {
        get { nil }
        set {}
    }
    var onSendLogs: (() -> Void)? {
        get { nil }
        set {}
    }

    func beginRegistration() async {}
}
