import AVFoundation
import Foundation
import MediaPlayer
import Speech

enum VoiceListeningState: Equatable, Sendable {
    case off
    case standbyWakeWord
    case listeningCommand
    case unavailable(String)

    var label: String {
        switch self {
        case .off: return "Voice Off"
        case .standbyWakeWord: return "Say \"ParBuddy\""
        case .listeningCommand: return "Listening…"
        case .unavailable(let reason): return reason
        }
    }

    var isActive: Bool {
        switch self {
        case .standbyWakeWord, .listeningCommand: return true
        case .off, .unavailable: return false
        }
    }
}

/// Manages hands-free voice scoring over Meta Ray-Ban glasses Bluetooth HFP mic
/// (with automatic iPhone mic fallback), on-device SFSpeechRecognizer,
/// wake-phrase detection ("ParBuddy"), and AirPods/headset remote triggers.
@MainActor
final class VoiceScoringController: ObservableObject {
    @Published private(set) var state: VoiceListeningState = .off {
        didSet {
            if state != oldValue {
                let route = AVAudioSession.sharedInstance().currentRoute
                let inputs = route.inputs.map { "\($0.portType.rawValue)" }.joined(separator: ",")
                let outputs = route.outputs.map { "\($0.portType.rawValue)" }.joined(separator: ",")
                PairingDiagnostics.shared.log("Voice recognizer state: \(oldValue) -> \(state) (in=\(inputs.isEmpty ? "none" : inputs), out=\(outputs.isEmpty ? "none" : outputs))")
            }
        }
    }
    @Published private(set) var activeInputRouteLabel: String = "iPhone Mic"
    @Published private(set) var isUsingGlassesMic: Bool = false
    @Published private(set) var lastHeardTranscript: String = ""
    @Published private(set) var lastFeedback: String = ""

    var onCommand: ((VoiceCommand) -> Void)?
    /// Called when the golfer explicitly asks to talk, which takes priority over playback.
    var onListenRequested: (() -> Void)?
    var isSpeechOutputActive: (() -> Bool)?

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var configChangeObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var restartTask: Task<Void, Never>?
    private var armedWindowTask: Task<Void, Never>?
    private var lastExecutedNormalized: String = ""
    private var lastExecutedAt: Date = .distantPast
    private var suspendedForCamera = false
    private var resumeStateAfterCamera: VoiceListeningState = .off
    private var remoteCommandRegistered = false
    private var pausedForSpeech = false
    private var recognitionGeneration = 0

