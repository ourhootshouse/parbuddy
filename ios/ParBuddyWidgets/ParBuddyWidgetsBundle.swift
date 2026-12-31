import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ParBuddyWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ParBuddySummaryWidget()
        ParBuddyLiveActivity()
    }
}

// MARK: - Live Activity & Dynamic Island

struct ParBuddyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ParBuddyRoundAttributes.self) { context in
            LockScreenRoundBanner(
                courseName: context.attributes.courseName,
                state: context.state
            )
            .activityBackgroundTint(PBWidgetTheme.canvas)
            .activitySystemActionForegroundColor(PBWidgetTheme.sage)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HOLE \(context.state.hole)")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(PBWidgetTheme.sage)
                        Text("Par \(context.state.par)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PBWidgetTheme.mute)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(context.state.centerText)
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(PBWidgetTheme.ivory)
                        Text(context.state.unitAbbreviation)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PBWidgetTheme.mute)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        if let front = context.state.frontYardage, let back = context.state.backYardage {
                            Text("F \(front) · B \(back) \(context.state.unitAbbreviation)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(PBWidgetTheme.mute)
                        } else {
                            Text(context.attributes.courseName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(PBWidgetTheme.mute)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("\(context.state.toParText) · Thru \(context.state.holesPlayed)")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .foregroundStyle(PBWidgetTheme.sage)
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.sage)
                    Text("H\(context.state.hole)")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PBWidgetTheme.ivory)
                }
            } compactTrailing: {
                if let center = context.state.centerYardage {
                    Text("\(center)\(context.state.unitAbbreviation)")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PBWidgetTheme.amber)
                } else {
                    Text(context.state.toParText)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(PBWidgetTheme.sage)
                }
            } minimal: {
                Text(context.state.centerYardage.map { "\($0)" } ?? "H\(context.state.hole)")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(PBWidgetTheme.sage)
            }
            .keylineTint(PBWidgetTheme.fairway)
        }
    }
}

