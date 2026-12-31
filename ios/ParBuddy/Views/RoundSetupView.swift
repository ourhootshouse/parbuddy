import SwiftUI

struct RoundSetupView: View {
    @ObservedObject var session: RoundSession
    let course: CourseDetail
    @ObservedObject private var offlineManager = OfflineCourseManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var teeId: String
    @State private var length: RoundLength = .eighteen
    @State private var startingHole: Int = 1
    @State private var trackPutts = true
    @State private var trackFIR = true
    @State private var trackGIR = true
    @State private var trackPenalties = false
    @State private var unit: DistanceUnit = .yards
    @State private var keepScreenOn = true
    @State private var shareLiveWithFriends = true
    @State private var glassesMode: GlassesHUDMode = .simulated
    @State private var voiceAnnouncements = true
    @State private var groupEnabled = false
    @State private var groupPlayers: [GroupPlayer] = []
    @State private var groupGames: [SideGame] = []
    @State private var groupSync = true

    init(session: RoundSession, course: CourseDetail) {
        self.session = session
        self.course = course
        _teeId = State(initialValue: course.tees.first(where: { $0.id == "white" })?.id ?? course.tees.first?.id ?? "white")
        _glassesMode = State(initialValue: session.glassesMode)
        _voiceAnnouncements = State(initialValue: session.voiceAnnouncementsEnabled)
    }

