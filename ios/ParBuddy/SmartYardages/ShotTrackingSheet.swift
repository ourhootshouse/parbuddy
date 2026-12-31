import SwiftUI

struct ShotTrackingSheet: View {
    @ObservedObject var session: RoundSession
    @ObservedObject var bag = BagStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let active = session.activeTrackedShot {
                        activeShotCard(active)
                    }

                    if let rec = session.recommendedClub {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("RECOMMENDED FOR THIS SHOT")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(PBTheme.sage)
                            Button {
                                PBHaptics.confirm()
                                session.markShot(club: rec.primary.club)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Mark \(rec.primary.club.name)")
                                            .font(.system(size: 17, weight: .heavy))
                                            .foregroundStyle(PBTheme.onPrimary)
                                        Text("Plays \(rec.targetYards) yd · Avg \(rec.primary.effectiveCarryYards) yd")
                                            .font(.caption)
                                            .foregroundStyle(PBTheme.onPrimary.opacity(0.85))
                                    }
                                    Spacer()
                                    Image(systemName: "location.circle.fill")
                                        .font(.system(size: 24))
                                        .foregroundStyle(PBTheme.onPrimary)
                                }
                                .padding(16)
                                .background(PBTheme.primaryFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("MARK SHOT + CLUB")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(PBTheme.sage)

                        let cols = [GridItem(.adaptive(minimum: 92), spacing: 10)]
                        LazyVGrid(columns: cols, spacing: 10) {
                            ForEach(bag.clubStats.filter { $0.club.isInBag }) { stat in
                                Button {
                                    PBHaptics.confirm()
                                    session.markShot(club: stat.club)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(stat.club.shortName)
                                            .font(.system(size: 18, weight: .heavy))
                                            .foregroundStyle(PBTheme.ivory)
                                        Text("\(stat.displayCarry(unit: session.distanceUnit)) \(session.distanceUnit.abbreviation)")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(PBTheme.sage)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(PBTheme.hairline, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(PBTheme.canvas)
            .navigationTitle("Track Shot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func activeShotCard(_ shot: TrackedShot) -> some View {
        let liveYards = session.liveTrackedShotDistance ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ACTIVE SHOT · HOLE \(shot.hole)")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(PBTheme.amber)
                    Text("\(shot.clubName) · \(liveYards) \(session.distanceUnit.abbreviation)")
                        .font(.pbNumber(24, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Button {
                    PBHaptics.confirm()
                    session.completeTrackedShot()
                    dismiss()
                } label: {
                    Text("Mark Ball Here")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PBTheme.onPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(PBTheme.primaryFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    session.cancelTrackedShot()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PBTheme.coral)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(PBTheme.interactive, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(PBTheme.amber.opacity(0.4), lineWidth: 1)
        )
    }
}
