import SwiftUI

struct GlassesHubView: View {
    @ObservedObject var session: RoundSession
    @ObservedObject private var diagnostics = PairingDiagnostics.shared

    var body: some View {
        ZStack {
            FairwayBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Glasses")
                            .font(.system(size: 34, weight: .heavy))
                            .foregroundStyle(PBTheme.ivory)
                        Spacer()
                        AppSettingsButton(session: session)
                    }
                    hardwareHero
                    GlassesStatusChecklistView(
                        glassesMode: session.glassesMode,
                        glassesConnected: session.glasses.isConnected,
                        supportsDisplay: session.glasses.supportsDisplay
                    )
                    .padding(16)
                    .pbCard()
                    SendLogsNowButton(source: "glasses_tab")
                    GlassesHUDPreviewCard(
                        snapshot: session.previewSnapshot,
                        mode: $session.hudPreviewMode
                    )
                    previewControls
                    voiceAndPOVCard
                    simulateCard
                    if diagnostics.inputsPermissionDenied {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Glasses controls")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(PBTheme.ivory)
                            Text("Meta hasn't given ParBuddy permission to read swipes and button presses directly from the glasses. There is no Allow prompt for this on the iPhone or in Meta AI: the Inputs capability has to be turned on for ParBuddy in the Meta Wearables Developer Center. Until then, use the Prev hole, Score, Next hole, and Voice buttons shown on the glasses display. Swipe to move between them and double-tap to choose.")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(PBTheme.amber)
                        }
                        .padding(14)
                        .pbCard()
                    }
                    pairCard
                    GlassesDiagnosticsLink()
                        .padding(16)
                        .pbCard()
                    ShowIntroAgainButton()
                        .padding(16)
                        .pbCard()
                    if session.permissionDenied {
                        Text("Camera permission was denied. Recording stays off until you allow it. You can still film a swing with this iPhone or import one from Photos.")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(PBTheme.amber)
                            .padding(14)
                            .pbCard()
                    }
                }
                .padding(18)
            }
        }
        .onAppear {
            session.refreshPreviewSnapshot()
            DiagnosticsUploader.shared.start()
            DiagnosticsUploader.shared.setGlassesTabVisible(true)
        }
        .onDisappear { DiagnosticsUploader.shared.setGlassesTabVisible(false) }
    }

    private var hardwareHero: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "eyeglasses")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(PBTheme.emerald)
                .frame(width: 58, height: 58)
                .background(PBTheme.emerald.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text("Meta Ray-Ban Display")
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                statusPill
                Text("Glance hole, par, and back / center / front yardage. The HUD sleeps between shots so it stays out of your sightline.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
            }
        }
        .padding(16)
        .pbCard()
    }

    private var statusPill: some View {
        Text(statusLabel)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(statusColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(statusColor.opacity(0.16), in: Capsule())
    }

    private var statusLabel: String {
        switch session.glassesMode {
        case .simulated: return "Simulated HUD Active"
        case .live: return session.glasses.isConnected ? "Connected" : "Not Paired"
        case .off: return "Not Paired"
        }
    }

    private var statusColor: Color {
        switch session.glassesMode {
        case .simulated: return PBTheme.amber
        case .live: return session.glasses.isConnected ? PBTheme.emerald : PBTheme.mute
        case .off: return PBTheme.mute
        }
    }

    private var previewControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TRY THE HUD")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            HStack(spacing: 8) {
                previewButton("← Prev") { session.glasses.onHoleStep?(-1) }
                previewButton("Cycle Hole") { session.cyclePreviewHole() }
                previewButton("Next →") { session.glasses.onHoleStep?(1) }
            }
            HStack(spacing: 8) {
                previewButton("Score Prompt") { session.previewScorePrompt() }
                previewButton("Score −1") { session.glasses.onScoreNudge?(-1) }
                previewButton("Score +1") { session.glasses.onScoreNudge?(1) }
                previewButton("Confirm") { session.glasses.onScoreConfirm?() }
            }
            HStack(spacing: 8) {
                previewButton(session.previewSnapshot.sleeping ? "Wake HUD" : "Sleep HUD") {
                    session.togglePreviewSleep()
                }
                previewButton("Fallback: Send Logs") {
                    session.sendLogsFromHUD()
                }
            }
        }
        .padding(16)
        .pbCard()
    }

    @AppStorage(ChaosGlassesSetting.key) private var chaosEnabled = false
    @AppStorage("parbuddy.chaosControlsVisible") private var chaosControlsVisible = false

    private var simulateCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsRow(icon: "sparkles", title: "Preview HUD without glasses") {
                Toggle("", isOn: Binding(
                    get: { session.glassesMode == .simulated },
                    set: { enabled in
                        session.setGlassesMode(enabled ? .simulated : .off)
                    }
                ))
                .labelsHidden()
                .tint(PBTheme.primaryFill)
            }
            Text("This is a preview mode. It shows the glasses HUD on this iPhone so you can try Cycle Hole, Score Prompt, and Sleep / Wake without hardware. Tapping Pair Meta Ray-Ban Glasses pairs real hardware through the Meta AI app.")
            Text("This is a preview mode. It shows the glasses HUD on this iPhone so you can try Cycle Hole, Score Prompt, and Sleep / Wake without hardware. Tapping Pair Meta Ray-Ban Glasses pairs real hardware through the Meta AI app.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PBTheme.mute)
                .onLongPressGesture(minimumDuration: 2) {
                    chaosControlsVisible.toggle()
                }
            if chaosControlsVisible {
                Toggle("Chaos glasses (developer)", isOn: $chaosEnabled)
                    .accessibilityIdentifier("chaosGlassesToggle")
                Text("Replays the glasses failures seen in real rounds: dropped sessions, stray Neural Band taps, input errors, stopped displays, slow display updates, and backgrounding.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
            }
        }
        .padding(16)
        .pbCard()
    }

    private var pairCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PAIR HARDWARE")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            if let failure = diagnostics.failure {
                Text(failure.message)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PBTheme.coral)
            }
            Text(session.glassesStatus)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(PBTheme.ivory)
            PrimaryCTA(title: "Pair Meta Ray-Ban Glasses", icon: "eyeglasses") {
                session.requestPairing()
            }
            Button {
                PBHaptics.tap()
                session.speakYardage(force: true)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(PBTheme.sage)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Speak yardage")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PBTheme.ivory)
                        Text("Hear your distance read aloud")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PBTheme.sage)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(PBSecondaryButtonStyle())
            .accessibilityHint("Reads the hole, par, distance to the center, and score aloud.")

        }
        .padding(16)
        .pbCard()
    }

    private var voiceAndPOVCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("HANDS-FREE VOICE & POV")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                Text(session.voiceController.activeInputRouteLabel)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(PBTheme.sage)
            }
            SettingsRow(icon: "mic.fill", title: "Voice scoring (\"ParBuddy\")") {
                Toggle("", isOn: Binding(
                    get: { session.voiceScoringEnabled },
                    set: { session.setVoiceScoringEnabled($0) }
                ))
                .labelsHidden()
                .tint(PBTheme.primaryFill)
            }
            SettingsRow(icon: "video.badge.waveform", title: "Auto-capture POV at address") {
                Toggle("", isOn: Binding(
                    get: { session.autoCapturePOVEnabled },
                    set: { session.setAutoCapturePOVEnabled($0) }
                ))
                .labelsHidden()
                .tint(PBTheme.primaryFill)
            }
            Text("Say \"ParBuddy\" followed by \"log a five\", \"two putts\", \"fairway hit\", \"mark shot with 7 iron\", \"record\", or \"undo\". On glasses, double-press or hold capture to talk, or short-press to record POV.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PBTheme.mute)
            if session.glassesMode == .simulated {
                HStack(spacing: 8) {
                    previewButton("Sim: Par") { session.simulateVoiceCommand("I made par") }
                    previewButton("Sim: 2 Putts") { session.simulateVoiceCommand("two putts") }
                    previewButton("Sim: POV") { session.simulateVoiceCommand("record") }
                    previewButton("Undo") { session.simulateVoiceCommand("undo") }
                }
            }
        }
        .padding(16)
        .pbCard()
    }

    private func previewButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(PBTheme.interactive, in: Capsule())
        }
        .buttonStyle(PressableButtonStyle())
    }
}