    private var selectedTee: TeeSet? {
        course.tees.first(where: { $0.id == teeId })
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            FairwayBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero
                    teeSelector
                    formatCard
                    groupCard
                    settingsCard
                    trackingCard
                }
                .padding(18)
                .padding(.bottom, 108)
            }
            startBar
        }
        .navigationTitle("Round Setup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PBTheme.canvas.opacity(0.9), for: .navigationBar)
        .onChange(of: length) { _, newValue in
            switch newValue {
            case .frontNine: startingHole = 1
            case .backNine: startingHole = min(10, course.holes.count)
            case .eighteen: startingHole = 1
            case .custom: break
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(course.name)
                .font(.system(size: 28, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            Text(course.city ?? "Round setup")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PBTheme.mute)
            HStack(spacing: 8) {
                MetaPill(text: "\(course.holeCount) Holes", tint: PBTheme.ivory)
                MetaPill(text: "Par \(course.totalPar)", tint: PBTheme.amber)
                let yards = course.totalYards(teeId: teeId)
                if yards > 0 {
                    MetaPill(text: "\(yards) yd", tint: PBTheme.emerald)
                }
            }
            offlineActionRow
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pbCard()
    }

    private var offlineActionRow: some View {
        let downloaded = offlineManager.isDownloaded(course.id)
        let downloading = offlineManager.downloadingIds.contains(course.id)
        return HStack(spacing: 10) {
            if downloaded {
                Label("Saved for offline", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PBTheme.sage)
                if let rec = offlineManager.record(for: course.id) {
                    Text(rec.formattedSize)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                }
                Spacer()
                Button("Remove") {
                    PBHaptics.tap()
                    offlineManager.delete(courseId: course.id)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PBTheme.mute)
            } else {
                Button {
                    PBHaptics.tap()
                    offlineManager.cacheCourse(course)
                } label: {
                    HStack(spacing: 6) {
                        if downloading {
                            ProgressView().tint(PBTheme.ivory).scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                        Text("Download for offline")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(PBTheme.ivory)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(PBTheme.secondaryFill, in: Capsule())
                    .overlay(Capsule().stroke(PBTheme.secondaryBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(downloading)
                Spacer()
            }
        }
        .padding(.top, 4)
    }

    private var teeSelector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TEES")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(course.tees) { tee in
                        Button {
                            PBHaptics.tap()
                            teeId = tee.id
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    TeeDot(tee: tee, size: 14)
                                    Text(tee.name)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(PBTheme.ivory)
                                }
                                Text("\(course.totalYards(teeId: tee.id)) yd")
                                    .font(.pbNumber(18, weight: .heavy))
                                    .foregroundStyle(PBTheme.ivory)
                                Text(ratingLine(tee))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PBTheme.mute)
                            }
                            .padding(14)
                            .frame(width: 132, alignment: .leading)
                            .background(teeId == tee.id ? PBTheme.emerald.opacity(0.16) : PBTheme.interactive, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(teeId == tee.id ? PBTheme.emerald : PBTheme.hairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                }
            }
        }
        .padding(16)
        .pbCard()
    }

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ROUND FORMAT")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            SegmentedPills(
                options: [RoundLength.eighteen, .frontNine, .backNine],
                selection: $length,
                title: { option in
                    switch option {
                    case .eighteen: return "18 Holes"
                    case .frontNine: return "Front 9"
                    case .backNine: return "Back 9"
                    case .custom: return "Custom"
                    }
                }
            )
            HStack {
                Text("Starting hole")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PBTheme.ivory)
                Spacer()
                HStack(spacing: 8) {
                    stepperButton("minus") {
                        startingHole = max(1, startingHole - 1)
                        length = .custom
                    }
                    Text("\(startingHole)")
                        .font(.pbNumber(18, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                        .frame(minWidth: 28)
                    stepperButton("plus") {
                        startingHole = min(course.holes.count, startingHole + 1)
                        length = .custom
                    }
                }
            }
            .frame(minHeight: 44)
        }
        .padding(16)
        .pbCard()
    }

    private var groupCard: some View {
        GroupPlaySetupCard(
            course: course,
            teeId: $teeId,
            enabled: $groupEnabled,
            players: $groupPlayers,
            games: $groupGames,
            syncWithFriends: $groupSync
        )
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SETTINGS")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            SettingsRow(icon: "ruler", title: "Distance Units") {
                SegmentedPills(options: DistanceUnit.allCases, selection: $unit, title: \.label)
                    .frame(width: 168)
            }
            SettingsRow(icon: "sun.max.fill", title: "Keep Screen On") {
                Toggle("", isOn: $keepScreenOn)
                    .labelsHidden()
                    .tint(PBTheme.primaryFill)
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsRow(icon: "eyeglasses", title: "Glasses HUD Mode") {
                    EmptyView()
                }
                SegmentedPills(
                    options: GlassesHUDMode.allCases,
                    selection: $glassesMode,
                    title: \.shortTitle
                )
            }
            SettingsRow(icon: "speaker.wave.2.fill", title: "Voice Yardage") {
                Toggle("", isOn: $voiceAnnouncements)
                    .labelsHidden()
                    .tint(PBTheme.primaryFill)
            }
            SettingsRow(icon: "person.2.fill", title: "Share Live with Friends") {
                Toggle("", isOn: $shareLiveWithFriends)
                    .labelsHidden()
                    .tint(PBTheme.emerald)
            }
            Divider()
            GlassesDiagnosticsLink()
            Divider()
            ShowIntroAgainButton()
            Divider()
            DeleteAllHistoryButton(session: session)
        }
        .padding(16)
        .pbCard()
    }

    private var trackingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TRACKING")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            toggleRow("Putts", isOn: $trackPutts)
            toggleRow("Fairways", isOn: $trackFIR)
            toggleRow("Greens in regulation", isOn: $trackGIR)
            toggleRow("Penalties", isOn: $trackPenalties)
        }
        .padding(16)
        .pbCard()
    }

    private var startBar: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [PBTheme.canvas.opacity(0), PBTheme.canvas.opacity(0.92)], startPoint: .top, endPoint: .bottom)
                .frame(height: 18)
            PrimaryCTA(title: "Start Round", icon: "flag.fill") {
                session.setGlassesMode(glassesMode)
                session.setVoiceAnnouncementsEnabled(voiceAnnouncements)
                if glassesMode == .live, session.glasses.requiresPairingConfirmation {
                    session.requestPairing()
                }
                let setup = RoundSetup(
                    teeId: teeId,
                    length: length,
                    startingHole: startingHole,
                    settings: RoundSettings(
                        trackPutts: trackPutts,
                        trackFIR: trackFIR,
                        trackGIR: trackGIR,
                        trackPenalties: trackPenalties,
                        distanceUnit: unit,
                        keepScreenOn: keepScreenOn,
                        glassesHUDMode: glassesMode,
                        voiceYardageAnnouncements: voiceAnnouncements,
                        shareLiveWithFriends: shareLiveWithFriends
                    )
                )
                if groupEnabled, groupPlayers.count >= 2 {
                    GroupPlayController.shared.pendingDraft = GroupSetupDraft(
                        players: groupPlayers,
                        games: groupGames,
                        syncWithFriends: groupSync
                    )
                } else {
                    GroupPlayController.shared.pendingDraft = nil
                }
                session.startRound(course: course, setup: setup)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
            .background(.ultraThinMaterial)
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .tint(PBTheme.primaryFill)
            .foregroundStyle(PBTheme.ivory)
            .frame(minHeight: 44)
    }

    private func stepperButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 36, height: 36)
                .background(PBTheme.interactive, in: Circle())
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func ratingLine(_ tee: TeeSet) -> String {
        let rating = tee.rating.map { String(format: "%.1f", $0) } ?? "—"
        let slope = tee.slope.map(String.init) ?? "—"
        return "\(rating) / \(slope)"
    }
}
