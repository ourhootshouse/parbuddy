import AVFoundation
import Combine
import Foundation

struct SpeechVoiceCandidate: Equatable {
    var identifier: String
    var language: String
    var quality: Int
    var isNovelty: Bool = false
}

enum SpeechVoiceSelector {
    static func best(_ candidates: [SpeechVoiceCandidate]) -> SpeechVoiceCandidate? {
        candidates
            .filter { $0.language.replacingOccurrences(of: "_", with: "-").lowercased() == "en-us" && !$0.isNovelty }
            .sorted {
                if $0.quality != $1.quality { return $0.quality > $1.quality }
                let a = preferred($0.identifier), b = preferred($1.identifier)
                if a != b { return a < b }
                return $0.identifier < $1.identifier
            }
            .first
    }

    private static func preferred(_ id: String) -> Int {
        let lower = id.lowercased()
        if lower.hasSuffix(".ava") { return 0 }
        if lower.hasSuffix(".zoe") { return 1 }
        if lower.hasSuffix(".samantha") { return 2 }
        if lower.contains("eloquence") { return 9 }
        return 3
    }
}

@MainActor
final class YardageSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private var synth = AVSpeechSynthesizer()
    @Published private(set) var isSpeaking = false
    @Published private(set) var caption: String?

    var willStart: (() -> Void)?
    var didEnd: (() -> Void)?
    /// Returns true when another feature, such as camera recording, still owns the audio session.
    var audioUsedElsewhere: (() -> Bool)?

    private var current: AVSpeechUtterance?
    private var queued: [String] = []
    private var startTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var tailTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var finishingText = false

    override init() {
        super.init()
        synth.delegate = self
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor [weak self] in self?.stop() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stop()
                self.synth.delegate = nil
                self.synth = AVSpeechSynthesizer()
                self.synth.delegate = self
            }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    static func bestVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let candidates = voices.filter { !$0.voiceTraits.contains(.isPersonalVoice) }.map {
            SpeechVoiceCandidate(
                identifier: $0.identifier,
                language: $0.language,
                quality: $0.quality.rawValue,
                isNovelty: $0.voiceTraits.contains(.isNoveltyVoice)
            )
        }
        if let best = SpeechVoiceSelector.best(candidates),
           let voice = AVSpeechSynthesisVoice(identifier: best.identifier) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: "en-US")
    }

    /// Automatic announcements wait for anything already being read.
    func speak(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if isSpeaking {
            if finishingText {
                queued.append(text)
            } else if current?.speechString != text, queued.last != text {
                queued.append(text)
                if queued.count > 3 { queued.removeFirst(queued.count - 3) }
            }
            return
        }
        begin()
        guard isSpeaking else { return }
        startOrDelay(text)
    }

    /// An explicit request replaces the current readout cleanly.
    func speakNow(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if isSpeaking {
            queued.removeAll()
            startTask?.cancel()
            let previous = current
            current = nil
            finishingText = false
            tailTask?.cancel()
            if previous != nil, synth.isSpeaking || synth.isPaused {
                synth.stopSpeaking(at: .immediate)
            }
            startOrDelay(text)
            return
        }
        begin()
        guard isSpeaking else { return }
        startOrDelay(text)
    }

    func stop() {
        guard isSpeaking else { return }
        finish(cancelSpeech: true)
    }

    private var needsRouteSettle = false

    private func begin() {
        let session = AVAudioSession.sharedInstance()
        let oldOutputs = session.currentRoute.outputs.map { $0.portType }
        let wasRecording = session.category == .playAndRecord
        willStart?()
        isSpeaking = true

        do {
            if audioUsedElsewhere?() == true && session.category == .playAndRecord {
                try session.setActive(true)
            let outputs = session.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ",")
            PairingDiagnostics.shared.log("Audio session (Speak): category=\(session.category.rawValue) mode=\(session.mode.rawValue) outputs=\(outputs)")
            } else {
                if session.category != .playback || session.mode != .spokenAudio || session.categoryOptions != [.duckOthers] {
                    try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                }
                try session.setActive(true)
            }
        } catch {
            PairingDiagnostics.shared.log("Audio session error: Speak setup failed: \(error.localizedDescription)")
            do {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .duckOthers])
                try session.setActive(true)
            } catch {
                finish(cancelSpeech: false)
                caption = "Couldn't play audio. Check your volume or Bluetooth connection and try again."
                clearCaptionLater()
                return
            }
        }

        // Never let a readout play through the quiet earpiece.
        let outputs = session.currentRoute.outputs.map { $0.portType }
        if outputs.contains(.builtInReceiver), session.category == .playAndRecord {
            try? session.overrideOutputAudioPort(.speaker)
        }
        let finalOutputs = session.currentRoute.outputs.map { $0.portType }
        let bluetooth = (oldOutputs + finalOutputs).contains(where: { $0 == .bluetoothHFP || $0 == .bluetoothA2DP || $0 == .bluetoothLE })
        needsRouteSettle = (wasRecording && bluetooth) || oldOutputs != finalOutputs && !oldOutputs.isEmpty
    }

    private func startOrDelay(_ text: String) {
        caption = text
        captionToken += 1
        let delay: UInt64 = needsRouteSettle ? 450_000_000 : 0
        if delay == 0 {
            play(text)
        } else {
            // Give the glasses or headphones time to switch back to high-quality audio.
            startTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled, self.isSpeaking else { return }
                self.play(text)
            }
        }
    }

    private func play(_ text: String) {
        needsRouteSettle = false
        finishingText = false
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        utterance.preUtteranceDelay = 0.05
        utterance.postUtteranceDelay = 0.05
        current = utterance
        caption = text
        synth.speak(utterance)
        armWatchdog(for: utterance, seconds: max(12, Double(text.count) / 7 + 8))
    }

    private func armWatchdog(for utterance: AVSpeechUtterance, seconds: Double) {
        watchdog?.cancel()
        let id = ObjectIdentifier(utterance)
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled, let current = self.current,
                  ObjectIdentifier(current) == id else { return }
            if self.synth.isSpeaking && !self.synth.isPaused {
                self.armWatchdog(for: current, seconds: 10)
            } else {
                self.stop()
            }
        }
    }

    private func completed(_ id: ObjectIdentifier) {
        guard isSpeaking, let current, ObjectIdentifier(current) == id else { return }
        self.current = nil
        watchdog?.cancel()
        if !queued.isEmpty {
            let next = queued.removeFirst()
            play(next)
            return
        }
        finishingText = true
        // Let the last syllable reach Bluetooth speakers before changing the route.
        tailTask?.cancel()
        tailTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled, self.isSpeaking else { return }
            if !self.queued.isEmpty {
                let next = self.queued.removeFirst()
                self.play(next)
                return
            }
            self.finish(cancelSpeech: false)
        }
    }

    private var captionToken = 0

    private func finish(cancelSpeech: Bool) {
        startTask?.cancel()
        watchdog?.cancel()
        tailTask?.cancel()
        queued.removeAll()
        current = nil
        finishingText = false
        isSpeaking = false
        if cancelSpeech, synth.isSpeaking || synth.isPaused {
            synth.stopSpeaking(at: .immediate)
        }
        didEnd?()
        clearCaptionLater()
    }

    private func clearCaptionLater() {
        let token = captionToken
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !self.isSpeaking, self.captionToken == token else { return }
            self.caption = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self, utterance] in
            withExtendedLifetime(utterance) { self?.completed(id) }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        // Only unexpected cancellations reach this with a matching current utterance.
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self, utterance] in
            withExtendedLifetime(utterance) { self?.completed(id) }
        }
    }

    func releasePlaybackSession() {
        guard audioUsedElsewhere?() != true else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
