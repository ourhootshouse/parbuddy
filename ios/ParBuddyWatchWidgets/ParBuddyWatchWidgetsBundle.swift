import SwiftUI
import WidgetKit

@main
struct ParBuddyWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ParBuddyWatchComplication()
    }
}

struct WatchComplicationEntry: TimelineEntry {
    let date: Date
    let snapshot: ParBuddyWidgetSnapshot
}

struct WatchComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchComplicationEntry {
        WatchComplicationEntry(
            date: Date(),
            snapshot: ParBuddyWidgetSnapshot(
                activeRound: ActiveRoundWidgetSnapshot(
                    roundId: "preview",
                    courseName: "Overpeck",
                    hole: 7,
                    par: 4,
                    frontYardage: 141,
                    centerYardage: 152,
                    backYardage: 168,
                    unitAbbreviation: "yd",
                    toPar: 0,
                    holesPlayed: 6,
                    totalHoles: 18
                ),
                handicapEstimate: 11.4,
                roundsCount: 5
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchComplicationEntry) -> Void) {
        let snap = SharedSnapshotStore.load() ?? placeholder(in: context).snapshot
        completion(WatchComplicationEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchComplicationEntry>) -> Void) {
        let snap = SharedSnapshotStore.load() ?? ParBuddyWidgetSnapshot()
        let entry = WatchComplicationEntry(date: Date(), snapshot: snap)
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ParBuddyWatchComplication: Widget {
    let kind = "ParBuddyWatchComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchComplicationProvider()) { entry in
            WatchComplicationView(snapshot: entry.snapshot)
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("ParBuddy")
        .description("Live hole yardage, score to par, or handicap on your watch face.")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryCorner,
            .accessoryInline,
        ])
    }
}

private struct WatchComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: ParBuddyWidgetSnapshot

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if let active = snapshot.activeRound {
                    VStack(spacing: 0) {
                        Text("H\(active.hole)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                        Text(active.centerYardage.map { "\($0)" } ?? active.toParText)
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                    }
                } else {
                    VStack(spacing: 0) {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(snapshot.handicapEstimate != nil ? snapshot.handicapText : "Golf")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                    }
                }
            }
        case .accessoryCorner:
            if let active = snapshot.activeRound {
                Text(active.centerYardage.map { "\($0)\(active.unitAbbreviation)" } ?? active.toParText)
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .widgetLabel {
                        Text("H\(active.hole) · \(active.toParText)")
                    }
            } else {
                Image(systemName: "flag.fill")
                    .font(.system(size: 18, weight: .bold))
                    .widgetLabel {
                        Text("ParBuddy")
                    }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                if let active = snapshot.activeRound {
                    Text("Hole \(active.hole) · Par \(active.par)")
                        .font(.system(size: 12, weight: .heavy))
                    Text("\(active.centerYardage.map { "\($0) \(active.unitAbbreviation)" } ?? "—") · \(active.toParText)")
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                    Text("Thru \(active.holesPlayed)")
                        .font(.system(size: 10, weight: .medium))
                } else {
                    Text("ParBuddy Golf")
                        .font(.system(size: 12, weight: .heavy))
                    if let last = snapshot.lastRound {
                        Text("Last: \(last.strokes) (\(last.toParText))")
                            .font(.system(size: 12, weight: .semibold))
                    } else {
                        Text("Tap to open")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
            }
        default:
            if let active = snapshot.activeRound {
                Text("H\(active.hole) · \(active.centerYardage.map { "\($0)\(active.unitAbbreviation)" } ?? active.toParText) · \(active.toParText)")
            } else {
                Text("ParBuddy Golf")
            }
        }
    }
}
