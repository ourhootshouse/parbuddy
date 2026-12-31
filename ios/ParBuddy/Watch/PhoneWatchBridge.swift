import Foundation
import WatchConnectivity

@MainActor
final class PhoneWatchBridge: NSObject, ObservableObject {
    static let shared = PhoneWatchBridge()

    @Published private(set) var isPaired = false
    @Published private(set) var isWatchAppInstalled = false
    @Published private(set) var isReachable = false

    var onSaveScore: ((String, Int, Int, Int?) -> Void)?
    var onChangeHole: ((String, Int) -> Void)?
    var onRequestSync: (() -> Void)?

    private var lastPushDate: Date = .distantPast

    override init() {
        super.init()
        activate()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func pushRound(_ round: GolfRound?, yardage: YardageFix, force: Bool = false) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired else { return }

        let now = Date()
        if !force && now.timeIntervalSince(lastPushDate) < 3.0 {
            return
        }
        lastPushDate = now

        guard let round else {
            let cleared = WatchSyncCodec.encodeRoundCleared()
            try? session.updateApplicationContext(cleared)
            if session.isReachable {
                session.sendMessage(cleared, replyHandler: nil, errorHandler: nil)
            }
            return
        }

        let stats = ScoreMath.summary(for: round)
        let state = WatchRoundState(
            roundId: round.id.uuidString,
            courseId: round.course.id,
            courseName: round.course.name,
            currentHole: round.currentHole,
            totalHoles: round.playedHoles.count,
            unit: round.resolvedSettings.distanceUnit.rawValue,
            phoneFront: yardage.front,
            phoneCenter: yardage.center,
            phoneBack: yardage.back,
            phoneGpsTimestamp: yardage.center != nil ? now : nil,
            holes: round.course.holes.map { h in
                WatchHoleData(
                    number: h.number,
                    par: h.par,
                    yards: h.yards,
                    teeLat: h.tee.lat,
                    teeLon: h.tee.lon,
                    frontLat: h.green.front.lat,
                    frontLon: h.green.front.lon,
                    centerLat: h.green.center.lat,
                    centerLon: h.green.center.lon,
                    backLat: h.green.back.lat,
                    backLon: h.green.back.lon
                )
            },
            scores: round.scores.map { WatchHoleScore(hole: $0.hole, strokes: $0.strokes, putts: $0.putts) },
            toPar: stats.toPar,
            holesPlayed: stats.holesPlayed,
            updatedAt: now
        )

        guard let dict = try? WatchSyncCodec.encodeState(state) else { return }
        try? session.updateApplicationContext(dict)
        if session.isReachable {
            session.sendMessage(dict, replyHandler: nil, errorHandler: nil)
        }
    }

    private func handleIncoming(_ dict: [String: Any]) {
        guard let command = try? WatchSyncCodec.decodeCommand(from: dict) else { return }
        switch command {
        case let .saveScore(roundId, hole, strokes, putts):
            onSaveScore?(roundId, hole, strokes, putts)
        case let .changeHole(roundId, hole):
            onChangeHole?(roundId, hole)
        case .requestSync:
            onRequestSync?()
        }
    }

    private func refreshFlags(_ session: WCSession) {
        isPaired = session.isPaired
        isWatchAppInstalled = session.isWatchAppInstalled
        isReachable = session.isReachable
    }
}

extension PhoneWatchBridge: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor in
            self.refreshFlags(session)
            if activationState == .activated {
                self.onRequestSync?()
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.refreshFlags(session)
            if session.isReachable {
                self.onRequestSync?()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.handleIncoming(message)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in
            self.handleIncoming(userInfo)
        }
    }
}
