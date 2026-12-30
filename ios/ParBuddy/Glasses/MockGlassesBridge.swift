import Foundation

@MainActor
final class MockGlassesBridge: GlassesBridging {
    var statusText: String = "Simulator mock glasses"
    var isConnected: Bool = true
    var supportsDisplay: Bool = true
    var permissionDenied: Bool = false
    var onWake: (() -> Void)?
    var onCaptureGesture: (() -> Void)?
    private(set) var lastHUD: HUDSnapshot?

    func configure() {}

    func handleOpenURL(_ url: URL) async {
        _ = DeepLinkValidator.isValidMetaCallback(url)
    }

    func connect() async {
        isConnected = true
        statusText = "Mock Ray-Ban Display ready"
    }

    func sendHUD(_ snapshot: HUDSnapshot) async {
        lastHUD = snapshot
        statusText = snapshot.sleeping ? "HUD sleeping" : "HUD live · H\(snapshot.hole)"
    }

    func sleepHUD() async {
        statusText = "HUD sleeping"
    }

    func recordShotClip(to url: URL, seconds: TimeInterval, onFrame: ((Any) -> Void)?) async throws {
        if permissionDenied { throw GlassesBridgeError.permissionDenied }
        try await SyntheticClipFactory.writeDemoClip(to: url, seconds: seconds)
        _ = onFrame
    }
}
