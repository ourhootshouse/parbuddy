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

                            ScrollView(.horizontal, showsIndicators: false) {
                                nineTable(
                                    title: "OUT",
                                    holes: Array(round.course.holes.prefix(9)),
                                    round: round,
                                    totals: [("OUT", ScoreMath.strokeTotal(scores: round.scores, holes: 1...9))],
                                    parTotals: [round.course.holes.prefix(9).map(\.par).reduce(0, +)]
                                )
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                nineTable(
                                    title: "IN",
                                    holes: Array(round.course.holes.dropFirst(9)),
                                    round: round,
                                    totals: [
                                        ("IN", ScoreMath.strokeTotal(scores: round.scores, holes: 10...18)),
                                        ("TOT", ScoreMath.strokeTotal(scores: round.scores, holes: 1...18)),
                                    ],
                                    parTotals: [
                                        round.course.holes.dropFirst(9).map(\.par).reduce(0, +),
                                        round.course.holes.map(\.par).reduce(0, +),
                                    ]
                                )
                            }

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

    private func nineTable(
        title: String,
        holes: [HoleGeometry],
        round: GolfRound,
        totals: [(String, Int)],
        parTotals: [Int]
    ) -> some View {
        let columns = holes.map(\.number)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(PBTheme.mute)
            VStack(spacing: 0) {
                headerRow(labels: columns.map(String.init) + totals.map(\.0))
                valueRow(
                    title: "PAR",
                    values: holes.map { "\($0.par)" } + parTotals.map(String.init)
                )
                scoreRow(holes: holes, round: round, totals: totals)
            }
            .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func headerRow(labels: [String]) -> some View {
        HStack(spacing: 0) {
            rowLabel("HOLE")
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Text(label)
                    .font(.pbNumber(13, weight: .bold))
                    .foregroundStyle(PBTheme.mute)
                    .frame(width: 44, height: 36)
            }
        }
    }

    private func valueRow(title: String, values: [String]) -> some View {
        HStack(spacing: 0) {
            rowLabel(title)
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                Text(value)
                    .font(.pbNumber(15, weight: .semibold))
                    .foregroundStyle(PBTheme.ivory)
                    .frame(width: 44, height: 40)
            }
        }
    }

    private func scoreRow(holes: [HoleGeometry], round: GolfRound, totals: [(String, Int)]) -> some View {
        HStack(spacing: 0) {
            rowLabel("SCORE")
            ForEach(holes) { hole in
                let strokes = round.scores.first(where: { $0.hole == hole.number })?.strokes
                ScoreMarkView(strokes: strokes, par: hole.par)
                    .frame(width: 44, height: 44)
            }
            ForEach(Array(totals.enumerated()), id: \.offset) { _, total in
                Text(total.1 == 0 ? "·" : "\(total.1)")
                    .font(.pbNumber(16, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                    .frame(width: 44, height: 44)
            }
        }
    }

    private func rowLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(PBTheme.mute)
            .frame(width: 52, alignment: .leading)
            .padding(.leading, 10)
    }

    private var legend: some View {
        Text("◎ Eagle or better    ○ Birdie    4 Par    □ Bogey    ▣ Double+")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(PBTheme.mute)
    }
}