    init() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        observeAudioNotifications()
        refreshInputRoute()
    }

    deinit {
        if let configChangeObserver {
            NotificationCenter.default.removeObserver(configChangeObserver)
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
    }

    func registerRemoteTrigger() {
        guard !remoteCommandRegistered else { return }
        remoteCommandRegistered = true
        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.armPushToTalk()
            }
            return .success
        }
    }

    func pauseForSpeech() {
        guard !pausedForSpeech else { return }
        pausedForSpeech = true
        restartTask?.cancel()
        if state == .listeningCommand {
            armedWindowTask?.cancel()
        }
        if state.isActive || audioEngine.isRunning {
            stopAudioEngine()
        }
    }

    /// Returns true if the listening session took over audio again.
    @discardableResult
    func resumeAfterSpeech() -> Bool {
        guard pausedForSpeech else { return state.isActive }
        pausedForSpeech = false
        guard state.isActive else { return false }
        if suspendedForCamera { return true }
        startRecognitionLoop()
        if state == .listeningCommand {
            startArmedWindow()
        }
        return state.isActive
    }

    private func startArmedWindow() {
        armedWindowTask?.cancel()
        armedWindowTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.state == .listeningCommand {
                self.state = .standbyWakeWord
            }
        }
    }

    func startWakeWordStandby() async {
        guard await ensurePermissions() else { return }
        armedWindowTask?.cancel()
        state = .standbyWakeWord
        registerRemoteTrigger()
        startRecognitionLoop()
    }

    /// Arms a focused 8-second command window (no wake phrase required).
    /// Triggered by glasses touchpad/button, in-app mic button, or headset remote.
    func armPushToTalk() async {
        guard await ensurePermissions() else { return }
        let wasSpeaking = isSpeechOutputActive?() == true
        if wasSpeaking {
            // Mark the new state first so resuming after speech doesn't use the old one.
            state = .listeningCommand
            onListenRequested?()
            registerRemoteTrigger()
            if audioEngine.isRunning && state == .listeningCommand {
                startArmedWindow()
                return
            }
        }
        state = .listeningCommand
        registerRemoteTrigger()
        startRecognitionLoop()
        startArmedWindow()
    }

    func stop() {
        armedWindowTask?.cancel()
        restartTask?.cancel()
        let wasListening = state != .off || audioEngine.isRunning
        if wasListening { stopAudioEngine() }
        state = .off
        suspendedForCamera = false
        resumeStateAfterCamera = .off
        // The speaker owns the session until its utterance finishes.
        if pausedForSpeech { return }
        if wasListening {
            restorePlaybackAudioSession()
        }
    }

    /// Meta DAT ordering constraint: HFP route must be settled before starting a DAT camera stream,
    /// or cleanly paused while capturing if HFP isn't needed for the clip.
    func prepareAudioRouteForCameraStream() async {
        guard state.isActive, !pausedForSpeech else { return }
        configureHFPAudioSession()
        try? await Task.sleep(nanoseconds: 250_000_000)
        refreshInputRoute()
    }

    func suspendForCameraStream() {
        guard state.isActive else { return }
        suspendedForCamera = true
        resumeStateAfterCamera = state
        stopAudioEngine()
    }

    func resumeAfterCameraStream() {
        guard suspendedForCamera else { return }
        suspendedForCamera = false
        let target = resumeStateAfterCamera
        resumeStateAfterCamera = .off
        guard target.isActive else { return }
        state = target
        guard !pausedForSpeech else { return }
        startRecognitionLoop()
    }

    /// Simulator / Preview HUD injection for testing voice commands without hardware.
    func simulateTranscript(_ transcript: String, requireWakePhrase: Bool = false) {
        lastHeardTranscript = transcript
        if let cmd = VoiceCommandParser.parse(transcript, requireWakePhrase: requireWakePhrase) {
            onCommand?(cmd)
        }
    }

    func recordFeedback(_ message: String) {
        lastFeedback = message
    }

    private func ensurePermissions() async -> Bool {
        let speechStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            state = .unavailable("Speech permission denied")
            return false
        }

        let micGranted: Bool
        if #available(iOS 17.0, *) {
            micGranted = await AVAudioApplication.requestRecordPermission()
        } else {
            micGranted = await withCheckedContinuation { cont in
                AVAudioSession.sharedInstance().requestRecordPermission { ok in
                    cont.resume(returning: ok)
                }
            }
        }
        guard micGranted else {
            state = .unavailable("Mic permission denied")
            return false
        }
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            state = .unavailable("Speech recognizer unavailable")
            return false
        }
        return true
    }

    private func configureHFPAudioSession() {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
        do {
            // Keep the session stable across recognition restarts.
            if session.category != .playAndRecord || session.mode != .default || session.categoryOptions != options {
                try session.setCategory(.playAndRecord, mode: .default, options: options)
            }
            if let inputs = session.availableInputs {
                let hfp = inputs.first(where: { port in
                    port.portType == .bluetoothHFP && (
                        port.portName.lowercased().contains("ray-ban") ||
                        port.portName.lowercased().contains("meta")
                    )
                }) ?? inputs.first(where: { $0.portType == .bluetoothHFP })
                if let hfp {
                    if session.preferredInput?.uid != hfp.uid {
                        try? session.setPreferredInput(hfp)
                    }
                } else if session.preferredInput != nil {
                    try? session.setPreferredInput(nil)
                }
            }
            try session.setActive(true)
        } catch {
            state = .unavailable("Audio session error")
        }
        refreshInputRoute()
    }

    private func restorePlaybackAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setPreferredInput(nil)
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        refreshInputRoute()
    }

    func refreshInputRoute() {
        let route = AVAudioSession.sharedInstance().currentRoute
        if let bt = route.inputs.first(where: { $0.portType == .bluetoothHFP }) {
            let lower = bt.portName.lowercased()
            isUsingGlassesMic = lower.contains("ray-ban") || lower.contains("meta")
            activeInputRouteLabel = isUsingGlassesMic ? "\(bt.portName) (HFP)" : "\(bt.portName) (BT)"
        } else if let first = route.inputs.first {
            isUsingGlassesMic = false
            activeInputRouteLabel = first.portName
        } else {
            isUsingGlassesMic = false
            activeInputRouteLabel = "iPhone Mic"
        }
    }

    private func startRecognitionLoop() {
        guard !pausedForSpeech, !suspendedForCamera else { return }
        stopAudioEngine()
        configureHFPAudioSession()
        guard state.isActive else { return }
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            state = .unavailable("Speech unavailable")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if speechRecognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            state = .unavailable("No audio input")
            return
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            state = .unavailable("Mic start failed")
            return
        }

        recognitionGeneration += 1
        let generation = recognitionGeneration
        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.recognitionGeneration == generation,
                      !self.pausedForSpeech, !self.suspendedForCamera,
                      self.state.isActive else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.handlePartialTranscript(text, isFinal: result.isFinal)
                }
                if error != nil || (result?.isFinal ?? false) {
                    if self.state.isActive && !self.suspendedForCamera {
                        self.scheduleRecognitionRestart()
                    }
                }
            }
        }

        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard let self, !Task.isCancelled, self.state.isActive, !self.suspendedForCamera else { return }
            self.startRecognitionLoop()
        }
    }

    private func scheduleRecognitionRestart() {
        guard !pausedForSpeech, !suspendedForCamera, state.isActive else { return }
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled, self.state.isActive, !self.suspendedForCamera else { return }
            self.startRecognitionLoop()
        }
    }

    private func stopAudioEngine() {
        recognitionGeneration += 1
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
    }

    private func handlePartialTranscript(_ transcript: String, isFinal: Bool) {
        guard !pausedForSpeech, isSpeechOutputActive?() != true, state.isActive else { return }
        lastHeardTranscript = transcript
        let requireWake = (state == .standbyWakeWord)
        let normalized = VoiceCommandParser.normalize(transcript)

        if requireWake {
            let wake = WakePhraseDetector.detect(in: transcript)
            if wake.triggered && wake.remainder.isEmpty {
                state = .listeningCommand
                armedWindowTask?.cancel()
                armedWindowTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    guard let self, !Task.isCancelled else { return }
                    if self.state == .listeningCommand {
                        self.state = .standbyWakeWord
                    }
                }
                return
            }
        }

        guard let cmd = VoiceCommandParser.parse(transcript, requireWakePhrase: requireWake) else {
            return
        }

        let now = Date()
        if normalized == lastExecutedNormalized && now.timeIntervalSince(lastExecutedAt) < 2.0 {
            return
        }
        lastExecutedNormalized = normalized
        lastExecutedAt = now

        onCommand?(cmd)

        if state == .listeningCommand {
            state = .standbyWakeWord
            armedWindowTask?.cancel()
        }
        if !isFinal && state.isActive {
            scheduleRecognitionRestart()
        }
    }

    private func observeAudioNotifications() {
        let center = NotificationCenter.default
        configChangeObserver = center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state.isActive, !self.suspendedForCamera, !self.pausedForSpeech else { return }
                self.refreshInputRoute()
                self.scheduleRecognitionRestart()
            }
        }
        routeChangeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshInputRoute()
            }
        }
    }
}
