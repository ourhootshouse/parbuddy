import SwiftUI

struct HistoryView: View {
    @ObservedObject var session: RoundSession
    @Binding var selectedTab: AppTab
    @State private var selected: GolfRound?

    var body: some View {
        ZStack {
            FairwayBackground()
            if session.history.isEmpty {
                EmptyStateCard(
                    icon: "flag.checkered",
                    title: "No rounds yet",
                    message: "Finished rounds stay on this iPhone, even in airplane mode.",
                    buttonTitle: "Start Your First Round"
                ) {
                    selectedTab = .play
                }
                .padding(18)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("History")
                            .font(.system(size: 34, weight: .heavy))
                            .foregroundStyle(PBTheme.ivory)
                        ForEach(session.history) { round in
                            historyCard(round)
                        }
                    }
                    .padding(18)
                }
            }
        }
        .navigationBarHidden(true)
        .sheet(item: $selected) { round in
            ScorecardView(session: session, round: round)
        }
    }

    private func historyCard(_ round: GolfRound) -> some View {
        let stats = ScoreMath.summary(for: round)
        let tee = round.course.tees.first(where: { $0.id == round.teeId })
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(round.course.name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                    Text(round.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                    HStack(spacing: 6) {
                        if let tee {
                            TeeDot(tee: tee)
                        }
                        Text(round.teeName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PBTheme.mute)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text(stats.strokes == 0 ? "—" : "\(stats.strokes)")
                        .font(.pbNumber(32, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    ToParBadge(text: GeoMath.formatToPar(stats.toPar), compact: true)
                }
            }
            HStack(spacing: 0) {
                stat("Score", stats.strokes == 0 ? "—" : "\(stats.strokes)")
                stat("Putts", "\(stats.putts)")
                stat("GIR %", stats.girPercent.map { "\($0)%" } ?? "—")
                stat("FIR %", stats.firPercent.map { "\($0)%" } ?? "—")
            }
            Button {
                PBHaptics.tap()
                selected = round
            } label: {
                Text("Scorecard")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PBTheme.canvas)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(PBTheme.emerald, in: Capsule())
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(16)
        .pbCard()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(PBTheme.mute)
            Text(value)
                .font(.pbNumber(16, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
        }
        .frame(maxWidth: .infinity)
    }
}
