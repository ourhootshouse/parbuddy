import SwiftUI
import UIKit

struct ActiveRoundView: View {
    @ObservedObject var session: RoundSession
    @State private var showScorecard = false
    @State private var showGallery = false
    @State private var showScore = false
    @State private var showShotSheet = false
    @State private var showBag = false
    @State private var showClubDistances = false
    @State private var showEndConfirm = false
    @State private var recenterToken = 0
    @State private var hudOffset: CGSize = .zero
    @State private var showGroup = false
    @State private var sendLogsAlertTitle = ""
    @State private var sendLogsAlertMessage = ""
    @State private var showSendLogsAlert = false
    @ObservedObject private var groupPlay = GroupPlayController.shared

    var body: some View {
        ZStack {
            HoleMapView(session: session, recenterToken: recenterToken)
            if let round = session.round, let hole = session.currentHole {
                VStack(spacing: 0) {
                    topBar(round: round, hole: hole)
                    if !session.holeHazards.isEmpty || !session.layupOptions.isEmpty || session.activeTrackedShot != nil {
                        smartInfoStrip
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                    }
                    Spacer()
                    if let caption = session.speaker.caption {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: session.speaker.isSpeaking ? "speaker.wave.2.fill" : "speaker.fill")
                                .foregroundStyle(PBTheme.sage)
                                .accessibilityHidden(true)
                            Text(caption)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PBTheme.ivory)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .allowsHitTesting(false)
                    } else if let toast = session.hudToast {
                        Text(toast)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(PBTheme.sage.opacity(0.45), lineWidth: 1))
                            .padding(.bottom, 8)
                    }
                    if let note = session.glassesControlsNote {
                        Text(note)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PBTheme.mute)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 6)
                            .accessibilityIdentifier("glassesControlsNote")
                    }
                    HStack(alignment: .bottom, spacing: 12) {
                        yardageModule
                        Spacer()
                        scoreModule
                    }
                    .padding(.horizontal, 14)
                    actionDock
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .padding(.bottom, 16)
                }
                if session.glassesMode == .simulated, session.hudPreviewVisible {
                    hudOverlay
                }
                if ChaosGlassesSetting.isEnabled(), session.glassesMode == .simulated {
                    chaosStatus
                }
            }
        }
        .sheet(isPresented: $showScorecard) {
            ScorecardView(session: session)
        }
        .sheet(isPresented: $showGroup) {
            if let group = groupPlay.activeGroup {
                GroupRoundView(groupId: group.id, initialHole: session.round?.currentHole)
            }
        }
        .onAppear {
            groupPlay.attach(to: session.round)
            groupPlay.mirrorMyScore(round: session.round)
        }
        .onChange(of: session.round?.scores) { _, _ in
            groupPlay.mirrorMyScore(round: session.round)
        }
        .sheet(isPresented: $showGallery) {
            ShotGalleryView(session: session)
        }
        .sheet(isPresented: $showScore) {
            ScoreEntrySheet(session: session)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showShotSheet) {
            ShotTrackingSheet(session: session)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showBag) {
            NavigationStack { MyBagView(unit: session.distanceUnit) }
        }
        .sheet(isPresented: $showClubDistances) {
            NavigationStack { ClubDistancesView(unit: session.distanceUnit) }
        }
        .confirmationDialog("End this round?", isPresented: $showEndConfirm, titleVisibility: .visible) {
            Button("End Round", role: .destructive) { session.finishRound() }
                .accessibilityIdentifier("round.confirmEnd")
            Button("Keep Playing", role: .cancel) {}
        }
        .onAppear { session.applyIdleTimer() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .alert(sendLogsAlertTitle, isPresented: $showSendLogsAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sendLogsAlertMessage)
        }
        .alert("Round", isPresented: Binding(
            get: { session.lastError != nil },
            set: { if !$0 { session.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { session.lastError = nil }
        } message: {
            Text(session.lastError ?? "")
        }
    }

    private func topBar(round: GolfRound, hole: HoleGeometry) -> some View {
        let yards = GeoMath.displayHoleYards(hole.yards, unit: session.distanceUnit)
        return HStack(spacing: 10) {
            holeStepButton("chevron.left") { session.stepHole(-1) }
                .accessibilityIdentifier("round.holePrev")
            VStack(spacing: 3) {
                Text("Hole \(hole.number) · Par \(hole.par) · \(yards.map(String.init) ?? "—") \(session.distanceUnit.abbreviation)")
                    .font(.pbNumber(15, weight: .heavy))
                GPSAccuracyPill(yardage: session.yardage)
            }
            .frame(maxWidth: .infinity)
            holeStepButton("chevron.right") { session.stepHole(1) }
                .accessibilityIdentifier("round.holeNext")
            Menu {
                Button("Recenter map") { recenterToken += 1 }
                Button("Shot clips") { showGallery = true }
                Button("Scorecard") { showScorecard = true }
                Button("Club Distances") { showClubDistances = true }
                Button("My Bag") { showBag = true }
                if groupPlay.activeGroup != nil {
                    Button("Group & Games") { showGroup = true }
                }
                Button("Send logs now") {
                    Task {
                        let result = await DiagnosticsUploader.shared.sendNow(note: "round overflow menu")
                        switch result {
                        case .success(let id):
                            sendLogsAlertTitle = "Logs sent"
                            sendLogsAlertMessage = "Report ID: \(id)"
                        case .failure(let error):
                            sendLogsAlertTitle = "Logs queued"
                            sendLogsAlertMessage = error.localizedDescription
                        }
                        showSendLogsAlert = true
                    }
                }
                .accessibilityIdentifier("round.menuSendLogs")
                Button("End Round", role: .destructive) { showEndConfirm = true }
                    .accessibilityIdentifier("round.menuEnd")
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(PBTheme.ivory)
                    .frame(width: 36, height: 36)
            }
            .accessibilityIdentifier("round.overflowMenu")
            .accessibilityLabel("Round menu")
        }
        .foregroundStyle(PBTheme.ivory)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(PBTheme.hairline, lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var smartInfoStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let active = session.activeTrackedShot {
                    Button {
                        showShotSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "scope")
                                .font(.caption.weight(.bold))
                            Text("\(active.clubShortName) · \(session.liveTrackedShotDistance ?? 0) \(session.distanceUnit.abbreviation)")
                                .font(.pbNumber(12, weight: .heavy))
                        }
                        .foregroundStyle(PBTheme.onPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PBTheme.primaryFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                ForEach(session.holeHazards.prefix(3)) { callout in
                    HStack(spacing: 4) {
                        Image(systemName: callout.hazard.kind == .water ? "drop.fill" : "circle.hexagongrid.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(callout.hazard.kind == .water ? Color(hex: "38BDF8") : PBTheme.amber)
                        Text("\(callout.hazard.kind.shortLabel) \(callout.sideLabel) \(callout.frontDistance)/\(callout.carryDistance)")
                            .font(.pbNumber(12, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(PBTheme.hairline, lineWidth: 1))
                }

                ForEach(session.layupOptions.prefix(2)) { layup in
                    Button {
                        PBHaptics.tap()
                        session.moveWaypoint(to: layup.coordinate)
                    } label: {
                        Text("Layup \(layup.hitDistance) (\(layup.leaveDistance) out)")
                            .font(.pbNumber(11, weight: .bold))
                            .foregroundStyle(PBTheme.sage)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(PBTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var yardageModule: some View {
        VStack(alignment: .leading, spacing: 6) {
            yardageRow(symbol: "▲", label: "Back", value: session.yardage.back, color: PBTheme.backGreen, hero: false)
            yardageRow(symbol: "●", label: "Center", value: session.yardage.center, color: PBTheme.amber, hero: true)
            yardageRow(symbol: "▼", label: "Front", value: session.yardage.front, color: PBTheme.coral, hero: false)
            if let playsLike = session.playsLike {
                Divider().overlay(PBTheme.hairline)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(playsLike.headlineText)
                            .font(.pbNumber(14, weight: .heavy))
                            .foregroundStyle(PBTheme.sage)
                        if let rec = session.recommendedClub {
                            Text(rec.primary.club.shortName)
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(PBTheme.onPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(PBTheme.primaryFill, in: Capsule())
                        }
                    }
                    Text(playsLike.breakdownText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(PBTheme.hairline, lineWidth: 1)
        )
        .onTapGesture {
            PBHaptics.tap()
            session.speakYardage(force: true)
        }
    }

    private func yardageRow(symbol: String, label: String, value: Int?, color: Color, hero: Bool) -> some View {
        HStack(spacing: 8) {
            Text(symbol)
                .font(.system(size: hero ? 16 : 13, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(color.opacity(0.85))
                Text((session.yardage.isStale && !session.yardage.isTeePreview) ? "—" : "\(value ?? 0)")
                    .font(.pbNumber(hero ? 34 : 22, weight: .heavy))
                    .foregroundStyle(color)
            }
        }
    }

    private var scoreModule: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ToParBadge(text: session.toParText)
            Button {
                PBHaptics.confirm()
                session.beginScorePromptForCurrentHole()
                showScore = true
            } label: {
                Text("+ Score")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(PBTheme.onPrimary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(PBTheme.primaryFill, in: Capsule())
            }
            .buttonStyle(PressableButtonStyle())
        }
    }

    private var actionDock: some View {
        HStack(spacing: 8) {
            dockButton(
                session.isRecording ? "\(session.recordingRemaining)" : "Clip",
                icon: session.isRecording ? "record.circle" : "video.fill",
                fill: session.isRecording ? PBTheme.coral : PBTheme.interactive
            ) {
                showGallery = true
            }
            dockButton("HUD", icon: "eyeglasses", fill: session.glassesMode == .simulated ? PBTheme.emerald.opacity(0.28) : PBTheme.interactive) {
                if session.glassesMode == .off {
                    session.setGlassesMode(.simulated)
                } else {
                    session.hudPreviewVisible.toggle()
                }
            }
            dockButton(
                session.activeTrackedShot != nil ? "Ball" : "Shot",
                icon: "scope",
                fill: session.activeTrackedShot != nil ? PBTheme.primaryFill : PBTheme.interactive
            ) {
                showShotSheet = true
            }
            dockButton("Card", icon: "list.clipboard.fill", fill: PBTheme.interactive) {
                showScorecard = true
            }
            dockButton(
                session.voiceController.state == .listeningCommand ? "Listen" : "Voice",
                icon: session.voiceController.state.isActive ? "mic.fill" : "mic",
                fill: session.voiceController.state.isActive ? PBTheme.sage.opacity(0.32) : PBTheme.interactive
            ) {
                session.triggerPushToTalk()
            }
            if groupPlay.activeGroup != nil {
                dockButton("Group", icon: "person.3.fill", fill: PBTheme.interactive) {
                    showGroup = true
                }
            }
            dockButton(
                session.speaker.isSpeaking ? "Stop" : "Speak",
                icon: session.speaker.isSpeaking ? "stop.fill" : "speaker.wave.2.fill",
                fill: session.speaker.isSpeaking ? PBTheme.sage.opacity(0.32) : PBTheme.interactive
            ) {
                session.toggleSpokenYardage()
            }
            .accessibilityLabel(session.speaker.isSpeaking ? "Stop speaking" : "Speak yardage")
            .accessibilityHint("Reads the hole and distances to the middle, front, and back of the green aloud.")
        }
        .padding(8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(PBTheme.hairline, lineWidth: 1))
    }

    @ObservedObject private var chaos = ChaosGlassesController.shared

    private var chaosStatus: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                Text(chaos.statusLine)
                    .accessibilityIdentifier("chaosStatus")
                Text(chaos.displayShowsYardage ? "Yardage visible" : "Yardage blank")
                    .accessibilityIdentifier("chaosYardageVisible")
                Text(String(format: "Longest blank %.1f s", chaos.longestBlank))
                    .accessibilityIdentifier("chaosLongestBlank")
                Text(chaos.scorePromptVisible ? "Score prompt open" : "Score prompt closed")
                    .accessibilityIdentifier("chaosScorePrompt")
                if let result = chaos.result {
                    Text("Restart storms \(result.restartStorms)")
                        .accessibilityIdentifier("chaosRestartStorms")
                    Text(result.fallbackActivated ? "Display-only fallback on" : "Display-only fallback off")
                        .accessibilityIdentifier("chaosFallback")
                    Text("Phantom score entries \(result.phantomScoreEntries)")
                        .accessibilityIdentifier("chaosPhantomScores")
                    Text(result.health.passed ? "Glasses health: Pass" : "Glasses health: Fail")
                        .accessibilityIdentifier("chaosHealth")
                    Text(String(format: "Drops %d", result.health.deviceEndedSessions))
                        .accessibilityIdentifier("chaosDrops")
                }
            }
            .font(.caption)
            .padding(8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding(.bottom, 90)
        }
        .allowsHitTesting(false)
    }

    private var hudOverlay: some View {
        VStack {
            HStack {
                Spacer()
                HUDPreviewCard(snapshot: session.previewSnapshot, compact: true)
                    .frame(width: 168)
                    .offset(hudOffset)
                    .gesture(
                        DragGesture()
                            .onChanged { hudOffset = $0.translation }
                    )
                    .onTapGesture {
                        session.hudPreviewVisible = false
                    }
                    .padding(.top, (!session.holeHazards.isEmpty || !session.layupOptions.isEmpty || session.activeTrackedShot != nil) ? 124 : 78)
                    .padding(.trailing, 12)
            }
            Spacer()
        }
        .allowsHitTesting(true)
    }

    private func holeStepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .frame(width: 36, height: 36)
                .background(PBTheme.interactive.opacity(0.7), in: Circle())
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func dockButton(_ title: String, icon: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(PBTheme.ivory)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(fill, in: Capsule())
        }
        .buttonStyle(PressableButtonStyle())
    }
}

struct ScoreEntrySheet: View {
    @ObservedObject var session: RoundSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let hole = session.currentHole
        let score = hole.flatMap { h in session.round?.scores.first(where: { $0.hole == h.number }) }
        let settings = session.round?.resolvedSettings ?? RoundSettings()
        NavigationStack {
            ZStack {
                FairwayBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        HStack(spacing: 10) {
                            ThumbButton(title: "−") { session.nudgeScore(-1) }
                            VStack(spacing: 2) {
                                Text(session.pendingScoreHole.map { "Hole \($0) score" } ?? "Score")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(PBTheme.mute)
                                Text("\(session.stepperValue)")
                                    .font(.pbHero(36))
                                    .foregroundStyle(PBTheme.ivory)
                            }
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .pbCard(radius: 16, fill: PBTheme.interactive)
                            ThumbButton(title: "+") { session.nudgeScore(1) }
                        }
                        Button("Par") {
                            PBHaptics.tap()
                            if let hole {
                                session.beginScorePromptForCurrentHole()
                                let current = session.pendingScore ?? hole.par
                                session.nudgeScore(hole.par - current)
                            }
                        }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(PBTheme.interactive, in: Capsule())

                        if settings.trackFIR {
                            statSection(title: "Fairway — Tee Shot") {
                                chip("Left", selected: score?.fairway == .left) { session.setFairway(.left) }
                                chip("Fairway Hit", selected: score?.fairway == .hit) { session.setFairway(.hit) }
                                chip("Right", selected: score?.fairway == .right) { session.setFairway(.right) }
                            }
                        }
                        if settings.trackGIR {
                            statSection(title: "Green in Regulation", subtitle: "On green in par minus 2") {
                                chip("Hit Green", selected: score?.gir == .hit) { session.setGir(.hit) }
                                chip("Missed", selected: score?.gir == .miss) { session.setGir(.miss) }
                            }
                        }
                        if settings.trackPutts {
                            statSection(title: "Putts") {
                                chip("0", selected: score?.putts == 0) { session.setPutts(0) }
                                chip("1", selected: score?.putts == 1) { session.setPutts(1) }
                                chip("2", selected: score?.putts == 2) { session.setPutts(2) }
                                chip("3+", selected: (score?.putts ?? -1) >= 3) { session.setPutts(3) }
                            }
                        }
                        if settings.trackPenalties {
                            statSection(title: "Penalties") {
                                chip("None", selected: (score?.penalties ?? 0) == 0) { session.setPenalties(0) }
                                chip("1 penalty", selected: score?.penalties == 1) { session.setPenalties(1) }
                                chip("2+", selected: (score?.penalties ?? 0) >= 2) { session.setPenalties(2) }
                            }
                        }
                        PrimaryCTA(title: "Save score") {
                            session.confirmScore()
                            dismiss()
                        }
                        Button("End Round") {
                            session.finishRound()
                            dismiss()
                        }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PBTheme.coral)
                    }
                    .padding(18)
                }
            }
            .navigationTitle(hole.map { "Hole \($0.number)" } ?? "Score")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func statSection<Content: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder chips: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
            }
            HStack(spacing: 8) {
                chips()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(selected ? PBTheme.onPrimary : PBTheme.ivory)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(selected ? PBTheme.primaryFill : PBTheme.interactive, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
