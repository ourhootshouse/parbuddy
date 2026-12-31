import SwiftUI

struct WatchRootView: View {
    @ObservedObject var manager: WatchSessionManager
    @State private var selectedTab = 0

    var body: some View {
        Group {
            if let state = manager.roundState {
                TabView(selection: $selectedTab) {
                    WatchYardageView(
                        manager: manager,
                        state: state,
                        onOpenScore: { selectedTab = 1 }
                    )
                    .tag(0)

                    WatchScoreEntryView(
                        manager: manager,
                        state: state,
                        onSaved: { selectedTab = 0 }
                    )
                    .tag(1)
                }
                .tabViewStyle(.page)
            } else {
                WatchIdleView(onRefresh: { manager.requestSync() })
            }
        }
        .background(PBWatchTheme.canvas)
    }
}

private struct WatchYardageView: View {
    @ObservedObject var manager: WatchSessionManager
    let state: WatchRoundState
    let onOpenScore: () -> Void

    private var holePar: Int {
        state.currentHoleData?.par ?? 4
    }

    var body: some View {
        VStack(spacing: 4) {
            // Top bar: Hole, Par, Score to Par
            HStack {
                Text("H\(state.currentHole) · P\(holePar)")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(PBWatchTheme.sage)
                Spacer()
                Text(state.toParText)
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundStyle(PBWatchTheme.ivory)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(PBWatchTheme.primaryFill, in: Capsule())
            }

            Spacer(minLength: 0)

            // Back / Center / Front yardages
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("B")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(PBWatchTheme.sage)
                Text(manager.backYardage.map(String.init) ?? "—")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(PBWatchTheme.sage)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(manager.centerYardage.map(String.init) ?? "—")
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(PBWatchTheme.ivory)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text(state.unitAbbreviation)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PBWatchTheme.mute)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("F")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(PBWatchTheme.coral)
                Text(manager.frontYardage.map(String.init) ?? "—")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(PBWatchTheme.coral)
            }

            Text(manager.gpsSource)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PBWatchTheme.mute)

            Spacer(minLength: 0)

            // Quick hole & score controls
            HStack(spacing: 8) {
                Button {
                    manager.stepHole(-1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 34, height: 30)
                        .background(PBWatchTheme.card, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    onOpenScore()
                } label: {
                    Text(currentScoreButtonLabel)
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(PBWatchTheme.ivory)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(PBWatchTheme.primaryFill, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    manager.stepHole(1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 34, height: 30)
                        .background(PBWatchTheme.card, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }

    private var currentScoreButtonLabel: String {
        if let strokes = state.score(for: state.currentHole)?.strokes {
            return "Score \(strokes)"
        }
        return "Score"
    }
}

private struct WatchScoreEntryView: View {
    @ObservedObject var manager: WatchSessionManager
    let state: WatchRoundState
    let onSaved: () -> Void

    @State private var crownStrokes: Double = 4
    @State private var putts: Int = 2

    private var holePar: Int {
        state.currentHoleData?.par ?? 4
    }

    private var strokesInt: Int {
        max(1, min(15, Int(crownStrokes.rounded())))
    }

    var body: some View {
        VStack(spacing: 6) {
            Text("Hole \(state.currentHole) · Par \(holePar)")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(PBWatchTheme.sage)

            // Digital Crown + button strokes picker
            HStack(spacing: 12) {
                Button {
                    crownStrokes = max(1, crownStrokes.rounded() - 1)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(PBWatchTheme.card, in: Circle())
                }
                .buttonStyle(.plain)

                VStack(spacing: 0) {
                    Text("\(strokesInt)")
                        .font(.system(size: 38, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(scoreColor)
                    Text(scoreLabel)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(PBWatchTheme.mute)
                }
                .frame(minWidth: 54)
                .focusable(true)
                .digitalCrownRotation(
                    $crownStrokes,
                    from: 1,
                    through: 15,
                    by: 1,
                    sensitivity: .medium,
                    isContinuous: false,
                    isHapticFeedbackEnabled: true
                )

                Button {
                    crownStrokes = min(15, crownStrokes.rounded() + 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(PBWatchTheme.card, in: Circle())
                }
                .buttonStyle(.plain)
            }

            // Putts stepper
            HStack(spacing: 10) {
                Text("Putts")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PBWatchTheme.mute)
                Spacer()
                Button {
                    putts = max(0, putts - 1)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(PBWatchTheme.card, in: Circle())
                }
                .buttonStyle(.plain)

                Text("\(putts)")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(PBWatchTheme.ivory)
                    .frame(minWidth: 18)

                Button {
                    putts = min(6, putts + 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(PBWatchTheme.card, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)

            Button {
                manager.saveScore(
                    hole: state.currentHole,
                    strokes: strokesInt,
                    putts: putts,
                    advanceAfter: true
                )
                onSaved()
            } label: {
                Text("Save & Next")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(PBWatchTheme.ivory)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(PBWatchTheme.primaryFill, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .onAppear { syncDefaults() }
        .onChange(of: state.currentHole) { _, _ in syncDefaults() }
    }

    private func syncDefaults() {
        let existing = state.score(for: state.currentHole)
        crownStrokes = Double(existing?.strokes ?? holePar)
        putts = existing?.putts ?? 2
    }

    private var scoreDelta: Int { strokesInt - holePar }

    private var scoreColor: Color {
        if scoreDelta <= -1 { return PBWatchTheme.sage }
        if scoreDelta == 0 { return PBWatchTheme.ivory }
        if scoreDelta == 1 { return PBWatchTheme.amber }
        return PBWatchTheme.coral
    }

    private var scoreLabel: String {
        switch scoreDelta {
        case ...(-2): return "Eagle"
        case -1: return "Birdie"
        case 0: return "Par"
        case 1: return "Bogey"
        case 2: return "Double"
        default: return "+\(scoreDelta)"
        }
    }
}

private struct WatchIdleView: View {
    let onRefresh: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "flag.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(PBWatchTheme.sage)
            Text("ParBuddy")
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .foregroundStyle(PBWatchTheme.ivory)
            Text("Start a round on iPhone to sync yardages & scoring.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(PBWatchTheme.mute)
                .multilineTextAlignment(.center)
            Button("Sync Now", action: onRefresh)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(PBWatchTheme.ivory)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(PBWatchTheme.primaryFill, in: Capsule())
                .buttonStyle(.plain)
        }
        .padding(8)
    }
}
