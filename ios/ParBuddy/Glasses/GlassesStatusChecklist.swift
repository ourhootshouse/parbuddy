import AVFoundation
import CoreLocation
import Speech
import SwiftUI
import UIKit

struct GlassesStatusItem: Codable, Equatable, Identifiable {
    let id: String
    let label: String
    let ok: Bool
    let detail: String
    let fix: String?
}

@MainActor
enum GlassesStatusEvaluator {
    static func evaluate(
        diagnostics: PairingDiagnostics = .shared,
        glassesMode: GlassesHUDMode? = nil,
        glassesConnected: Bool? = nil,
        supportsDisplay: Bool? = nil
    ) -> [GlassesStatusItem] {
        let mode = glassesMode ?? currentGlassesMode()
        let isSimulated = mode == .simulated
        let isOff = mode == .off

        var items: [GlassesStatusItem] = []

        // 1. Meta AI registered
        if isSimulated {
            items.append(GlassesStatusItem(
                id: "meta_ai",
                label: "Meta AI registered",
                ok: true,
                detail: "Simulated glasses mode active",
                fix: nil
            ))
        } else if isOff {
            items.append(GlassesStatusItem(
                id: "meta_ai",
                label: "Meta AI registered",
                ok: false,
                detail: "Glasses HUD is turned off",
                fix: "Switch Glasses mode to Live Meta Glasses on the Glasses tab."
            ))
        } else {
            let regLower = diagnostics.registration.lowercased()
            let regOK = regLower.contains("registered") || regLower.contains("rawvalue: 3")
            items.append(GlassesStatusItem(
                id: "meta_ai",
                label: "Meta AI registered",
                ok: regOK,
                detail: regOK ? "Registered with Meta AI" : "Status: \(diagnostics.registration)",
                fix: regOK ? nil : "Tap Pair Glasses on the Glasses tab and approve ParBuddy in Meta AI."
            ))
        }

        // 2. Glasses connected
        let connected = glassesConnected ?? (isSimulated || diagnostics.connection.lowercased().hasPrefix("connected"))
        items.append(GlassesStatusItem(
            id: "connected",
            label: "Glasses connected",
            ok: connected,
            detail: isSimulated ? "Simulated glasses connected" : diagnostics.connection,
            fix: connected ? nil : "Turn on your Ray-Ban Display glasses, check Bluetooth, and keep Meta AI open."
        ))

        // 3. Session started
        let sessionLower = diagnostics.sessionState.lowercased()
        let sessionOK = isSimulated || sessionLower.contains("started") || sessionLower.contains("running")
        items.append(GlassesStatusItem(
            id: "session",
            label: "Session started",
            ok: sessionOK,
            detail: isSimulated ? "Simulated session active" : diagnostics.sessionState,
            fix: sessionOK ? nil : "Start a round or tap Connect on the Glasses tab while wearing the glasses."
        ))

        // 4. Display active
        let displayStopped = diagnostics.entries.suffix(15).reversed().first {
            $0.message.lowercased().hasPrefix("glasses display state:")
        }?.message.lowercased().contains("stopped") ?? false
        let displayOK = isSimulated || ((supportsDisplay ?? connected) && sessionOK && !displayStopped)
        items.append(GlassesStatusItem(
            id: "display",
            label: "Display active",
            ok: displayOK,
            detail: isSimulated ? "Mock HUD rendering" : (displayStopped ? "Display stopped" : (displayOK ? "Display ready" : "Waiting for active glasses session")),
            fix: displayOK ? nil : "Tap Refresh on the glasses HUD, or force-close and reopen ParBuddy and Meta AI."
        ))

        // 5. Controls (Inputs)
        if isSimulated {
            items.append(GlassesStatusItem(
                id: "inputs",
                label: "Controls (Inputs)",
                ok: true,
                detail: "Mock touchpad & swipe controls enabled",
                fix: nil
            ))
        } else if diagnostics.inputsPermissionDenied {
            items.append(GlassesStatusItem(
                id: "inputs",
                label: "Controls (Inputs)",
                ok: false,
                detail: "Blocked by Meta (permissionDenied)",
                fix: "Enable Inputs in Meta Wearables Dev Center, then force-close and reopen Meta AI and ParBuddy."
            ))
        } else {
            let inputsLower = diagnostics.inputsStatus.lowercased()
            let inputsOK = inputsLower.hasPrefix("attached")
            items.append(GlassesStatusItem(
                id: "inputs",
                label: "Controls (Inputs)",
                ok: inputsOK,
                detail: diagnostics.inputsStatus,
                fix: inputsOK ? nil : "Put glasses on and start a round; if blocked, use the on-HUD Prev / Score / Next / Voice buttons."
            ))
        }

        // 6. Mic & speech permission
        let micPerm = AVAudioApplication.shared.recordPermission
        let speechPerm = SFSpeechRecognizer.authorizationStatus()
        let micOK = micPerm == .granted
        let speechOK = speechPerm == .authorized
        let voiceOK = micOK && speechOK
        let voiceDetail: String
        let voiceFix: String?
        if voiceOK {
            voiceDetail = "Microphone and speech recognition allowed"
            voiceFix = nil
        } else if micPerm == .denied || speechPerm == .denied || speechPerm == .restricted {
            voiceDetail = "Mic=\(micLabel(micPerm)), Speech=\(speechLabel(speechPerm))"
            voiceFix = "Open iPhone Settings › ParBuddy and allow Microphone and Speech Recognition."
        } else {
            voiceDetail = "Not requested yet (Mic=\(micLabel(micPerm)), Speech=\(speechLabel(speechPerm)))"
            voiceFix = "Tap Listen during a round to grant Microphone and Speech Recognition."
        }
        items.append(GlassesStatusItem(
            id: "mic_speech",
            label: "Mic & speech permission",
            ok: voiceOK,
            detail: voiceDetail,
            fix: voiceFix
        ))

        // 7. Location
        let locStatus = CLLocationManager().authorizationStatus
        let locOK = locStatus == .authorizedWhenInUse || locStatus == .authorizedAlways
        let locDetail: String
        let locFix: String?
        switch locStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            locDetail = "Allowed (While Using)"
            locFix = nil
        case .denied, .restricted:
            locDetail = "Denied or restricted"
            locFix = "Open iPhone Settings › ParBuddy › Location and choose While Using the App."
        case .notDetermined:
            locDetail = "Not requested yet"
            locFix = "Start a round and tap Allow While Using App for live GPS yardages."
        @unknown default:
            locDetail = "Unknown status"
            locFix = "Check Location permissions in iPhone Settings › ParBuddy."
        }
        items.append(GlassesStatusItem(
            id: "location",
            label: "Location",
            ok: locOK,
            detail: locDetail,
            fix: locFix
        ))

