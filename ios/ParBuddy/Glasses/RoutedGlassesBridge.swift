import Foundation

/// Routes HUD, pairing, and shot-clip calls to either the on-device mock
/// or the live Meta DAT bridge. Simulated mode never opens Meta AI.
@MainActor
final class RoutedGlassesBridge: GlassesBridging {
    private let mock: MockGlassesBridge
    private let live: GlassesBridging
    private(set) var mode: GlassesHUDMode

    var onWake: (() -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onCaptureGesture: (() -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onScoreNudge: ((Int) -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onScoreConfirm: (() -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onScorePrompt: (() -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onVoiceTrigger: (() -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onHoleStep: ((Int) -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onSendLogs: (() -> Void)? {
        didSet { rebindCallbacks() }
    }
    var onControlsModeChange: ((_ controlsEnabled: Bool, _ automatic: Bool) -> Void)? {
        didSet { rebindCallbacks() }
    }

    var glassesControlsEnabled: Bool { live.glassesControlsEnabled }

    func setGlassesControls(enabled: Bool, reason: String, automatic: Bool) {
        live.setGlassesControls(enabled: enabled, reason: reason, automatic: automatic)
    }

    init(mode: GlassesHUDMode, live: GlassesBridging, mock: MockGlassesBridge? = nil) {
        self.mode = mode
        self.live = live
        self.mock = mock ?? MockGlassesBridge()
        rebindCallbacks()
    }

    private var active: GlassesBridging {
        switch mode {
        case .live:
            return live
        case .simulated, .off:
            return mock
        }
    }

    var statusText: String {
        switch mode {
        case .off:
            return "Glasses HUD off"
        case .simulated:
            return mock.isConnected ? "Simulated HUD Active" : mock.statusText
        case .live:
            return live.statusText
        }
    }

    var isConnected: Bool {
        switch mode {
        case .off: return false
        case .simulated: return mock.isConnected
        case .live: return live.isConnected
        }
    }

    var supportsDisplay: Bool {
        mode == .off ? false : active.supportsDisplay
    }

    var permissionDenied: Bool {
        active.permissionDenied
    }

    var requiresPairingConfirmation: Bool {
        mode == .live && live.requiresPairingConfirmation
    }

    func setMode(_ mode: GlassesHUDMode) {
        self.mode = mode
        rebindCallbacks()
        if mode == .simulated {
            Task { await mock.connect() }
        }
    }

    func configure() {
        mock.configure()
        live.configure()
        if mode == .simulated {
            Task { await mock.connect() }
        }
    }

    func handleOpenURL(_ url: URL) async {
        await live.handleOpenURL(url)
        if mode == .simulated {
            await mock.handleOpenURL(url)
        }
    }

    func connect() async {
        switch mode {
        case .off:
            mock.isConnected = false
            mock.statusText = "Glasses HUD off"
        case .simulated:
            await mock.connect()
        case .live:
            await live.connect()
        }
    }

    func beginRegistration() async {
        guard mode == .live else {
            await connect()
            return
        }
        await live.beginRegistration()
    }

    func sendHUD(_ snapshot: HUDSnapshot) async {
        guard mode != .off else { return }
        await active.sendHUD(snapshot)
    }

    func sendScorePrompt(hole: Int, par: Int, strokes: Int) async {
        guard mode != .off else { return }
        await active.sendScorePrompt(hole: hole, par: par, strokes: strokes)
    }

    func sleepHUD() async {
        guard mode != .off else { return }
        await active.sleepHUD()
    }

    func recordShotClip(to url: URL, seconds: TimeInterval, onFrame: ((Any) -> Void)?) async throws {
        if mode == .off {
            try await mock.recordShotClip(to: url, seconds: seconds, onFrame: onFrame)
            return
        }
        try await active.recordShotClip(to: url, seconds: seconds, onFrame: onFrame)
    }

    private func rebindCallbacks() {
        mock.onWake = onWake
        mock.onCaptureGesture = onCaptureGesture
        mock.onScoreNudge = onScoreNudge
        mock.onScoreConfirm = onScoreConfirm
        mock.onScorePrompt = onScorePrompt
        mock.onVoiceTrigger = onVoiceTrigger
        mock.onHoleStep = onHoleStep
        live.onWake = onWake
        live.onCaptureGesture = onCaptureGesture
        live.onScoreNudge = onScoreNudge
        live.onScoreConfirm = onScoreConfirm
        live.onScorePrompt = onScorePrompt
        live.onVoiceTrigger = onVoiceTrigger
        live.onHoleStep = onHoleStep
        mock.onSendLogs = onSendLogs
        live.onSendLogs = onSendLogs
        live.onControlsModeChange = onControlsModeChange
    }
}
