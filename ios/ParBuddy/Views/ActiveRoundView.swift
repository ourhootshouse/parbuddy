import SwiftUI
import UIKit

struct ActiveRoundView: View {
    @ObservedObject var session: RoundSession
    @State private var showScorecard = false
    @State private var showGallery = false
    @State private var showScore = false
    @State private var recenterToken = 0

    var body: some View {
        ZStack {
            HoleMapView(session: session, recenterToken: recenterToken)
            if let round = session.round, let hole = session.currentHole {
                VStack(spacing: 0) {
                    topBar(round: round, hole: hole)
                    Spacer()
                    HStack(alignment: .bottom) {
                        yardageModule
                        Spacer()
                        scoreModule
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 18)
                }
                rightActions
            }
        }
        .sheet(isPresented: $showScorecard) {
            ScorecardView(session: session)
        }
        .sheet(isPresented: $showGallery) {
            ShotGalleryView(session: session)
        }
        .sheet(isPresented: $showScore) {
            ScoreEntrySheet(session: session)
                .presentationDetents([.medium, .large])
        }
        .onAppear { session.applyIdleTimer() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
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
            Button { session.stepHole(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
            }
            VStack(spacing: 2) {
                Text("Hole \(hole.number) · Par \(hole.par) · \(yards.map(String.init) ?? "—") \(session.distanceUnit.abbreviation)")
                    .font(.pbNumber(15, weight: .heavy))
                GPSAccuracyPill(yardage: session.yardage)
            }
            Button { session.stepHole(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .bold))
            }
        }
        .foregroundStyle(PBTheme.ivory)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(PBTheme.overlay, in: Capsule())
        .padding(.top, 10)
    }

    private var yardageModule: some View {
        VStack(alignment: .leading, spacing: 4) {
            yardageRow(symbol: "▲", value: session.yardage.back, color: PBTheme.backGreen, hero: false)
            yardageRow(symbol: "▬", value: session.yardage.center, color: PBTheme.centerYellow, hero: true)
            yardageRow(symbol: "▼", value: session.yardage.front, color: PBTheme.frontRed, hero: false)
        }
        .padding(12)
        .background(PBTheme.overlay, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { session.speakYardage() }
    }

    private func yardageRow(symbol: String, value: Int?, color: Color, hero: Bool) -> some View {
        HStack(spacing: 8) {
            Text(symbol)
                .font(.system(size: hero ? 16 : 13, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 18)
            Text(session.yardage.isStale ? "—" : "\(value ?? 0)")
                .font(.pbNumber(hero ? 32 : 20, weight: .heavy))
                .foregroundStyle(color)
        }
    }

    private var scoreModule: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Text(session.toParText)
                .font(.pbNumber(22, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(PBTheme.overlay, in: Capsule())
            Button {
                session.beginScorePromptForCurrentHole()
                showScore = true
            } label: {
                Text("Add Score")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(PBTheme.slate)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(PBTheme.emerald, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var rightActions: some View {
        VStack(spacing: 10) {
            Spacer()
            fab(session.isRecording ? "\(session.recordingRemaining)" : "REC", fill: session.isRecording ? PBTheme.coral : PBTheme.overlay) {
                Task { await session.recordShotClip() }
            }
            fab("Card", fill: PBTheme.overlay) { showScorecard = true }
            fab("Shots", fill: PBTheme.overlay) { showGallery = true }
            fab("⌖", fill: PBTheme.overlay) { recenterToken += 1 }
            Spacer().frame(height: 150)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 12)
    }

    private func fab(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 52, height: 52)
                .background(fill, in: Circle())
        }
        .buttonStyle(.plain)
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
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    ThumbButton(title: "−") { session.nudgeScore(-1) }
                    VStack(spacing: 2) {
                        Text(session.pendingScoreHole.map { "H\($0) SCORE" } ?? "SCORE")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(PBTheme.mute)
                        Text("\(session.stepperValue)")
                            .font(.pbHero(36))
                            .foregroundStyle(PBTheme.ivory)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    ThumbButton(title: "+") { session.nudgeScore(1) }
                }
                Button("Par") {
                    if let hole {
                        session.beginScorePromptForCurrentHole()
                        let current = session.pendingScore ?? hole.par
                        session.nudgeScore(hole.par - current)
                    }
                }
                .buttonStyle(.bordered)
                if settings.trackFIR {
                    HStack(spacing: 8) {
                        chip("←", selected: score?.fairway == .left) { session.setFairway(.left) }
                        chip("FW ✓", selected: score?.fairway == .hit) { session.setFairway(.hit) }
                        chip("→", selected: score?.fairway == .right) { session.setFairway(.right) }
                    }
                }
                if settings.trackGIR {
                    HStack(spacing: 8) {
                        chip("GIR ✓", selected: score?.gir == .hit) { session.setGir(.hit) }
                        chip("GIR ✗", selected: score?.gir == .miss) { session.setGir(.miss) }
                    }
                }
                if settings.trackPutts {
                    HStack(spacing: 8) {
                        chip("1 putt", selected: score?.putts == 1) { session.setPutts(1) }
                        chip("2 putts", selected: score?.putts == 2) { session.setPutts(2) }
                        chip("3+ putts", selected: (score?.putts ?? 0) >= 3) { session.setPutts(3) }
                    }
                }
                if settings.trackPenalties {
                    HStack(spacing: 8) {
                        chip("No pen", selected: (score?.penalties ?? 0) == 0) { session.setPenalties(0) }
                        chip("1 pen", selected: score?.penalties == 1) { session.setPenalties(1) }
                        chip("2+ pen", selected: (score?.penalties ?? 0) >= 2) { session.setPenalties(2) }
                    }
                }
                Button("Save score") {
                    session.confirmScore()
                    dismiss()
                }
                .font(.system(size: 18, weight: .heavy))
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(PBTheme.emerald, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(PBTheme.slate)
                Button("End Round") {
                    session.finishRound()
                    dismiss()
                }
                .foregroundStyle(PBTheme.coral)
                Spacer()
            }
            .padding(18)
            .background(PBTheme.slate)
            .navigationTitle(hole.map { "Hole \($0.number)" } ?? "Score")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(selected ? PBTheme.slate : PBTheme.ivory)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(selected ? PBTheme.emerald : PBTheme.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
