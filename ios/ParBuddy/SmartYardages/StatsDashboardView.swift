import Charts
import SwiftUI

struct StatsDashboardView: View {
    @ObservedObject var session: RoundSession
    @ObservedObject var bag = BagStore.shared

    private var summary: GolfStatsSummary {
        HandicapMath.summarize(rounds: session.history)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                handicapHeroCard
                keyStatsGrid
                if let strokesLost = summary.strokesLost {
                    strokesLostCard(strokesLost)
                }
                if summary.trends.count >= 2 {
                    scoringTrendCard
                    puttsTrendCard
                }
                bagShortcutsCard
            }
            .padding(16)
        }
        .background(PBTheme.canvas)
        .navigationTitle("Stats & Bag")
    }

    private var handicapHeroCard: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("WHS HANDICAP INDEX")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(PBTheme.sage)
                    Text("ESTIMATE")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(PBTheme.onPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(PBTheme.primaryFill, in: Capsule())
                }
                Text(summary.handicap.formattedIndex)
                    .font(.pbNumber(44, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                Text(summary.handicap.note)
                    .font(.caption)
                    .foregroundStyle(PBTheme.mute)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                statPill(label: "Rounds", value: "\(summary.roundsCount)")
                statPill(label: "Best", value: summary.bestScore.map(String.init) ?? "—")
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [PBTheme.secondaryFill, PBTheme.card],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(PBTheme.secondaryBorder.opacity(0.6), lineWidth: 1)
        )
    }

    private func statPill(label: String, value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            Text(value)
                .font(.pbNumber(18, weight: .heavy))
                .foregroundStyle(PBTheme.sage)
        }
    }

    private var keyStatsGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: cols, spacing: 10) {
            metricTile(
                title: "Scoring Avg",
                value: summary.scoringAverage.map { String(format: "%.1f", $0) } ?? "—",
                subtitle: summary.averageToPar.map { String(format: "%+.1f to par", $0) } ?? "No 9/18h rounds"
            )
            metricTile(
                title: "FIR %",
                value: summary.firPercent.map { String(format: "%.0f%%", $0) } ?? "—",
                subtitle: "Fairways in regulation"
            )
            metricTile(
                title: "GIR %",
                value: summary.girPercent.map { String(format: "%.0f%%", $0) } ?? "—",
                subtitle: "Greens in regulation"
            )
            metricTile(
                title: "Putts / Rd",
                value: summary.puttsPerRound.map { String(format: "%.1f", $0) } ?? "—",
                subtitle: "18-hole pace"
            )
            metricTile(
                title: "Scrambling",
                value: summary.scramblingPercent.map { String(format: "%.0f%%", $0) } ?? "—",
                subtitle: "Par or better after miss"
            )
            metricTile(
                title: "Tracked Shots",
                value: "\(bag.trackedShots.filter { $0.distanceYards != nil }.count)",
                subtitle: "\(bag.clubStats.filter(\.isLearned).count) learned clubs"
            )
        }
    }

    private func metricTile(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(PBTheme.sage)
            Text(value)
                .font(.pbNumber(26, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(PBTheme.mute)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }

    private struct StrokesLostRow: Identifiable {
        let id: String
        let value: Double
        let color: Color
    }

    private struct PuttTrendRow: Identifiable {
        let id: Date
        let putts: Int
    }

    private func strokesLostCard(_ breakdown: StrokesLostBreakdown) -> some View {
        let rows: [StrokesLostRow] = [
            StrokesLostRow(id: "Driving", value: breakdown.driving, color: PBTheme.sage),
            StrokesLostRow(id: "Approach", value: breakdown.approach, color: PBTheme.amber),
            StrokesLostRow(id: "Short Game", value: breakdown.shortGame, color: PBTheme.fairwayGreen),
            StrokesLostRow(id: "Putting", value: breakdown.putting, color: PBTheme.coral),
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("STROKES LOST VS SCRATCH")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(PBTheme.sage)
                    Text("Biggest opportunity: \(breakdown.biggestOpportunity)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PBTheme.ivory)
                }
                Spacer()
                Text(String(format: "%.1f / rd", breakdown.total))
                    .font(.pbNumber(15, weight: .heavy))
                    .foregroundStyle(PBTheme.amber)
            }

            Chart(rows) { item in
                BarMark(
                    x: .value("Strokes", item.value),
                    y: .value("Category", item.id)
                )
                .foregroundStyle(item.color)
                .cornerRadius(6)
                .annotation(position: .trailing) {
                    Text(String(format: "%.1f", item.value))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PBTheme.ivory)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks { _ in
                    AxisValueLabel().foregroundStyle(PBTheme.ivory)
                }
            }
            .frame(height: 150)

            Text("Estimated from your FIR%, GIR%, scrambling, and putts compared to scratch baseline tables.")
                .font(.caption2)
                .foregroundStyle(PBTheme.mute)
        }
        .padding(16)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }

    private var scoringTrendCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SCORING TREND")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(PBTheme.sage)

            Chart(summary.trends) { point in
                AreaMark(
                    x: .value("Date", point.date),
                    y: .value("Score", point.strokes)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [PBTheme.fairwayGreen.opacity(0.35), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Score", point.strokes)
                )
                .foregroundStyle(PBTheme.sage)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
                PointMark(
                    x: .value("Date", point.date),
                    y: .value("Score", point.strokes)
                )
                .foregroundStyle(PBTheme.ivory)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 160)
        }
        .padding(16)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }

    private var puttsTrendCard: some View {
        let puttPoints: [PuttTrendRow] = summary.trends.compactMap { pt in
            guard let p = pt.putts else { return nil }
            return PuttTrendRow(id: pt.date, putts: p)
        }
        return Group {
            if puttPoints.count >= 2 {
                VStack(alignment: .leading, spacing: 10) {
                    Text("PUTTS PER ROUND TREND")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(PBTheme.sage)

                    Chart(puttPoints) { item in
                        LineMark(
                            x: .value("Date", item.id),
                            y: .value("Putts", item.putts)
                        )
                        .foregroundStyle(PBTheme.amber)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        PointMark(
                            x: .value("Date", item.id),
                            y: .value("Putts", item.putts)
                        )
                        .foregroundStyle(PBTheme.amber)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 140)
                }
                .padding(16)
                .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
            }
        }
    }

    private var bagShortcutsCard: some View {
        VStack(spacing: 10) {
            NavigationLink {
                ClubDistancesView(unit: session.distanceUnit)
            } label: {
                shortcutRow(
                    icon: "chart.bar.xaxis",
                    title: "Club Distances & Gapping",
                    subtitle: "Averages, dispersion, and tracked shots"
                )
            }
            NavigationLink {
                MyBagView(unit: session.distanceUnit)
            } label: {
                shortcutRow(
                    icon: "bag.fill",
                    title: "My Bag Setup",
                    subtitle: "\(bag.inBagClubs.count) clubs · customize carries"
                )
            }
        }
    }

    private func shortcutRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(PBTheme.sage)
                .frame(width: 40, height: 40)
                .background(PBTheme.secondaryFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(PBTheme.mute)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(PBTheme.mute)
        }
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }
}
