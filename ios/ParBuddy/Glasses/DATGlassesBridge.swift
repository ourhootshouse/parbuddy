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
    var onHoleStep: ((Int) -> Void)?
    var onSendLogs: (() -> Void)?
    /// Called when the glasses switch between controls and display-only mode.
    var onControlsModeChange: ((_ controlsEnabled: Bool, _ automatic: Bool) -> Void)?

    private var session: DeviceSession?
    private var controlsFallback = GlassesDisplayOnlyFallback()
    /// Last yardage HUD the round sent, so display-only mode can keep distance up instead of a score prompt.
    private var lastYardageSnapshot: HUDSnapshot?
    var glassesControlsEnabled: Bool { GlassesControlsSetting.isEnabled() }
    private var display: Display?
    private var camera: Camera?
    private var inputs: Inputs?
    private var frameToken: AnyListenerToken?
    private var inputTask: Task<Void, Never>?
    private var inputsStateToken: AnyListenerToken?
    private var inputsErrorToken: AnyListenerToken?
    private var inputsGeneration = 0
    private var inputsRetryTask: Task<Void, Never>?
    private var inputsRetryPolicy = GlassesInputsRetryPolicy()
    private var displayStateToken: AnyListenerToken?
    private var displayGeneration = 0
    private var displayRecoveryTask: Task<Void, Never>?
    private var displayRecoveryAttempts = 0
    /// What the round wants on the glasses, so it can be re-pushed after a display restart.
    private var desiredContent: GlassesDisplayContent?
    /// What the glasses are actually showing (nil = unknown, force a send).
    private var shownContent: GlassesDisplayContent?
    private var lastDisplaySend: Date?
    private var displaySendTask: Task<Void, Never>?
    private var displaySendPending = false
    private var inputsPermissionDenied = false
    private var loggedSleepSkip = false
    private var lastDeferredLog: String?
    private var displayWatchdogTask: Task<Void, Never>?
    private var lastVisibleContent: GlassesDisplayContent?
    private var lastRecoveryLimitAt: Date?
    private var inputEventCount = 0
    private var sessionPaused = false
    private var captureShortPressTask: Task<Void, Never>?
    private var inputMapper = GlassesInputMapper()
    private var donTokens: [AnyListenerToken] = []
    private var donStates: [DeviceIdentifier: DonState] = [:]
    private var donListenersRegistered = false
    private var sessionTask: Task<Void, Never>?
    /// True from createSession until the session reaches started or fails.
    private var sessionStartInFlight = false
    private var reconnectPolicy = GlassesSessionReconnectPolicy()
    private var reconnectTask: Task<Void, Never>?
    private var inputsActiveSince: Date?
    private var lastPerformedAction: GlassesInputAction?
    private var lastPerformedAt: Date?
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
                    GlassesHealthRecorder.shared.backgrounded()
                    guard let self, self.awaitingRegistration else { return }
                    self.diag.log("ParBuddy moved to the background while waiting for Meta AI")
                }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    // Coming back to the app: make sure the glasses still show the HUD.
                    if self.session?.state == .started {
                        self.shownContent = nil
                        if let display = self.display, display.state == .stopped {
                            self.recoverDisplay(reason: "app became active")
                        } else {
                            self.scheduleDisplaySend(reason: "app became active")
                        }
                    }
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
        GlassesHealthRecorder.shared.syncLiveState = { [weak self] in
            guard let self else { return (session: false, display: false) }
            return (session: self.session?.state == .started, display: self.display?.state == .started)
        }
        diag.log("Connect requested; registration=\(Wearables.shared.registrationState)")
        reconnectPolicy.userRequestedConnect()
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
            guard await startSessionIfAllowed(automatic: true) else { return }
        }
        guard display != nil else {
            statusText = "Glasses connected"
            return
        }
        lastYardageSnapshot = snapshot
        GlassesHealthRecorder.shared.syncLiveState = { [weak self] in
            guard let self else { return (session: false, display: false) }
            return (session: self.session?.state == .started, display: self.display?.state == .started)
        }
        desiredContent = .hud(snapshot, fallbackButtons: wantsFallbackButtons)
        var measured = snapshot
        if measured.sleeping, !GlassesDisplayPolicy.allowsSleepClear(inputsActive: inputsActive) {
            measured.sleeping = false
        }
        let measuredContent: GlassesDisplayContent = measured.sleeping ? .cleared : .hud(measured, fallbackButtons: wantsFallbackButtons)
        if GlassesDisplayPolicy.shouldSend(measuredContent, current: shownContent) {
            GlassesHealthRecorder.shared.hudRequested()
        }
        scheduleDisplaySend(reason: "HUD update")
    }

    func sendScorePrompt(hole: Int, par: Int, strokes: Int) async {
        if display == nil {
            guard await startSessionIfAllowed(automatic: true) else { return }
        }
        guard display != nil else {
            statusText = "Score H\(hole) · \(strokes)"
            return
        }
        if !glassesControlsEnabled, lastYardageSnapshot == nil,
           case .hud(let shown, _)? = lastVisibleContent, shown.scorePromptHole == nil {
            lastYardageSnapshot = shown
        }
        if !glassesControlsEnabled, let yardage = lastYardageSnapshot {
            // Display-only: the glasses keep showing distance; scoring happens on the phone.
            desiredContent = .hud(yardage, fallbackButtons: wantsFallbackButtons)
            scheduleDisplaySend(reason: "score prompt (display-only, showing yardage)")
            return
        }
        var snapshot = HUDSnapshot(
            hole: hole, par: par, center: "", back: "", front: "", toPar: "",
            recording: false, sleeping: false, gpsWarning: false
        )
        snapshot.scorePromptHole = hole
        snapshot.scorePromptPar = par
        snapshot.scorePromptStrokes = strokes
        desiredContent = .hud(snapshot, fallbackButtons: wantsFallbackButtons)
        statusText = "Score H\(hole) · \(strokes)"
        scheduleDisplaySend(reason: "score prompt")
    }

    /// Display buttons work independently of the beta Inputs capability.
    /// Show them only while the Inputs capability is unavailable or inactive.
    private var inputsActive: Bool {
        if let inputs, inputs.state == .active { return true }
        return false
    }

    private var wantsFallbackButtons: Bool { !inputsActive }

    private var displayFallback: HUDFallback? {
        guard wantsFallbackButtons else { return nil }
        return HUDFallback { [weak self] action in
            Task { @MainActor in
                guard let self else { return }
                self.diag.log("Glasses display button: \(action.logDescription)")
                self.perform(action)
            }
        }
    }

    func sleepHUD() async {
        guard display != nil else { return }
        guard GlassesDisplayPolicy.allowsSleepClear(inputsActive: inputsActive) else {
            // Clearing the display also removes the on-display buttons, and without
            // inputs nothing on the glasses could wake the HUD again.
            if shownContent != .cleared, !loggedSleepSkip {
                loggedSleepSkip = true
                diag.log("Glasses display: keeping the HUD visible instead of sleeping it (glasses inputs inactive, on-display buttons are the only controls)")
            }
            return
        }
        // Don't blank the glasses. A cleared display is no longer "interactive display
        // content", and Meta then reserves temple taps as session controls (a tap pauses
        // or resumes the session, tap-and-hold stops it). Corey's logs show the session
        // ending a few seconds after most "HUD cleared for sleep" events. Leaving the last
        // HUD frame up keeps the display interactive and avoids the on/off flicker.
        if shownContent == .cleared, let last = lastVisibleContent {
            desiredContent = last
            scheduleDisplaySend(reason: "sleep: restore last HUD")
        } else {
            diag.log("Glasses display: keeping the last HUD frame instead of clearing it for sleep")
        }
    }

    /// Coalesces bursts of HUD updates and spaces sends at least `minimumSendInterval` apart.
    private func scheduleDisplaySend(reason: String) {
        guard display != nil else { return }
        displaySendPending = true
        guard displaySendTask == nil else { return }
        displaySendTask = Task { [weak self] in
            while let self, self.displaySendPending {
                let delay = GlassesDisplayPolicy.delayBeforeSend(lastSend: self.lastDisplaySend, now: Date())
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                }
                guard !Task.isCancelled else { return }
                self.displaySendPending = false
                await self.flushDisplaySend(reason: reason)
            }
            self?.displaySendTask = nil
        }
    }

    private func flushDisplaySend(reason: String) async {
        guard let display, let desired = desiredContent else { return }
        // The fallback buttons depend on whether inputs are active right now.
        let content: GlassesDisplayContent
        switch desired {
        case .hud(var snapshot, _):
            if snapshot.sleeping, !GlassesDisplayPolicy.allowsSleepClear(inputsActive: inputsActive) {
                snapshot.sleeping = false
            }
            content = snapshot.sleeping ? .cleared : .hud(snapshot, fallbackButtons: wantsFallbackButtons)
        case .cleared:
            content = .cleared
        }
        if content == .cleared, !GlassesDisplayPolicy.allowsSleepClear(inputsActive: inputsActive) {
            return
        }
        guard GlassesDisplayPolicy.shouldSend(content, current: shownContent) else {
            GlassesHealthRecorder.shared.hudUnchanged()
            return
        }
        if display.state != .started {
            let deferred = "Glasses display: send deferred, display state \(display.state)"
            if deferred != lastDeferredLog {
                lastDeferredLog = deferred
                diag.log("\(deferred) (\(reason))")
            }
            if display.state == .stopped {
                recoverDisplay(reason: "send while stopped")
            }
            return
        }
        do {
            switch content {
            case .hud(let snapshot, let fallback):
                try await display.send(HUDLayout.yardage(snapshot, fallback: fallback ? displayFallback : nil))
                GlassesHealthRecorder.shared.hudAcknowledged()
                isConnected = true
                supportsDisplay = true
            case .cleared:
                try await display.send(HUDLayout.yardage(HUDSnapshot(
                    hole: 0, par: 0, center: "", back: "", front: "", toPar: "",
                    recording: false, sleeping: true, gpsWarning: false
                )))
                try await display.clearDisplay()
                diag.log("Glasses display: HUD cleared for sleep")
            }
            shownContent = content
            if case .hud = content { lastVisibleContent = content }
            lastDisplaySend = Date()
        } catch {
            shownContent = nil
            statusText = error.localizedDescription
            diag.log("Glasses display: send failed (\(reason)): \(PairingDiagnosticsFormat.describe(error)); state \(display.state)")
            recoverDisplay(reason: "send failed")
        }
    }

    private func observeDisplay(_ cap: Display) {
        displayGeneration += 1
        let generation = displayGeneration
        diag.log("Glasses display: attached; state \(cap.state)")
        displayStateToken = cap.statePublisher.listen { [weak self] state in
            Task { @MainActor in
                guard let self, self.displayGeneration == generation else { return }
                self.diag.log("Glasses display state: \(state)")
                switch state {
                case .started:
                    GlassesHealthRecorder.shared.displayVisible(true)
                    self.displayRecoveryAttempts = 0
                    self.lastDeferredLog = nil
                    self.shownContent = nil
                    self.scheduleDisplaySend(reason: "display started")
                case .stopped:
                    GlassesHealthRecorder.shared.displayVisible(false)
                    self.shownContent = nil
                    if self.session?.state == .started {
                        self.recoverDisplay(reason: "display stopped")
                    }
                default:
                    break
                }
            }
        }
    }

    /// Restarts a stopped display and re-pushes the HUD the round wants.
    /// Periodically makes sure the glasses still show what the round wants.
    /// Covers silent blanks: the glasses display sleeping, content dropped without a
    /// state change, or a send that never reached the glasses.
    private func startDisplayWatchdog() {
        guard displayWatchdogTask == nil else { return }
        displayWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.displayWatchdogTick()
            }
        }
    }

    private func displayWatchdogTick() {
        guard let session, session.state == .started, !sessionPaused else { return }
        guard let desired = desiredContent else { return }
        guard let display else {
            let capable = Wearables.shared.devices.contains { Wearables.shared.deviceForIdentifier($0)?.supportsDisplay() == true }
            if capable { recoverDisplay(reason: "watchdog: no display attached") }
            return
        }
        if display.state == .stopped {
            diag.log("Glasses display: watchdog found display stopped; restarting")
            recoverDisplay(reason: "watchdog: display stopped")
            return
        }
        guard display.state == .started else { return }
        let wantsVisible: Bool
        switch desired {
        case .hud(let snapshot, _):
            wantsVisible = !snapshot.sleeping || !GlassesDisplayPolicy.allowsSleepClear(inputsActive: inputsActive)
        case .cleared:
            wantsVisible = !GlassesDisplayPolicy.allowsSleepClear(inputsActive: inputsActive)
        }
        if wantsVisible, shownContent == nil || shownContent == .cleared {
            diag.log("Glasses display: watchdog re-pushing the HUD (display shows \(shownContent == .cleared ? "cleared" : "unknown") content)")
            if case .cleared = desired { desiredContent = lastVisibleContent ?? desired }
            scheduleDisplaySend(reason: "watchdog")
            return
        }
        // Silent-blank safety net: redraw unchanged content every 20 seconds while the HUD should be visible.
        if wantsVisible, let last = lastDisplaySend, Date().timeIntervalSince(last) >= 20 {
            shownContent = nil
            scheduleDisplaySend(reason: "watchdog refresh")
        }
    }

    private func recoverDisplay(reason: String) {
        guard displayRecoveryTask == nil else { return }
        guard let session, session.state == .started else { return }
        if displayRecoveryAttempts >= 5 {
            // Keep trying slowly instead of giving up for the rest of the session.
            if let last = lastRecoveryLimitAt, Date().timeIntervalSince(last) < 30 { return }
            lastRecoveryLimitAt = Date()
            displayRecoveryAttempts = 0
            diag.log("Glasses display: recovery limit reached (\(reason)); trying again after a pause")
        }
        displayRecoveryAttempts += 1
        let attempt = displayRecoveryAttempts
        displayRecoveryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000)
            guard let self else { return }
            self.displayRecoveryTask = nil
            guard let session = self.session, session.state == .started else { return }
            self.diag.log("Glasses display: recovering (\(reason), attempt \(attempt)); state \(self.display.map { String(describing: $0.state) } ?? "none")")
            if self.display == nil || self.display?.state == .stopped {
                if self.display == nil {
                    do {
                        let cap = try session.addDisplay()
                        self.display = cap
                        self.observeDisplay(cap)
                    } catch {
                        self.diag.log("Glasses display: re-attach failed: \(PairingDiagnosticsFormat.describe(error))")
                        return
                    }
                }
                self.display?.start()
            }
            self.shownContent = nil
            self.scheduleDisplaySend(reason: "display recovery")
        }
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

    private var scorePromptShowing: Bool {
        if case .hud(let snapshot, _) = desiredContent { return snapshot.scorePromptHole != nil }
        return false
    }

    private func handleInput(_ event: InputEvent) {
        inputEventCount += 1
        inputsRetryPolicy.recordActive()
        let input = GlassesInput(event)
        var action = inputMapper.action(for: input)
        let now = Date()
        var note = ""
        if action != .none {
            if GlassesInputGuard.isSettling(inputsActiveSince: inputsActiveSince, now: now) {
                note = " [ignored: within 1.5s of inputs starting]"
                action = .none
            } else if GlassesInputGuard.isDuplicate(action: action, lastAction: lastPerformedAction, lastAt: lastPerformedAt, now: now) {
                note = " [ignored: repeated too quickly]"
                action = .none
            } else if action == .scoreConfirm,
                      case .select(let source) = input,
                      !GlassesInputGuard.selectMayOpenScoreEntry(source: InputSourceKind(source)) {
                // Also while score entry is open: a stray band tap must not save a score.
                note = scorePromptShowing
                    ? " [ignored: only the action button or a touchpad double-tap confirms a score]"
                    : " [ignored: only the action button or a touchpad double-tap opens score entry]"
                action = .none
            } else if case .scoreNudge = action, !scorePromptShowing {
                note = " [ignored: score entry is not open, so this cannot change or open a score]"
                action = .none
            }
        }
        // Raw event with its source and type, plus what the app did with it.
        diag.log("Glasses input #\(inputEventCount): raw \(Self.rawDescription(event)) | \(input.logDescription) → \(action.logDescription)\(note)")
        GlassesHealthRecorder.shared.input(source: String(describing: event.source), type: input.logDescription, ignored: !note.isEmpty)
        if action != .none {
            lastPerformedAction = action
            lastPerformedAt = now
        }
        // Meta sends a SHORT_PRESS right before a DOUBLE_PRESS on the capture button.
        // Hold the short press briefly so a double-press starts voice instead of a clip.
        if case .capture(.shortPress, _) = input {
            captureShortPressTask?.cancel()
            captureShortPressTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self, !Task.isCancelled else { return }
                self.captureShortPressTask = nil
                self.perform(.captureClip)
            }
            return
        }
        if case .capture(.doublePress, _) = input, let pending = captureShortPressTask {
            pending.cancel()
            captureShortPressTask = nil
            diag.log("Glasses input: dropped the short press that preceded the double-press")
        }
        perform(action)
    }

    private static func rawDescription(_ event: InputEvent) -> String {
        let base: String
        switch event {
        case .nav(let direction, let source, _):
            base = "nav \(direction) source=\(source)"
        case .select(let source, _):
            base = "select source=\(source)"
        case .back(let source, _):
            base = "back source=\(source)"
        case .button(let type, let source, _):
            base = "button \(type) source=\(source)"
        case .capture(let press, let source, _):
            base = "capture \(press) source=\(source)"
        case .drag(let action, let x, let y, let dx, let dy, let source, _):
            base = "drag \(action) x=\(x) y=\(y) dx=\(dx) dy=\(dy) source=\(source)"
        @unknown default:
            base = "unknown source=\(event.source)"
        }
        return "\(base) t=\(event.timestampMs)"
    }

    private func perform(_ action: GlassesInputAction) {
        guard action != .none else { return }
        onWake?()
        switch action {
        case .scoreNudge(let delta):
            onScoreNudge?(delta)
        case .scoreConfirm:
            if !scorePromptShowing {
                GlassesHealthRecorder.shared.scoreEntryOpened()
            }
            onScoreConfirm?()
        case .scorePrompt:
            GlassesHealthRecorder.shared.scoreEntryOpened()
            onScorePrompt?()
        case .voice:
            onVoiceTrigger?()
        case .captureClip:
            onCaptureGesture?()
        case .holeStep(let delta):
            onHoleStep?(delta)
        case .sendLogs:
            diag.log("Glasses display: Send logs button pressed")
            onSendLogs?()
        case .wake:
            diag.log("Glasses display: Refresh button pressed; redrawing the HUD")
            shownContent = nil
            if let display, display.state == .stopped {
                recoverDisplay(reason: "refresh button")
            } else {
                scheduleDisplaySend(reason: "refresh button")
            }
        case .none:
            break
        }
    }

    /// Automatic callers (HUD updates) respect the reconnect backoff and never start a
    /// second session while one is starting or alive. Returns true when a display exists.
    private func startSessionIfAllowed(automatic: Bool) async -> Bool {
        if let session, session.state != .stopped, display != nil { return true }
        if sessionStartInFlight {
            diag.log("Glasses session: start already in progress; not starting another")
            return display != nil
        }
        if automatic, !reconnectPolicy.allowsAutomaticStart(now: Date()) {
            scheduleReconnect()
            return false
        }
        try? await startSession()
        return display != nil
    }

    /// Restarts the session once the backoff has passed, instead of on the next HUD update.
    private func scheduleReconnect() {
        guard reconnectTask == nil else { return }
        let delay = reconnectPolicy.automaticRetryDelay(now: Date())
        guard delay > 0 else { return }
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self else { return }
            self.reconnectTask = nil
            guard !Task.isCancelled else { return }
            if let session = self.session, session.state != .stopped { return }
            guard self.isAnyGlassesDonned else {
                self.diag.log("Glasses session: not restarting while the glasses are off")
                return
            }
            self.diag.log("Glasses session: restarting after backoff (drop \(self.reconnectPolicy.consecutiveDrops))")
            _ = await self.startSessionIfAllowed(automatic: true)
        }
    }

    private func startSession() async throws {
        if sessionStartInFlight {
            diag.log("Glasses session: start already in progress; not starting another")
            return
        }
        if let existing = session {
            if existing.state != .stopped {
                // The session is alive; make sure inputs are attached (they can drop after a doff or resume).
                if existing.state == .started, inputs == nil, inputsRetryPolicy.allowsAttach, glassesControlsEnabled {
                    await attachInputs(on: existing, reason: "HUD refresh found inputs detached")
                }
                if existing.state == .started, let display, display.state == .stopped {
                    recoverDisplay(reason: "display stopped at refresh")
                }
                return
            }
            diag.log("Previous glasses session is stopped; creating a new one")
            clearSessionState()
        }
        sessionStartInFlight = true
        defer { sessionStartInFlight = false }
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
        inputsRetryPolicy.newSession()
        displayRecoveryAttempts = 0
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
                guard self.session === created else { return }
                self.diag.update(session: String(describing: state))
                self.diag.log("Device session state: \(state)")
                switch state {
                case .started:
                    self.isConnected = true
                    GlassesHealthRecorder.shared.syncLiveState = { [weak self] in
                        guard let self else { return (session: false, display: false) }
                        return (session: self.session?.state == .started, display: self.display?.state == .started)
                    }
                    GlassesHealthRecorder.shared.sessionStarted()
                    self.reconnectPolicy.sessionStarted(now: Date())
                    let resumed = self.sessionPaused
                    self.sessionPaused = false
                    await self.attachCapabilities(on: created, restartInputs: resumed)
                case .paused:
                    // Beta capabilities (inputs) don't resume properly; re-add them on resume.
                    self.sessionPaused = true
                    self.diag.log("Glasses session paused")
                case .stopped:
                    self.isConnected = false
                    self.diag.update(connected: false)
                    self.diag.log("Glasses session stopped; inputs detached")
                    if self.session === created {
                        self.clearSessionState()
                        self.reconnectPolicy.sessionEndedByDevice(now: Date())
                        GlassesHealthRecorder.shared.sessionEndedByDevice()
                        self.noteSessionDrop()
                        self.diag.log("Glasses session: waiting \(Int(self.reconnectPolicy.automaticRetryDelay(now: Date()).rounded()))s before restarting (backoff)")
                        self.scheduleReconnect()
                    }
                default:
                    break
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

    private func clearSessionState() {
        detachInputs(reason: "session cleared")
        displayGeneration += 1
        displayStateToken = nil
        displayRecoveryTask?.cancel()
        displayRecoveryTask = nil
        displayWatchdogTask?.cancel()
        displayWatchdogTask = nil
        display = nil
        shownContent = nil
        session = nil
        sessionPaused = false
    }

    private func attachCapabilities(on session: DeviceSession, restartInputs: Bool = false) async {
        let displayCapable = Wearables.shared.devices.contains { id in
            Wearables.shared.deviceForIdentifier(id)?.supportsDisplay() == true
        }
        if display == nil, displayCapable {
            do {
                let cap = try session.addDisplay()
                display = cap
                observeDisplay(cap)
                cap.start()
                startDisplayWatchdog()
                supportsDisplay = true
            } catch {
                supportsDisplay = false
                diag.log("Attaching glasses display failed: \(PairingDiagnosticsFormat.describe(error))")
            }
        }
        if let display, display.state == .stopped || display.state == .stopping {
            diag.log("Glasses display: restarting after session \(restartInputs ? "resume" : "start"); state \(display.state)")
            display.start()
        }
        if restartInputs {
            // Beta capabilities may not resume properly; re-push the HUD once the display is up.
            shownContent = nil
            scheduleDisplaySend(reason: "session resumed")
        }
        registerDonListeners()
        if restartInputs, inputs != nil {
            diag.log("Glasses session resumed; re-adding inputs")
            detachInputs(reason: "session resumed")
        }
        await attachInputs(on: session, reason: restartInputs ? "session resumed" : "session started")
    }

    private static let inputSources: Set<MWDATInputs.InputSource> = [.captouch, .neuralBand, .captureButton, .actionButton, .neuralBandDrag]

    private func attachInputs(on session: DeviceSession, reason: String) async {
        guard inputs == nil else { return }
        guard glassesControlsEnabled else {
            diag.setInputsStatus("Not attached (display-only mode; Glasses controls (beta) is off)")
            return
        }
        guard inputsRetryPolicy.allowsAttach else {
            diag.setInputsStatus("Not attached (input permission not granted for this app; using on-display buttons)")
            return
        }
        guard session.state == .started else {
            diag.setInputsStatus("Not attached (session \(session.state))")
            return
        }
        inputsRetryTask?.cancel()
        inputsRetryTask = nil
        let sourceList = "captouch, neuralBand, captureButton, actionButton, neuralBandDrag"
        let configuration = InputsConfiguration(sources: Self.inputSources, consumeBack: false)
        do {
            guard let attached = try session.addInputs(configuration: configuration) else {
                diag.recordInputsFailure("addInputs returned nil; the device session was not started")
                diag.setInputsStatus("Failed: addInputs returned nil (\(reason))")
                diag.log("Attaching glasses inputs returned nil (\(reason))")
                if self.inputsRetryPolicy.recordFailure(.transient) { scheduleInputsRetry(on: session) }
                return
            }
            inputs = attached
            inputsGeneration += 1
            let generation = inputsGeneration
            diag.setInputsStatus("Attached (\(reason)); state \(attached.state); sources \(sourceList)")
            diag.log("Glasses inputs attached (\(reason)); state=\(attached.state); sources=\(sourceList)")
            inputsStateToken = attached.statePublisher.listen { [weak self] state in
                Task { @MainActor in
                    guard let self, self.inputsGeneration == generation else { return }
                    self.diag.log("Glasses inputs state: \(state)")
                    self.diag.setInputsStatus("Attached; state \(state); events received \(self.inputEventCount)")
                    if state == .active {
                        self.inputsActiveSince = Date()
                        self.inputsRetryPolicy.recordActive()
                    } else if state == .inactive || state == .deactivating {
                        self.inputsActiveSince = nil
                        if self.inputsPermissionDenied {
                            self.inputsPermissionDenied = false
                            self.diag.setInputsPermissionDenied(false)
                        }
                    }
                    // Fallback buttons appear or disappear with the inputs state.
                    self.shownContent = nil
                    self.scheduleDisplaySend(reason: "inputs state \(state)")
                }
            }
            inputsErrorToken = attached.errorPublisher.listen { [weak self] error in
                Task { @MainActor in
                    guard let self, self.inputsGeneration == generation else { return }
                    self.diag.recordInputsFailure("\(error) — \(error.description)")
                    self.diag.log("Glasses inputs error: \(error) — \(error.description)")
                    self.detachInputs(reason: "inputs error \(error)")
                    let failure: GlassesInputsFailure = error == .permissionDenied ? .permissionDenied : .transient
                    let retry = self.inputsRetryPolicy.recordFailure(failure)
                    if failure == .permissionDenied {
                        self.inputsPermissionDenied = true
                        self.diag.setInputsPermissionDenied(true)
                        self.diag.log("Glasses inputs: permission denied means the Inputs capability is not enabled for ParBuddy in the Meta Wearables Developer Center; not retrying until a new session starts. On-display buttons stay available.")
                    }
                    // Buttons must be on the display now that inputs are unavailable.
                    self.scheduleDisplaySend(reason: "inputs error")
                    if retry, let current = self.session, current.state == .started {
                        self.scheduleInputsRetry(on: current)
                    } else if !retry {
                        self.diag.log("Glasses inputs: not retrying (\(failure == .permissionDenied ? "permission denied" : "retry limit reached")); on-display buttons stay available")
                    }
                }
            }
            inputTask = Task { [weak self] in
                for await event in attached.events {
                    guard let self else { return }
                    guard self.inputsGeneration == generation else { return }
                    self.handleInput(event)
                }
                guard let self, self.inputsGeneration == generation else { return }
                self.diag.log("Glasses input event stream ended (inputs removed, glasses doffed, or a terminal error)")
                self.detachInputs(reason: "event stream ended")
                self.scheduleDisplaySend(reason: "inputs ended")
                if let current = self.session, current.state == .started, self.isAnyGlassesDonned,
                   self.inputsRetryPolicy.recordFailure(.transient) {
                    self.scheduleInputsRetry(on: current)
                }
            }
        } catch {
            diag.recordInputsFailure(PairingDiagnosticsFormat.describe(error))
            diag.setInputsStatus("Failed: \(PairingDiagnosticsFormat.describe(error)) (\(reason))")
            diag.log("Attaching glasses inputs failed (\(reason)): \(PairingDiagnosticsFormat.describe(error))")
            if inputsRetryPolicy.recordFailure(.transient) { scheduleInputsRetry(on: session) }
        }
    }

    private func detachInputs(reason: String) {
        inputsActiveSince = nil
        inputsGeneration += 1
        inputTask?.cancel()
        inputTask = nil
        inputsStateToken = nil
        inputsErrorToken = nil
        if inputs != nil {
            inputs = nil
            if let session, session.state != .stopped {
                try? session.removeInputs()
            }
            diag.log("Glasses inputs detached: \(reason)")
        }
        diag.setInputsStatus("Not attached (\(reason))")
    }

    private func scheduleInputsRetry(on session: DeviceSession) {
        guard inputsRetryPolicy.allowsAttach, glassesControlsEnabled else { return }
        let attempt = max(1, inputsRetryPolicy.transientFailures)
        let delay = UInt64(attempt) * 2_000_000_000
        inputsRetryTask?.cancel()
        inputsRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled else { return }
            guard self.session === session, session.state == .started, self.inputs == nil else { return }
            self.diag.log("Retrying glasses inputs attachment (attempt \(attempt))")
            await self.attachInputs(on: session, reason: "retry \(attempt)")
        }
    }

    private var isAnyGlassesDonned: Bool {
        donStates.isEmpty || donStates.values.contains { $0 != .doffed }
    }

    private func registerDonListeners() {
        let wearables = Wearables.shared
        for id in wearables.devices where donStates[id] == nil || !donListenersRegistered {
            guard let device = wearables.deviceForIdentifier(id) else { continue }
            donStates[id] = device.donState
            let token = device.addDeviceStateListener { [weak self] state in
                Task { @MainActor in
                    self?.handleDonState(state.donState, device: id)
                }
            }
            donTokens.append(token)
        }
        donListenersRegistered = true
    }

    private func handleDonState(_ state: DonState, device: DeviceIdentifier) {
        let previous = donStates[device]
        guard previous != state else { return }
        donStates[device] = state
        diag.log("Glasses wear state: \(previous.map { String(describing: $0) } ?? "unknown") → \(state)")
        // Known SDK issue: inputs stop working after the glasses are taken off and put back on.
        if state == .donned, previous == .doffed, let session, session.state == .started {
            if inputsRetryPolicy.allowsAttach {
                detachInputs(reason: "glasses worn again")
                Task { await self.attachInputs(on: session, reason: "glasses worn again") }
            }
            // Re-push the HUD in case the display went idle while the glasses were off.
            shownContent = nil
            if let display, display.state == .stopped {
                recoverDisplay(reason: "glasses worn again")
            } else {
                scheduleDisplaySend(reason: "glasses worn again")
            }
        }
    }


    // MARK: - Glasses controls (beta) and display-only fallback

    private func noteSessionDrop() {
        guard glassesControlsEnabled else { return }
        guard isAnyGlassesDonned else {
            diag.log("Glasses session ended while the glasses were off; not counting it toward display-only mode")
            return
        }
        if controlsFallback.recordDrop(now: Date()) {
            let drops = controlsFallback.dropTimes.count
            setGlassesControls(enabled: false, reason: "the glasses ended the session \(drops) times within a minute", automatic: true)
        } else {
            diag.log("Glasses session drop 1 of \(GlassesDisplayOnlyFallback.dropThreshold) within a minute; glasses controls stay on")
        }
    }

    /// Turns glasses controls on or off. Off = display-only: Inputs detached, yardage HUD only.
    func setGlassesControls(enabled: Bool, reason: String, automatic: Bool) {
        let wasEnabled = glassesControlsEnabled
        GlassesControlsSetting.setEnabled(enabled)
        controlsFallback.reset()
        if enabled {
            diag.log("Glasses mode switch: controls on (\(reason)); attaching inputs")
            if let session, session.state == .started, inputs == nil {
                inputsRetryPolicy.newSession()
                Task { await self.attachInputs(on: session, reason: "glasses controls turned on") }
            }
        } else {
            inputsRetryTask?.cancel()
            inputsRetryTask = nil
            detachInputs(reason: "display-only mode")
            diag.log("Glasses mode switch: display-only (\(reason)); inputs detached, yardage HUD only, phone controls unchanged")
            if automatic { GlassesHealthRecorder.shared.displayOnlySwitch() }
            if let yardage = lastYardageSnapshot {
                desiredContent = .hud(yardage, fallbackButtons: true)
            }
        }
        // Inputs state changes which buttons the HUD shows; redraw the yardage.
        shownContent = nil
        scheduleDisplaySend(reason: enabled ? "glasses controls on" : "display-only mode")
        if wasEnabled != enabled || automatic {
            onControlsModeChange?(enabled, automatic)
        }
    }
}