        return items
    }

    private static func currentGlassesMode() -> GlassesHUDMode {
        if let raw = UserDefaults.standard.string(forKey: "parbuddy.glassesHUDMode"),
           let mode = GlassesHUDMode(rawValue: raw) {
            return mode
        }
        return .live
    }

    private static func micLabel(_ p: AVAudioApplication.recordPermission) -> String {
        switch p {
        case .granted: return "granted"
        case .denied: return "denied"
        case .undetermined: return "undetermined"
        @unknown default: return "unknown"
        }
    }

    private static func speechLabel(_ s: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }
}

struct GlassesStatusChecklistView: View {
    @ObservedObject private var diagnostics = PairingDiagnostics.shared
    var glassesMode: GlassesHUDMode? = nil
    var glassesConnected: Bool? = nil
    var supportsDisplay: Bool? = nil

    var body: some View {
        let items = GlassesStatusEvaluator.evaluate(
            diagnostics: diagnostics,
            glassesMode: glassesMode,
            glassesConnected: glassesConnected,
            supportsDisplay: supportsDisplay
        )
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Glasses status")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                Spacer()
                let okCount = items.filter(\.ok).count
                Text("\(okCount)/\(items.count) ready")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(okCount == items.count ? PBTheme.emerald : PBTheme.amber)
            }
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(item.ok ? PBTheme.emerald : PBTheme.coral)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.label)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                        Text(item.detail)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(PBTheme.mute)
                        if let fix = item.fix, !item.ok {
                            Text("Fix: \(fix)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(PBTheme.amber)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("glasses.status.checklist")
    }
}

struct SendLogsNowButton: View {
    var source: String
    var title: String = "Send logs now"
    @ObservedObject private var uploader = DiagnosticsUploader.shared
    @State private var sending = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    var body: some View {
        Button {
            PBHaptics.tap()
            sending = true
            Task {
                let result = await uploader.sendNow(note: "manual from \(source)")
                sending = false
                switch result {
                case .success(let id):
                    alertTitle = "Logs sent"
                    alertMessage = "Report ID: \(id)\nShare this ID if you want us to look at this exact moment."
                case .failure(let error):
                    alertTitle = "Queued / couldn't send"
                    alertMessage = "\(error.localizedDescription)\nIf you're offline, ParBuddy queued these logs and will upload them once connected."
                }
                showAlert = true
            }
        } label: {
            HStack(spacing: 10) {
                if sending {
                    ProgressView().tint(PBTheme.onPrimary)
                } else {
                    Image(systemName: "paperplane.fill")
                }
                Text(sending ? "Sending logs…" : title)
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                if let lastId = uploader.lastReportId, !sending {
                    Text(lastId)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .opacity(0.85)
                }
            }
            .foregroundStyle(PBTheme.onPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(PBTheme.primaryFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(sending)
        .accessibilityIdentifier("diagnostics.sendLogsNow.\(source)")
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }
}

extension Notification.Name {
    static let parbuddyDeviceShaken = Notification.Name("parbuddyDeviceShaken")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake {
            NotificationCenter.default.post(name: .parbuddyDeviceShaken, object: nil)
        }
    }
}

struct ShakeToSendLogsModifier: ViewModifier {
    @State private var lastShakeAt: Date = .distantPast
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .parbuddyDeviceShaken)) { _ in
                let now = Date()
                guard now.timeIntervalSince(lastShakeAt) > 5 else { return }
                lastShakeAt = now
                PBHaptics.tap()
                PairingDiagnostics.shared.log("User shook phone to send logs")
                Task {
                    let result = await DiagnosticsUploader.shared.sendNow(note: "shake to send logs")
                    switch result {
                    case .success(let id):
                        alertTitle = "Logs sent"
                        alertMessage = "Report ID: \(id)\nThanks — your latest ParBuddy logs were uploaded."
                    case .failure(let error):
                        alertTitle = "Logs queued"
                        alertMessage = "\(error.localizedDescription)\nParBuddy saved the report and will upload it automatically when online."
                    }
                    showAlert = true
                }
            }
            .alert(alertTitle, isPresented: $showAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
    }
}

extension View {
    func shakeToSendLogs() -> some View {
        modifier(ShakeToSendLogsModifier())
    }
}
