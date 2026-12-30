import SwiftUI

struct ScorecardView: View {
    @ObservedObject var session: RoundSession
    var historicalRound: GolfRound? = nil
    @Environment(\.dismiss) private var dismiss

    init(session: RoundSession, round: GolfRound? = nil) {
        self.session = session
        self.historicalRound = round
    }

    private var round: GolfRound? { historicalRound ?? session.round }

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                if let round {
                    let played = round.course.holes.filter { round.playedHoles.contains($0.number) }
                    let toPar = GeoMath.formatToPar(ScoreMath.toPar(scores: round.scores, holes: played))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(round.course.name)
                                        .font(.system(size: 22, weight: .heavy))
                                    Text("\(round.teeName) tees")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(PBTheme.mute)
                                }
                                Spacer()
                                ToParBadge(text: toPar)
                            }
                            .foregroundStyle(PBTheme.ivory)

                            let front = played.filter { $0.number <= 9 }
                            let back = played.filter { $0.number >= 10 }
                            if !front.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    nineTable(
                                        title: back.isEmpty ? "CARD" : "OUT",
                                        holes: front,
                                        round: round,
                                        totals: [("OUT", front.compactMap { hole in round.scores.first(where: { $0.hole == hole.number })?.strokes }.reduce(0, +))],
                                        parTotals: [front.map(\.par).reduce(0, +)]
                                    )
                                }
                            }

                            if !back.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    nineTable(
                                        title: "IN",
                                        holes: back,
                                        round: round,
                                        totals: [
                                            ("IN", back.compactMap { hole in round.scores.first(where: { $0.hole == hole.number })?.strokes }.reduce(0, +)),
                                            ("TOT", played.compactMap { hole in round.scores.first(where: { $0.hole == hole.number })?.strokes }.reduce(0, +)),
                                        ],
                                        parTotals: [
                                            back.map(\.par).reduce(0, +),
                                            played.map(\.par).reduce(0, +),
                                        ]
                                    )
                                }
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
            .pbCard()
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
        HStack(spacing: 10) {
            legendItem("circle.circle", "Eagle+", PBTheme.amber)
            legendItem("circle", "Birdie", PBTheme.emerald)
            legendItem("square", "Bogey", PBTheme.coral)
            legendItem("square.inset.filled", "Double+", PBTheme.coral)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(PBTheme.mute)
    }

    private func legendItem(_ icon: String, _ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(title)
        }
    }
}
