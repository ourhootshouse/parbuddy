import SwiftUI

struct HistoryView: View {
    @ObservedObject var session: RoundSession

    var body: some View {
        ZStack {
            FairwayBackground()
            if session.history.isEmpty {
                Text("Finished rounds stay on this iPhone, even in airplane mode.")
                    .foregroundStyle(PBTheme.mute)
                    .padding()
            } else {
                List(session.history) { round in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(round.course.name).font(.system(size: 18, weight: .bold))
                        Text("\(round.teeName) · \(round.startedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        Text(GeoMath.formatToPar(ScoreMath.toPar(scores: round.scores, holes: round.course.holes)))
                            .font(.pbNumber(20, weight: .heavy))
                    }
                    .listRowBackground(PBTheme.card)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("History")
    }
}
