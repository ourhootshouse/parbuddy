import Foundation
import MWDATCamera
import MWDATCore
import MWDATDisplay
import MWDATInputs
import UIKit

#if DEBUG
import MWDATMockDevice
#endif

@MainActor
final class DATGlassesBridge: GlassesBridging {
    var statusText: String = "Glasses idle"
    var isConnected: Bool = false
    var supportsDisplay: Bool = false
    var permissionDenied: Bool = false
    var onWake: (() -> Void)?
    var onCaptureGesture: (() -> Void)?
    var onScoreNudge: ((Int) -> Void)?
    var onScoreConfirm: (() -> Void)?
    var onScorePrompt: (() -> Void)?

    private var session: DeviceSession?
    private var display: Display?
    private var camera: Camera?
    private var inputs: Inputs?
    private var frameToken: AnyListenerToken?
    private var inputTask: Task<Void, Never>?
    private var sessionTask: Task<Void, Never>?
    private let recorder = ShotClipRecorder()
    private var recording = false

    func configure() {
        do {
            try Wearables.configure()
        } catch {
            statusText = "DAT configure failed: \(error.localizedDescription)"
        }
        #if DEBUG && targetEnvironment(simulator)
        MockDeviceKit.shared.enable()
        if let glasses = try? MockDeviceKit.shared.pairGlasses(model: .metaRayBanDisplay) {
            glasses.powerOn()
            glasses.unfold()
            glasses.don()
            statusText = "MockDeviceKit Ray-Ban Display"
        }
        #endif
    }

    func handleOpenURL(_ url: URL) async {
        guard DeepLinkValidator.isValidMetaCallback(url) else {
            statusText = GlassesBridgeError.invalidCallback.localizedDescription
            return
        }
        do {
            _ = try await Wearables.shared.handleUrl(url)
        } catch {
            statusText = error.localizedDescription
        }
    }

    var requiresPairingConfirmation: Bool {
        Wearables.shared.registrationState != .registered
    }

    func connect() async {
        do {
            if Wearables.shared.registrationState != .registered {
                isConnected = false
                statusText = "Not paired"
                return
            }
            try await startSession()
        } catch {
            statusText = error.localizedDescription
        }
    }

    func beginRegistration() async {
        do {
            if Wearables.shared.registrationState != .registered {
                try await Wearables.shared.startRegistration()
            }
            try await startSession()
        } catch {
            statusText = error.localizedDescription
        }
    }

    func sendHUD(_ snapshot: HUDSnapshot) async {
        if display == nil {
            try? await startSession()
        }
        guard let display else {
            statusText = "Audio fallback · no display"
            return
        }
        do {
            try await display.send(HUDLayout.yardage(snapshot))
            isConnected = true
            supportsDisplay = true
        } catch {
            statusText = error.localizedDescription
        }
    }

    func sendScorePrompt(hole: Int, par: Int, strokes: Int) async {
        if display == nil {
            try? await startSession()
        }
        guard let display else {
            statusText = "Score H\(hole) · \(strokes)"
            return
        }
        do {
            try await display.send(HUDLayout.scorePrompt(hole: hole, par: par, strokes: strokes))
            statusText = "Score H\(hole) · \(strokes)"
        } catch {
            statusText = error.localizedDescription
        }
    }

    func sleepHUD() async {
        guard let display else { return }
        try? await display.send(HUDLayout.yardage(HUDSnapshot(
            hole: 0, par: 0, center: "", back: "", front: "", toPar: "",
            recording: false, sleeping: true, gpsWarning: false
        )))
        try? await display.clearDisplay()
    }

    func recordShotClip(to url: URL, seconds: TimeInterval, onFrame: ((Any) -> Void)?) async throws {
        let wearables = Wearables.shared
        let status = try await wearables.checkPermissionStatus(.camera)
        if status != .granted {
            let requested = try await wearables.requestPermission(.camera)
            if requested != .granted {
                permissionDenied = true
                throw GlassesBridgeError.permissionDenied
            }
        }
        permissionDenied = false
        try await startSession()
        guard let session else { throw GlassesBridgeError.notConnected }
        if camera == nil {
            let config = StreamConfiguration(videoCodec: .raw, resolution: .low, frameRate: 24)
            camera = try session.addCamera(config: config)
        }
        guard let stream = camera?.stream else { throw GlassesBridgeError.notConnected }
        try recorder.start(to: url, size: CGSize(width: 360, height: 640))
        recording = true
        frameToken = stream.videoFramePublisher.listen { [weak self] frame in
            guard let image = frame.makeUIImage() else { return }
            Task { @MainActor in
                guard let self, self.recording else { return }
                self.recorder.append(image)
                onFrame?(image)
            }
        }
        stream.start()
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        recording = false
        frameToken = nil
        camera?.stop()
        camera = nil
        _ = try await recorder.finish()
    }

    private func handleInput(_ event: InputEvent) {
        onWake?()
        switch event {
        case .nav(let direction, _, _):
            switch direction {
            case .up:
                onScoreNudge?(1)
            case .down:
                onScoreNudge?(-1)
            default:
                break
            }
        case .select:
            onScoreConfirm?()
        case .button:
            onScorePrompt?()
        case .capture:
            onCaptureGesture?()
        default:
            break
        }
    }

    private func startSession() async throws {
        if session != nil { return }
        let wearables = Wearables.shared
        let selector = AutoDeviceSelector(wearables: wearables)
        let created = try wearables.createSession(deviceSelector: selector)
        session = created
        let states = created.stateStream()
        try created.start()
        sessionTask = Task { [weak self] in
            for await state in states {
                guard let self else { return }
                if state == .started {
                    await self.attachCapabilities(on: created)
                }
                if state == .stopped {
                    self.isConnected = false
                }
            }
        }
        for await state in created.stateStream() {
            if state == .started { break }
            if state == .stopped { throw GlassesBridgeError.notConnected }
        }
        isConnected = true
        statusText = "Glasses connected"
    }

    private func attachCapabilities(on session: DeviceSession) async {
        let displayCapable = Wearables.shared.devices.contains { id in
            Wearables.shared.deviceForIdentifier(id)?.supportsDisplay() == true
        }
        if display == nil, displayCapable {
            do {
                let cap = try session.addDisplay()
                cap.start()
                display = cap
                supportsDisplay = true
            } catch {
                supportsDisplay = false
            }
        }
        if inputs == nil {
            let configuration = InputsConfiguration(
                sources: [.captouch, .captureButton, .actionButton],
                consumeBack: false
            )
            if let attached = try? session.addInputs(configuration: configuration) {
                inputs = attached
                inputTask = Task { [weak self] in
                    for await event in attached.events {
                        guard let self else { return }
                        self.handleInput(event)
                    }
                }
            }
        }
    }
}
