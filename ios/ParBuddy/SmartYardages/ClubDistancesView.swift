import Charts
import SwiftUI

struct ClubDistancesView: View {
    @ObservedObject var bag = BagStore.shared
    var unit: DistanceUnit = .yards

    private var activeStats: [ClubDistanceStat] {
        bag.clubStats.filter { $0.club.isInBag }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                gappingChartCard
                clubTableCard
                recentShotsCard
            }
            .padding(16)
        }
        .background(PBTheme.canvas)
        .navigationTitle("Club Distances")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink("My Bag") {
                    MyBagView(unit: unit)
                }
                .foregroundStyle(PBTheme.sage)
            }
        }
    }

    private var gappingChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("BAG GAPPING")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(PBTheme.sage)
                    Text("Carry & Dispersion")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                }
                Spacer()
                Text("\(bag.trackedShots.filter { $0.distanceYards != nil }.count) tracked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PBTheme.mute)
            }

            Chart(activeStats) { stat in
                if let minY = stat.minYards, let maxY = stat.maxYards, maxY > minY {
                    BarMark(
                        xStart: .value("Min", minY),
                        xEnd: .value("Max", maxY),
                        y: .value("Club", stat.club.shortName)
                    )
                    .foregroundStyle(PBTheme.sage.opacity(0.28))
                    .cornerRadius(4)
                }
                PointMark(
                    x: .value("Carry", stat.effectiveCarryYards),
                    y: .value("Club", stat.club.shortName)
                )
                .foregroundStyle(stat.isLearned ? PBTheme.amber : PBTheme.fairwayGreen)
                .symbolSize(64)
            }
            .chartXAxisLabel("Yards")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(PBTheme.hairline)
                    AxisValueLabel().foregroundStyle(PBTheme.mute)
                }
            }
            .chartYAxis {
                AxisMarks { _ in
                    AxisValueLabel().foregroundStyle(PBTheme.ivory)
                }
            }
            .frame(height: CGFloat(max(180, activeStats.count * 26)))

            HStack(spacing: 14) {
                legendDot(color: PBTheme.amber, label: "Learned (3+ shots)")
                legendDot(color: PBTheme.fairwayGreen, label: "Bag baseline")
                legendDot(color: PBTheme.sage.opacity(0.35), label: "Min–max range")
            }
            .font(.caption2)
            .foregroundStyle(PBTheme.mute)
        }
        .padding(16)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
        }
    }

    private var clubTableCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PER-CLUB AVERAGES")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(PBTheme.sage)

            ForEach(Array(activeStats.enumerated()), id: \.element.id) { idx, stat in
                let gap = idx + 1 < activeStats.count
                    ? stat.effectiveCarryYards - activeStats[idx + 1].effectiveCarryYards
                    : nil
                HStack(spacing: 10) {
                    Text(stat.club.shortName)
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(PBTheme.onPrimary)
                        .frame(width: 38, height: 32)
                        .background(stat.isLearned ? PBTheme.primaryFill : PBTheme.interactive, in: RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(stat.club.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PBTheme.ivory)
                        if stat.sampleCount > 0, let minY = stat.minYards, let maxY = stat.maxYards {
                            let sd = stat.dispersionYards.map { String(format: "±%.0f", $0) } ?? ""
                            Text("\(stat.sampleCount) shots · \(minY)–\(maxY) yd \(sd)")
                                .font(.caption)
                                .foregroundStyle(PBTheme.mute)
                        } else {
                            Text("Default carry · track shots on course")
                                .font(.caption)
                                .foregroundStyle(PBTheme.mute)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(stat.displayCarry(unit: unit)) \(unit.abbreviation)")
                            .font(.pbNumber(17, weight: .heavy))
                            .foregroundStyle(PBTheme.ivory)
                        if let gap, gap > 0 {
                            Text("Δ \(gap) yd")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(gap > 18 ? PBTheme.amber : PBTheme.mute)
                        }
                    }
                }
                if idx < activeStats.count - 1 {
                    Divider().overlay(PBTheme.hairline)
                }
            }
        }
        .padding(16)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }

    private var recentShotsCard: some View {
        let completed = bag.trackedShots.filter { $0.distanceYards != nil }.prefix(20)
        return VStack(alignment: .leading, spacing: 10) {
            Text("RECENT TRACKED SHOTS")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(PBTheme.sage)

            if completed.isEmpty {
                Text("Tap Shot during a round to mark a club and measure your real GPS carry to your ball.")
                    .font(.footnote)
                    .foregroundStyle(PBTheme.mute)
            } else {
                ForEach(Array(completed)) { shot in
                    HStack {
                        Text(shot.clubShortName)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(PBTheme.sage)
                            .frame(width: 36, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(shot.clubName) · Hole \(shot.hole)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PBTheme.ivory)
                            Text(shot.timestamp, style: .date)
                                .font(.caption2)
                                .foregroundStyle(PBTheme.mute)
                        }
                        Spacer()
                        Text("\(shot.distanceYards ?? 0) yd")
                            .font(.pbNumber(16, weight: .heavy))
                            .foregroundStyle(PBTheme.amber)
                        Button {
                            bag.deleteShot(id: shot.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(PBTheme.mute)
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, 6)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(16)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }
}
