import SwiftUI

struct ActiveRoundView: View {
    @ObservedObject var session: RoundSession
    @State private var showScorecard = false
    @State private var showGallery = false

    var body: some View {
        ZStack {
            FairwayBackground()
            if let round = session.round, let hole = session.currentHole {
                VStack(spacing: 14) {
                    header(round: round, hole: hole)
                    yardageHero
                    quickStats(hole: hole)
                    Spacer(minLength: 8)
                    thumbBar
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .gesture(
                    DragGesture(minimumDistance: 40).onEnded { value in
                        if value.translation.width < -40 { session.setHole(round.currentHole + 1) }
                        if value.translation.width > 40 { session.setHole(round.currentHole - 1) }
                    }
                )
            }
        }
        .sheet(isPresented: $showScorecard) {
            ScorecardView(session: session)
        }
        .sheet(isPresented: $showGallery) {
            ShotGalleryView(session: session)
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

    private func header(round: GolfRound, hole: HoleGeometry) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(round.course.name.uppercased())
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PBTheme.mute)
                    .tracking(1.1)
                Text("H\(hole.number)  ·  Par \(hole.par)")
                    .font(.pbNumber(28, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                ToParBadge(text: session.toParText)
                GPSAccuracyPill(yardage: session.yardage)
            }
        }
    }

    private var yardageHero: some View {
        VStack(spacing: 2) {
            labeledYards("BACK", session.yardage.back, size: 28)
            Text(session.yardage.isStale ? "—" : "\(session.yardage.center ?? 0)")
                .font(.pbHero(108))
                .foregroundStyle(session.yardage.isStale ? PBTheme.amber : PBTheme.ivory)
                .minimumScaleFactor(0.6)
            Text("CENTER")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(PBTheme.emerald)
                .tracking(2)
            labeledYards("FRONT", session.yardage.front, size: 28)
            if session.yardage.isStale {
                Text(session.yardage.warning ?? "GPS unreliable")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PBTheme.amber)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onTapGesture { session.speakYardage() }
    }

    private func labeledYards(_ label: String, _ value: Int?, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(PBTheme.mute)
                .frame(width: 52, alignment: .trailing)
            Text(session.yardage.isStale ? "—" : "\(value ?? 0)")
                .font(.pbNumber(size, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
        }
    }

    private func quickStats(hole: HoleGeometry) -> some View {
        let score = session.round?.scores.first(where: { $0.hole == hole.number })
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                chip("←", selected: score?.fairway == .left) { session.setFairway(.left) }
                chip("FW ✓", selected: score?.fairway == .hit) { session.setFairway(.hit) }
                chip("→", selected: score?.fairway == .right) { session.setFairway(.right) }
                chip("GIR ✓", selected: score?.gir == .hit) { session.setGir(.hit) }
                chip("GIR ✗", selected: score?.gir == .miss) { session.setGir(.miss) }
            }
            HStack(spacing: 8) {
                chip("1 putt", selected: score?.putts == 1) { session.setPutts(1) }
                chip("2 putts", selected: score?.putts == 2) { session.setPutts(2) }
                chip("3+ putts", selected: (score?.putts ?? 0) >= 3) { session.setPutts(3) }
                Spacer()
                Button("Clips") { showGallery = true }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PBTheme.emerald)
            }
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

    private var thumbBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ThumbButton(title: "−") { session.nudgeScore(-1) }
                Button {
                    session.confirmScore()
                } label: {
                    VStack(spacing: 2) {
                        Text(session.pendingScoreHole.map { "H\($0) SCORE" } ?? "SCORE")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(PBTheme.mute)
                        Text("\(session.pendingScoreHole != nil ? (session.pendingScore ?? session.stepperValue) : session.stepperValue)")
                            .font(.pbHero(32))
                            .foregroundStyle(PBTheme.ivory)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                ThumbButton(title: "+") { session.nudgeScore(1) }
            }
            Button {
                Task { await session.recordShotClip() }
            } label: {
                HStack {
                    Circle()
                        .fill(session.isRecording ? PBTheme.coral : PBTheme.ivory)
                        .frame(width: 12, height: 12)
                    Text(session.isRecording ? "Recording \(session.recordingRemaining)s" : "Record Shot Clip")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(session.isRecording ? PBTheme.ivory : PBTheme.slate)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(session.isRecording ? PBTheme.coral : PBTheme.emerald, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            HStack(spacing: 10) {
                ThumbButton(title: "Prev Hole") { session.setHole((session.round?.currentHole ?? 1) - 1) }
                ThumbButton(title: "Card") { showScorecard = true }
                ThumbButton(title: "Next Hole") { session.setHole((session.round?.currentHole ?? 1) + 1) }
            }
            HStack {
                Text(session.glassesStatus)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                Button("End Round") { session.finishRound() }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PBTheme.coral)
            }
        }
    }
}
