import Foundation

@MainActor
final class MockGlassesBridge: GlassesBridging {
    var statusText: String = "Simulator mock glasses"
    var isConnected: Bool = true
    var supportsDisplay: Bool = true
    var permissionDenied: Bool = false
    var onWake: (() -> Void)?
    var onCaptureGesture: (() -> Void)?
    var onScoreNudge: ((Int) -> Void)?
    var onScoreConfirm: (() -> Void)?
    var onScorePrompt: (() -> Void)?
    var onVoiceTrigger: (() -> Void)?
    var onHoleStep: ((Int) -> Void)?
    var onSendLogs: (() -> Void)?
    private(set) var lastHUD: HUDSnapshot?
    private(set) var lastScorePrompt: (hole: Int, par: Int, strokes: Int)?

    func configure() {}

    func handleOpenURL(_ url: URL) async {
        let valid = DeepLinkValidator.isValidMetaCallback(url)
        PairingDiagnostics.shared.log("Simulated callback received: \(PairingDiagnosticsFormat.redactedURL(url)); accepted=\(valid)")
    }

    var requiresPairingConfirmation: Bool { false }

    func connect() async {
        isConnected = true
        statusText = "Simulated HUD Active"
    }

    func beginRegistration() async {
        PairingDiagnostics.shared.log("Simulated registration; Meta AI was not opened")
        await connect()
    }

    func sendHUD(_ snapshot: HUDSnapshot) async {
        lastHUD = snapshot
        if let hole = snapshot.scorePromptHole, let par = snapshot.scorePromptPar, let strokes = snapshot.scorePromptStrokes {
            lastScorePrompt = (hole, par, strokes)
            statusText = "Score H\(hole) · \(strokes)"
        } else {
            statusText = snapshot.sleeping ? "HUD sleeping" : "HUD live · H\(snapshot.hole)"
        }
    }

    func sendScorePrompt(hole: Int, par: Int, strokes: Int) async {
        lastScorePrompt = (hole, par, strokes)
        lastHUD = HUDSnapshot(
            hole: hole, par: par, center: "", back: "", front: "", toPar: "",
            recording: false, sleeping: false, gpsWarning: false,
            scorePromptHole: hole, scorePromptPar: par, scorePromptStrokes: strokes
        )
        statusText = "Score H\(hole) · \(strokes)"
    }

    func sleepHUD() async {
        statusText = "HUD sleeping"
    }

    func recordShotClip(to url: URL, seconds: TimeInterval, onFrame: ((Any) -> Void)?) async throws {
        if permissionDenied { throw GlassesBridgeError.permissionDenied }
        try await SyntheticClipFactory.writeDemoClip(to: url, seconds: seconds)
        _ = onFrame
    }

    /// Swipe right: next hole.
    func simulateSwipeRight() {
        onWake?()
        onHoleStep?(1)
    }

    /// Swipe left: previous hole.
    func simulateSwipeLeft() {
        onWake?()
        onHoleStep?(-1)
    }

    /// Neural Band / temple swipe up: +1 from the current prompt value.
    func simulateSwipeUp() {
        onWake?()
        onScoreNudge?(1)
    }

    /// Neural Band / temple swipe down: −1 from the current prompt value.
    func simulateSwipeDown() {
        onWake?()
        onScoreNudge?(-1)
    }

    /// Tap / pinch confirms the Par-default prompt, or starts score entry.
    func simulateConfirm() {
        onWake?()
        onScoreConfirm?()
    }

    func simulateScoreEntry() {
        onWake?()
        onScorePrompt?()
    }

    func simulateVoiceTrigger() {
        onWake?()
        onVoiceTrigger?()
    }

    func simulateCaptureGesture() {
        onWake?()
        onCaptureGesture?()
    }
}
