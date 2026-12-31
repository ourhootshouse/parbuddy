import Foundation
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    #if canImport(ActivityKit)
    private var currentActivity: Activity<ParBuddyRoundAttributes>?
    #endif
    private var lastLiveUpdate: Date = .distantPast
    private var lastSnapshotUpdate: Date = .distantPast

    func sync(round: GolfRound?, yardage: YardageFix, history: [GolfRound], force: Bool = false) {
        syncWidgetSnapshot(round: round, yardage: yardage, history: history, force: force)
        #if canImport(ActivityKit)
        syncLiveActivity(round: round, yardage: yardage, force: force)
        #endif
    }

    func endLiveActivity() {
        #if canImport(ActivityKit)
        let activities = Activity<ParBuddyRoundAttributes>.activities
        currentActivity = nil
        for activity in activities {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        #endif
    }

    private func syncWidgetSnapshot(round: GolfRound?, yardage: YardageFix, history: [GolfRound], force: Bool) {
        let now = Date()
        if !force && now.timeIntervalSince(lastSnapshotUpdate) < 8.0 {
            return
        }
        lastSnapshotUpdate = now

        let activeSnapshot: ActiveRoundWidgetSnapshot? = round.map { r in
            let holeGeom = r.course.holes.first(where: { $0.number == r.currentHole }) ?? r.course.holes.first
            let stats = ScoreMath.summary(for: r)
            return ActiveRoundWidgetSnapshot(
                roundId: r.id.uuidString,
                courseName: r.course.name,
                hole: r.currentHole,
                par: holeGeom?.par ?? 4,
                frontYardage: yardage.front,
                centerYardage: yardage.center,
                backYardage: yardage.back,
                unitAbbreviation: r.resolvedSettings.distanceUnit.abbreviation,
                toPar: stats.toPar,
                holesPlayed: stats.holesPlayed,
                totalHoles: r.playedHoles.count,
                updatedAt: now
            )
        }

        let lastCompleted: LastRoundWidgetSnapshot? = history.first.map { r in
            let stats = ScoreMath.summary(for: r)
            let playedSet = Set(r.playedHoles)
            let parTotal = r.course.holes.filter { playedSet.contains($0.number) }.reduce(0) { $0 + $1.par }
            return LastRoundWidgetSnapshot(
                courseName: r.course.name,
                playedAt: r.endedAt ?? r.startedAt,
                strokes: stats.strokes,
                par: parTotal,
                toPar: stats.toPar,
                holesPlayed: stats.holesPlayed,
                putts: stats.putts > 0 ? stats.putts : nil
            )
        }

        let handicapInputs: [HandicapRoundInput] = history.map { r in
            let stats = ScoreMath.summary(for: r)
            let playedSet = Set(r.playedHoles)
            let parTotal = r.course.holes.filter { playedSet.contains($0.number) }.reduce(0) { $0 + $1.par }
            let tee = r.course.tees.first(where: { $0.id == r.teeId })
            return HandicapRoundInput(
                strokes: stats.strokes,
                par: parTotal,
                rating: tee?.rating,
                slope: tee?.slope,
                holesPlayed: stats.holesPlayed
            )
        }

        let snapshot = ParBuddyWidgetSnapshot(
            activeRound: activeSnapshot,
            lastRound: lastCompleted,
            handicapEstimate: HandicapEstimator.estimate(from: handicapInputs),
            roundsCount: history.count,
            updatedAt: now
        )
        SharedSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    #if canImport(ActivityKit)
    private func syncLiveActivity(round: GolfRound?, yardage: YardageFix, force: Bool) {
        guard let round else {
            endLiveActivity()
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let now = Date()
        let holeGeom = round.course.holes.first(where: { $0.number == round.currentHole }) ?? round.course.holes.first
        let stats = ScoreMath.summary(for: round)
        let state = ParBuddyRoundAttributes.ContentState(
            hole: round.currentHole,
            par: holeGeom?.par ?? 4,
            frontYardage: yardage.front,
            centerYardage: yardage.center,
            backYardage: yardage.back,
            unitAbbreviation: round.resolvedSettings.distanceUnit.abbreviation,
            toPar: stats.toPar,
            holesPlayed: stats.holesPlayed,
            totalHoles: round.playedHoles.count,
            updatedAt: now
        )

        if let existing = currentActivity ?? Activity<ParBuddyRoundAttributes>.activities.first(where: { $0.attributes.roundId == round.id.uuidString }) {
            currentActivity = existing
            if !force && now.timeIntervalSince(lastLiveUpdate) < 3.0 {
                return
            }
            lastLiveUpdate = now
            Task {
                await existing.update(ActivityContent(state: state, staleDate: now.addingTimeInterval(600)))
            }
            return
        }

        // End any stale activities from previous rounds
        for stale in Activity<ParBuddyRoundAttributes>.activities where stale.attributes.roundId != round.id.uuidString {
            Task { await stale.end(nil, dismissalPolicy: .immediate) }
        }

        let attributes = ParBuddyRoundAttributes(
            roundId: round.id.uuidString,
            courseName: round.course.name
        )
        lastLiveUpdate = now
        do {
            currentActivity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: now.addingTimeInterval(600)),
                pushType: nil
            )
        } catch {
            // Live Activities may be unavailable on simulator or if user disabled them.
        }
    }
    #endif
}
