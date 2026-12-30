import SwiftUI

struct HistoryView: View {
    @ObservedObject var session: RoundSession
    @State private var selected: GolfRound?

    var body: some View {
        ZStack {
            FairwayBackground()
            if session.history.isEmpty {
                Text("Finished rounds stay on this iPhone, even in airplane mode.")
                    .foregroundStyle(PBTheme.mute)
                    .padding()
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(session.history) { round in
                            historyCard(round)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("History")
        .sheet(item: $selected) { round in
            ScorecardView(session: session, round: round)
        }
    }

    private func historyCard(_ round: GolfRound) -> some View {
        let stats = ScoreMath.summary(for: round)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(round.course.name)
                        .font(.system(size: 18, weight: .bold))
                    Text("\(round.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(stats.holesPlayed) holes")
                        .font(.system(size: 13))
                        .foregroundStyle(PBTheme.mute)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(stats.strokes == 0 ? "—" : "\(stats.strokes)")
                        .font(.pbNumber(24, weight: .heavy))
                    Text(GeoMath.formatToPar(stats.toPar))
                        .font(.pbNumber(14, weight: .bold))
                        .foregroundStyle(PBTheme.emerald)
                }
            }
            HStack(spacing: 12) {
                stat("Putts", "\(stats.putts)")
                stat("GIR", stats.girPercent.map { "\($0)%" } ?? "—")
                stat("FIR", stats.firPercent.map { "\($0)%" } ?? "—")
                Spacer()
                Button("Scorecard") { selected = round }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PBTheme.slate)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(PBTheme.emerald, in: Capsule())
            }
        }
        .foregroundStyle(PBTheme.ivory)
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(PBTheme.mute)
            Text(value)
                .font(.pbNumber(16, weight: .heavy))
        }
    }
}
