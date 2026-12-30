import SwiftUI

struct ScorecardView: View {
    @ObservedObject var session: RoundSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                if let round = session.round {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                Text(round.course.name)
                                    .font(.system(size: 22, weight: .heavy))
                                Spacer()
                                ToParBadge(text: session.toParText)
                            }
                            .foregroundStyle(PBTheme.ivory)
                            nine(title: "Front 9", holes: Array(round.course.holes.prefix(9)), round: round)
                            nine(title: "Back 9", holes: Array(round.course.holes.suffix(9)), round: round)
                            totals(round)
                            legend
                        }
                        .padding(18)
                    }
                }
            }
            .navigationTitle("Scorecard")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func nine(title: String, holes: [HoleGeometry], round: GolfRound) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(PBTheme.mute)
            ForEach(holes) { hole in
                let strokes = round.scores.first(where: { $0.hole == hole.number })?.strokes
                HStack {
                    Text("\(hole.number)")
                        .font(.pbNumber(16))
                        .frame(width: 28, alignment: .leading)
                    Text("Par \(hole.par)")
                        .font(.pbNumber(15, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                    Spacer()
                    ScoreMarkView(strokes: strokes, par: hole.par)
                }
                .foregroundStyle(PBTheme.ivory)
                .padding(.vertical, 4)
            }
        }
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func totals(_ round: GolfRound) -> some View {
        let front = ScoreMath.strokeTotal(scores: round.scores, holes: 1...9)
        let back = ScoreMath.strokeTotal(scores: round.scores, holes: 10...18)
        return HStack {
            totalCell("OUT", front)
            totalCell("IN", back)
            totalCell("TOT", front + back)
        }
    }

    private func totalCell(_ label: String, _ value: Int) -> some View {
        VStack {
            Text(label).font(.system(size: 12, weight: .bold)).foregroundStyle(PBTheme.mute)
            Text("\(value)").font(.pbHero(28)).foregroundStyle(PBTheme.ivory)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("◎ Eagle or better    ○ Birdie    4 Par    □ Bogey    ▣ Double+")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PBTheme.mute)
        }
    }
}
