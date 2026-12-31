import SwiftUI

struct ScorecardView: View {
    @ObservedObject var session: RoundSession
    var historicalRound: GolfRound? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var showRecap = false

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
                    let stats = ScoreMath.summary(for: round)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            summaryHeader(round: round, stats: stats)
                            let front = played.filter { $0.number <= 9 }
                            let back = played.filter { $0.number >= 10 }
                            if !front.isEmpty {
                                nineCard(
                                    title: back.isEmpty ? "Scorecard" : "Front 9",
                                    totalLabel: "OUT",
                                    holes: front,
                                    round: round
                                )
                            }
                            if !back.isEmpty {
                                nineCard(
                                    title: "Back 9",
                                    totalLabel: "IN",
                                    holes: back,
                                    round: round,
                                    showRoundTotal: true,
                                    played: played
                                )
                            }
                            if !round.clips.isEmpty {
                                PrimaryCTA(title: "Round Recap Reel (\(round.clips.count) clips)", icon: "film.stack") {
                                    showRecap = true
                                }
                            }
                            if let group = GroupRoundStore.shared.group(forRound: round.id) {
                                GroupScorecardSection(group: group)
                            }
                            legend
                        }
                        .padding(18)
                    }
                }
            }
            .navigationTitle("Scorecard")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showRecap) {
                if let round {
                    RoundRecapView(session: session, round: round)
                }
            }
        }
    }

    private func summaryHeader(round: GolfRound, stats: RoundSummaryStats) -> some View {
        let tee = round.course.tees.first(where: { $0.id == round.teeId })
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(round.course.name)
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    HStack(spacing: 8) {
                        if let tee {
                            TeeDot(tee: tee, size: 12)
                        }
                        Text("\(round.teeName) tees")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PBTheme.mute)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text(stats.strokes == 0 ? "—" : "\(stats.strokes)")
                        .font(.pbNumber(36, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    ToParBadge(text: GeoMath.formatToPar(stats.toPar))
                }
            }
            HStack(spacing: 8) {
                statCard("Score", stats.strokes == 0 ? "—" : "\(stats.strokes)")
                statCard("Putts", "\(stats.putts)")
                statCard("Fairways", stats.firPercent.map { "\($0)%" } ?? "—")
                statCard("Greens", stats.girPercent.map { "\($0)%" } ?? "—")
            }
        }
        .padding(16)
        .pbCard()
    }

    private func statCard(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(PBTheme.mute)
            Text(value)
                .font(.pbNumber(18, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(PBTheme.interactive, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func nineCard(
        title: String,
        totalLabel: String,
        holes: [HoleGeometry],
        round: GolfRound,
        showRoundTotal: Bool = false,
        played: [HoleGeometry] = []
    ) -> some View {
        let strokes = holes.compactMap { hole in round.scores.first(where: { $0.hole == hole.number })?.strokes }.reduce(0, +)
        let putts = holes.compactMap { hole in round.scores.first(where: { $0.hole == hole.number })?.putts }.reduce(0, +)
        let par = holes.map(\.par).reduce(0, +)
        let yards = holes.compactMap(\.yards).reduce(0, +)
        return VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            headerRow
            ForEach(holes) { hole in
                holeRow(hole: hole, round: round)
            }
            totalRow(label: totalLabel, par: par, yards: yards, strokes: strokes, putts: putts)
            if showRoundTotal {
                let totalStrokes = played.compactMap { hole in round.scores.first(where: { $0.hole == hole.number })?.strokes }.reduce(0, +)
                let totalPutts = played.compactMap { hole in round.scores.first(where: { $0.hole == hole.number })?.putts }.reduce(0, +)
                totalRow(
                    label: "TOT",
                    par: played.map(\.par).reduce(0, +),
                    yards: played.compactMap(\.yards).reduce(0, +),
                    strokes: totalStrokes,
                    putts: totalPutts
                )
            }
        }
        .padding(16)
        .pbCard()
    }

    private var headerRow: some View {
        HStack {
            columnLabel("Hole", width: 44, alignment: .leading)
            columnLabel("Par", width: 44)
            columnLabel("Yds", width: 52)
            Spacer()
            columnLabel("Score", width: 56)
            columnLabel("Putts", width: 48)
        }
    }

    private func holeRow(hole: HoleGeometry, round: GolfRound) -> some View {
        let score = round.scores.first(where: { $0.hole == hole.number })
        let yards = GeoMath.displayHoleYards(hole.yards, unit: round.resolvedSettings.distanceUnit)
        return HStack {
            Text("\(hole.number)")
                .font(.pbNumber(18, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 44, alignment: .leading)
            Text("\(hole.par)")
                .font(.pbNumber(18, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 44)
            Text(yards.map(String.init) ?? "—")
                .font(.pbNumber(16, weight: .semibold))
                .foregroundStyle(PBTheme.mute)
                .frame(width: 52)
            Spacer()
            ScoreMarkView(strokes: score?.strokes, par: hole.par)
                .frame(width: 56)
            Text(score?.putts.map(String.init) ?? "·")
                .font(.pbNumber(18, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 48)
        }
        .frame(minHeight: 44)
    }

    private func totalRow(label: String, par: Int, yards: Int, strokes: Int, putts: Int) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(PBTheme.emerald)
                .frame(width: 44, alignment: .leading)
            Text("\(par)")
                .font(.pbNumber(16, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 44)
            Text(yards == 0 ? "—" : "\(yards)")
                .font(.pbNumber(15, weight: .bold))
                .foregroundStyle(PBTheme.mute)
                .frame(width: 52)
            Spacer()
            Text(strokes == 0 ? "·" : "\(strokes)")
                .font(.pbNumber(18, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 56)
            Text(putts == 0 ? "·" : "\(putts)")
                .font(.pbNumber(16, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 48)
        }
        .padding(.top, 6)
        .frame(minHeight: 40)
    }

    private func columnLabel(_ title: String, width: CGFloat, alignment: Alignment = .center) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(PBTheme.mute)
            .frame(width: width, alignment: alignment)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SCORE MARKS")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            HStack(spacing: 12) {
                legendItem("circle.circle", "Eagle+", PBTheme.amber)
                legendItem("circle", "Birdie", PBTheme.emerald)
                legendItem("square", "Bogey", PBTheme.coral)
                legendItem("square.inset.filled", "Double+", PBTheme.coral)
            }
            Text("Plain numbers are pars.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PBTheme.mute)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pbCard()
    }

    private func legendItem(_ icon: String, _ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(title)
                .foregroundStyle(PBTheme.mute)
        }
        .font(.system(size: 12, weight: .semibold))
    }
}