private struct LockScreenRoundBanner: View {
    let courseName: String
    let state: ParBuddyRoundAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.sage)
                    Text(courseName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PBWidgetTheme.mute)
                        .lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Hole \(state.hole)")
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundStyle(PBWidgetTheme.ivory)
                    Text("Par \(state.par)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.sage)
                }
                HStack(spacing: 8) {
                    Text(state.toParText)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(PBWidgetTheme.ivory)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(PBWidgetTheme.fairway, in: Capsule())
                    Text("Thru \(state.holesPlayed)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PBWidgetTheme.mute)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(state.centerText)
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PBWidgetTheme.ivory)
                    Text(state.unitAbbreviation)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.mute)
                }
                if let front = state.frontYardage, let back = state.backYardage {
                    Text("F \(front) · B \(back)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PBWidgetTheme.sage)
                } else {
                    Text("CENTER")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PBWidgetTheme.mute)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

// MARK: - Home & Lock Screen Summary Widget

struct ParBuddySummaryEntry: TimelineEntry {
    let date: Date
    let snapshot: ParBuddyWidgetSnapshot
}

struct ParBuddySummaryProvider: TimelineProvider {
    func placeholder(in context: Context) -> ParBuddySummaryEntry {
        ParBuddySummaryEntry(
            date: Date(),
            snapshot: ParBuddyWidgetSnapshot(
                lastRound: LastRoundWidgetSnapshot(
                    courseName: "Overpeck Golf Course",
                    playedAt: Date(),
                    strokes: 82,
                    par: 72,
                    toPar: 10,
                    holesPlayed: 18,
                    putts: 33
                ),
                handicapEstimate: 11.4,
                roundsCount: 6
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ParBuddySummaryEntry) -> Void) {
        let snap = SharedSnapshotStore.load() ?? placeholder(in: context).snapshot
        completion(ParBuddySummaryEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ParBuddySummaryEntry>) -> Void) {
        let snap = SharedSnapshotStore.load() ?? ParBuddyWidgetSnapshot()
        let entry = ParBuddySummaryEntry(date: Date(), snapshot: snap)
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ParBuddySummaryWidget: Widget {
    let kind = "ParBuddySummaryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ParBuddySummaryProvider()) { entry in
            ParBuddySummaryWidgetView(snapshot: entry.snapshot)
                .containerBackground(PBWidgetTheme.canvas, for: .widget)
        }
        .configurationDisplayName("ParBuddy Golf")
        .description("Last round score, estimated handicap, and live hole status.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

private struct ParBuddySummaryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: ParBuddyWidgetSnapshot

    var body: some View {
        switch family {
        case .accessoryCircular:
            accessoryCircularView
        case .accessoryRectangular:
            accessoryRectangularView
        case .accessoryInline:
            accessoryInlineView
        case .systemMedium:
            mediumView
        default:
            smallView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "flag.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(PBWidgetTheme.sage)
                Text("PARBUDDY")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(PBWidgetTheme.sage)
                Spacer()
            }

            if let active = snapshot.activeRound {
                Text("Hole \(active.hole) · Par \(active.par)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PBWidgetTheme.ivory)
                Text(active.centerYardage.map { "\($0) \(active.unitAbbreviation)" } ?? "Live")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(PBWidgetTheme.amber)
                Spacer(minLength: 0)
                Text("\(active.toParText) · Thru \(active.holesPlayed)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PBWidgetTheme.mute)
            } else if let last = snapshot.lastRound {
                Text("LAST ROUND")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(PBWidgetTheme.mute)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(last.strokes)")
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PBWidgetTheme.ivory)
                    Text("(\(last.toParText))")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(PBWidgetTheme.sage)
                }
                Text(last.courseName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PBWidgetTheme.mute)
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack {
                    Text("HCP")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PBWidgetTheme.mute)
                    Text(snapshot.handicapText)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(PBWidgetTheme.sage)
                }
            } else {
                Spacer(minLength: 0)
                Text("Ready to play")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(PBWidgetTheme.ivory)
                Text("Start a round to track yardages & handicap.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PBWidgetTheme.mute)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var mediumView: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.sage)
                    Text(snapshot.activeRound != nil ? "LIVE ROUND" : "LAST ROUND")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PBWidgetTheme.sage)
                }
                if let active = snapshot.activeRound {
                    Text(active.courseName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.ivory)
                        .lineLimit(1)
                    Text("Hole \(active.hole) · Par \(active.par) · \(active.toParText)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PBWidgetTheme.mute)
                    Spacer(minLength: 0)
                    Text("Thru \(active.holesPlayed) of \(active.totalHoles)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.sage)
                } else if let last = snapshot.lastRound {
                    Text(last.courseName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.ivory)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(last.strokes)")
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(PBWidgetTheme.ivory)
                        Text(last.toParText)
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                            .foregroundStyle(PBWidgetTheme.sage)
                    }
                    Spacer(minLength: 0)
                    Text("\(last.holesPlayed) holes · \(last.playedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PBWidgetTheme.mute)
                } else {
                    Text("No rounds yet")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.ivory)
                    Text("Play your first round to build your handicap.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PBWidgetTheme.mute)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .center, spacing: 4) {
                if let active = snapshot.activeRound, let center = active.centerYardage {
                    Text("CENTER")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PBWidgetTheme.mute)
                    Text("\(center)")
                        .font(.system(size: 32, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PBWidgetTheme.amber)
                    Text(active.unitAbbreviation)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PBWidgetTheme.mute)
                } else {
                    Text("HANDICAP")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PBWidgetTheme.mute)
                    Text(snapshot.handicapText)
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PBWidgetTheme.sage)
                    Text("\(snapshot.roundsCount) \(snapshot.roundsCount == 1 ? "round" : "rounds")")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PBWidgetTheme.mute)
                }
            }
            .frame(width: 102)
            .padding(.vertical, 10)
            .background(PBWidgetTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var accessoryCircularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let active = snapshot.activeRound {
                VStack(spacing: 0) {
                    Text("H\(active.hole)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                    Text(active.centerYardage.map { "\($0)" } ?? active.toParText)
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                }
            } else {
                VStack(spacing: 0) {
                    Text("HCP")
                        .font(.system(size: 9, weight: .bold))
                    Text(snapshot.handicapText)
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                }
            }
        }
    }

    private var accessoryRectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let active = snapshot.activeRound {
                Text("Hole \(active.hole) · Par \(active.par)")
                    .font(.system(size: 12, weight: .heavy))
                Text("\(active.centerYardage.map { "\($0) \(active.unitAbbreviation)" } ?? "—") · \(active.toParText) (Thru \(active.holesPlayed))")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            } else if let last = snapshot.lastRound {
                Text("Last: \(last.strokes) (\(last.toParText))")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                Text("HCP \(snapshot.handicapText) · \(last.courseName)")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            } else {
                Text("ParBuddy Golf")
                    .font(.system(size: 13, weight: .heavy))
                Text("HCP \(snapshot.handicapText)")
                    .font(.system(size: 12, weight: .medium))
            }
        }
    }

    private var accessoryInlineView: some View {
        if let active = snapshot.activeRound {
            Text("H\(active.hole) · \(active.centerYardage.map { "\($0)\(active.unitAbbreviation)" } ?? active.toParText) · \(active.toParText)")
        } else if let last = snapshot.lastRound {
            Text("Last \(last.strokes) (\(last.toParText)) · HCP \(snapshot.handicapText)")
        } else {
            Text("ParBuddy · HCP \(snapshot.handicapText)")
        }
    }
}
