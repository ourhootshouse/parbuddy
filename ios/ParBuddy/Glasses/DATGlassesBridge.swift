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
    var onVoiceTrigger: (() -> Void)?

    private var session: DeviceSession?
    private var display: Display?
    private var camera: Camera?
    private var inputs: Inputs?
    private var frameToken: AnyListenerToken?
    private var inputTask: Task<Void, Never>?
    private var sessionTask: Task<Void, Never>?
    private let recorder = ShotClipRecorder()
    private var recording = false
    private var diagnosticTask: Task<Void, Never>?
    private var sessionErrorTask: Task<Void, Never>?
    private var refreshObserver: NSObjectProtocol?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var sdkConfigured = false
    private var awaitingRegistration = false
    private var previousRegistration: RegistrationState?
    private var checkingPermissions = false
    private var diag: PairingDiagnostics { .shared }

    func configure() {
        do {
            try Wearables.configure()
            sdkConfigured = true
            diag.log("Meta SDK configured")
        } catch {
            statusText = "DAT configure failed: \(error.localizedDescription)"
            diag.fail("Meta SDK setup", error: error)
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
        startDiagnostics()
    }

    private func startDiagnostics() {
        guard diagnosticTask == nil else { return }
        diag.refreshPhonePermissions()
        diagnosticTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.refreshDiagnostics()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        let center = NotificationCenter.default
        refreshObserver = center.addObserver(forName: .parbuddyRefreshGlassesDiagnostics, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDiagnostics()
                await self?.refreshGlassesPermissions()
            }
        }
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.awaitingRegistration else { return }
                    self.diag.log("ParBuddy moved to the background while waiting for Meta AI")
                }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.awaitingRegistration {
                        self.diag.log("ParBuddy returned to the foreground; checking registration")
                    }
                    self.refreshDiagnostics()
                }
            },
        ]
    }

    private func refreshDiagnostics() {
        guard sdkConfigured else { return }
        let wearables = Wearables.shared
        let state = wearables.registrationState
        let changed = previousRegistration != nil && previousRegistration != state
        diag.update(registration: String(describing: state), connected: isConnected, session: session.map { String(describing: $0.state) })
        let devices = wearables.devices.map { id -> String in
            guard let d = wearables.deviceForIdentifier(id) else { return "Device \(id.suffix(6))" }
            return "\(d.name) — \(d.deviceType().rawValue), \(d.linkState), compatibility \(d.compatibility()), display \(d.supportsDisplay() ? "yes" : "no")"
        }
        diag.updateDevices(devices)
        if awaitingRegistration && state == .registered {
            diag.log("Meta AI registration completed")
            awaitingRegistration = false
        } else if awaitingRegistration && previousRegistration == .registering && (state == .available || state == .unavailable) && diag.failure == nil {
            awaitingRegistration = false
            let error = NSError(domain: "com.ourhootshouse.parbuddy.pairing", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Meta AI ended registration without registering ParBuddy (state: \(state))."
            ])
            diag.fail("Meta AI registration", error: error)
        }
        previousRegistration = state
        if changed {
            Task { [weak self] in await self?.refreshGlassesPermissions() }
        }
    }

    private func refreshGlassesPermissions() async {
        guard sdkConfigured, !checkingPermissions else { return }
        checkingPermissions = true
        defer { checkingPermissions = false }
        guard Wearables.shared.registrationState == .registered else {
            diag.setPermission("Glasses camera", "Not checked (ParBuddy is not registered)")
            diag.setPermission("Glasses microphone", "Not checked (ParBuddy is not registered)")
            return
        }
        for (permission, name) in [(MWDATCore.Permission.camera, "Glasses camera"), (MWDATCore.Permission.microphone, "Glasses microphone")] {
            do {
                let status = try await Wearables.shared.checkPermissionStatus(permission)
                diag.setPermission(name, String(describing: status))
            } catch {
                diag.setPermission(name, "Unavailable: \(PairingDiagnosticsFormat.describe(error))")
            }
        }
    }

    func handleOpenURL(_ url: URL) async {
        diag.log("Callback received: \(PairingDiagnosticsFormat.redactedURL(url))")
        guard DeepLinkValidator.isValidMetaCallback(url) else {
            statusText = GlassesBridgeError.invalidCallback.localizedDescription
            diag.fail("Meta AI callback", error: GlassesBridgeError.invalidCallback)
            return
        }
        do {
            let handled = try await Wearables.shared.handleUrl(url)
            diag.log("SDK callback result: handled=\(handled); registration=\(Wearables.shared.registrationState)")
            refreshDiagnostics()
            if handled && Wearables.shared.registrationState == .registered {
                await refreshGlassesPermissions()
            }
        } catch {
            statusText = error.localizedDescription
            awaitingRegistration = false
            diag.fail("Meta AI callback", error: error)
        }
    }

    var requiresPairingConfirmation: Bool {
        Wearables.shared.registrationState != .registered
    }

    func connect() async {
        diag.log("Connect requested; registration=\(Wearables.shared.registrationState)")
        do {
            if Wearables.shared.registrationState != .registered {
                isConnected = false
                statusText = "Not paired"
                diag.log("Connect skipped: ParBuddy is not registered")
                return
            }
            try await startSession()
            diag.succeeded()
        } catch {
            statusText = error.localizedDescription
            diag.fail("Connecting to glasses", error: error)
        }
        refreshDiagnostics()
    }

    func beginRegistration() async {
        var startedInMetaAI = false
        do {
            if Wearables.shared.registrationState != .registered {
                awaitingRegistration = true
                diag.log("Asking Meta SDK to open Meta AI URL (\(PairingDiagnostics.metaAIScheme)://); the SDK creates the registration URL. Meta AI installed: \(PairingDiagnostics.metaAIInstalled)")
                try await Wearables.shared.startRegistration()
                startedInMetaAI = true
                diag.log("SDK startRegistration returned; registration=\(Wearables.shared.registrationState)")
                refreshDiagnostics()
            } else {
                diag.log("Already registered; connecting to glasses")
            }
        } catch {
            statusText = error.localizedDescription
            awaitingRegistration = false
            diag.fail("Opening Meta AI to register", error: error)
            refreshDiagnostics()
            return
        }
        do {
            try await startSession()
            if Wearables.shared.registrationState == .registered {
                diag.succeeded()
            }
        } catch {
            statusText = error.localizedDescription
            if startedInMetaAI && awaitingRegistration && Wearables.shared.registrationState != .registered {
                diag.log("Waiting for Meta AI callback; session not started: \(PairingDiagnosticsFormat.describe(error))")
            } else if diag.failure == nil {
                diag.fail("Connecting to glasses", error: error)
            } else {
                diag.log("Connecting to glasses failed: \(PairingDiagnosticsFormat.describe(error))")
            }
        }
        refreshDiagnostics()
    }

    func sendHUD(_ snapshot: HUDSnapshot) async {
        if display == nil {
            try? await startSession()
        }
        guard let display else {
            statusText = "Glasses connected"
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
        do {
            let status = try await wearables.checkPermissionStatus(.camera)
            diag.log("Glasses camera permission checked: \(status)")
            diag.setPermission("Glasses camera", String(describing: status))
            if status != .granted {
                diag.log("Requesting glasses camera permission through Meta AI")
                let requested = try await wearables.requestPermission(.camera)
                diag.log("Glasses camera permission request result: \(requested)")
                diag.setPermission("Glasses camera", String(describing: requested))
                if requested != .granted {
                    permissionDenied = true
                    throw GlassesBridgeError.permissionDenied
                }
            }
        } catch {
            diag.fail("Glasses camera permission", error: error)
            throw error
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
        case .capture(let pressType, _, _):
            switch pressType {
            case .hold, .doublePress:
                onVoiceTrigger?()
            default:
                onCaptureGesture?()
            }
        default:
            break
        }
    }

    private func startSession() async throws {
        if session != nil { return }
        let wearables = Wearables.shared
        let selector = AutoDeviceSelector(wearables: wearables)
        diag.log("Starting glasses session; devices=\(wearables.devices.count)")
        let created: DeviceSession
        do {
            created = try wearables.createSession(deviceSelector: selector)
        } catch {
            diag.log("Creating glasses session failed: \(PairingDiagnosticsFormat.describe(error))")
            throw error
        }
        session = created
        let states = created.stateStream()
        let errors = created.errorStream()
        sessionErrorTask?.cancel()
        sessionErrorTask = Task { [weak self] in
            for await error in errors {
                guard let self else { return }
                self.diag.log("Glasses session error: \(PairingDiagnosticsFormat.describe(error))")
            }
        }
        do {
            try created.start()
        } catch {
            diag.log("Starting glasses session failed: \(PairingDiagnosticsFormat.describe(error))")
            throw error
        }
        sessionTask = Task { [weak self] in
            for await state in states {
                guard let self else { return }
                self.diag.update(session: String(describing: state))
                if state == .started {
                    await self.attachCapabilities(on: created)
                }
                if state == .stopped {
                    self.isConnected = false
                    self.diag.update(connected: false)
                }
            }
        }
        for await state in created.stateStream() {
            if state == .started { break }
            if state == .stopped { throw GlassesBridgeError.notConnected }
        }
        isConnected = true
        statusText = "Glasses connected"
        diag.update(connected: true)
        diag.log("Glasses connected")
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
                diag.log("Attaching glasses display failed: \(PairingDiagnosticsFormat.describe(error))")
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
