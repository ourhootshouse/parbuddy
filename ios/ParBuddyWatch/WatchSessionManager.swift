import CoreLocation
import Foundation
import WatchConnectivity
import WatchKit
import WidgetKit

@MainActor
final class WatchSessionManager: NSObject, ObservableObject {
    @Published var roundState: WatchRoundState?
    @Published var frontYardage: Int?
    @Published var centerYardage: Int?
    @Published var backYardage: Int?
    @Published var gpsSource: String = "Waiting for GPS"
    @Published var isReachable = false

    private let locationManager = CLLocationManager()
    private var lastWatchLocation: CLLocation?
    private var lastAutoAdvancedFromHole: Int?
    private let cachedStateKey = "parbuddy.watch.lastRoundState.v1"

    override init() {
        super.init()
        loadCachedState()
        configureLocation()
        activateConnectivity()
        recomputeYardages()
    }

    private func configureLocation() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 3
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
    }

    private func activateConnectivity() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func requestSync() {
        send(.requestSync, guaranteed: false)
    }

    func stepHole(_ delta: Int) {
        guard var state = roundState, !state.holes.isEmpty else { return }
        let sorted = state.holes.map(\.number).sorted()
        guard let idx = sorted.firstIndex(of: state.currentHole) else { return }
        let nextIdx = max(0, min(sorted.count - 1, idx + delta))
        let target = sorted[nextIdx]
        guard target != state.currentHole else { return }
        setHole(target)
    }

    func setHole(_ holeNumber: Int) {
        guard var state = roundState else { return }
        state.currentHole = holeNumber
        state.updatedAt = Date()
        roundState = state
        persistCachedState(state)
        recomputeYardages()
        WKInterfaceDevice.current().play(.click)
        send(.changeHole(roundId: state.roundId, hole: holeNumber), guaranteed: true)
    }

    func saveScore(hole: Int, strokes: Int, putts: Int?, advanceAfter: Bool) {
        guard var state = roundState else { return }
        if let idx = state.scores.firstIndex(where: { $0.hole == hole }) {
            state.scores[idx].strokes = strokes
            state.scores[idx].putts = putts
        } else {
            state.scores.append(WatchHoleScore(hole: hole, strokes: strokes, putts: putts))
        }
        recomputeTotals(&state)
        state.updatedAt = Date()
        roundState = state
        persistCachedState(state)
        WKInterfaceDevice.current().play(.success)
        send(.saveScore(roundId: state.roundId, hole: hole, strokes: strokes, putts: putts), guaranteed: true)

        if advanceAfter {
            let sorted = state.holes.map(\.number).sorted()
            if let idx = sorted.firstIndex(of: hole), idx + 1 < sorted.count {
                setHole(sorted[idx + 1])
                return
            }
        }
        syncComplication()
    }

    private func recomputeTotals(_ state: inout WatchRoundState) {
        var toPar = 0
        var played = 0
        for hole in state.holes {
            if let strokes = state.scores.first(where: { $0.hole == hole.number })?.strokes {
                toPar += strokes - hole.par
                played += 1
            }
        }
        state.toPar = toPar
        state.holesPlayed = played
    }

    private func recomputeYardages() {
        guard let state = roundState, let hole = state.currentHoleData else {
            frontYardage = nil
            centerYardage = nil
            backYardage = nil
            gpsSource = "No active round"
            syncComplication()
            return
        }

        let now = Date()
        if let loc = lastWatchLocation,
           loc.horizontalAccuracy >= 0,
           loc.horizontalAccuracy <= 40,
           now.timeIntervalSince(loc.timestamp) <= 20 {
            let calc = WatchGeoMath.yardages(
                playerLat: loc.coordinate.latitude,
                playerLon: loc.coordinate.longitude,
                hole: hole,
                meters: state.isMeters,
                source: "Watch GPS"
            )
            frontYardage = calc.front
            centerYardage = calc.center
            backYardage = calc.back
            gpsSource = calc.source
            checkAutoAdvance(location: loc, state: state, currentHole: hole)
        } else if let c = state.phoneCenter {
            frontYardage = state.phoneFront
            centerYardage = c
            backYardage = state.phoneBack
            gpsSource = "iPhone GPS"
        } else {
            // Fall back to tee-to-green yardage preview if neither GPS has a fix yet.
            let calc = WatchGeoMath.yardages(
                playerLat: hole.teeLat,
                playerLon: hole.teeLon,
                hole: hole,
                meters: state.isMeters,
                source: "Tee preview"
            )
            frontYardage = calc.front
            centerYardage = calc.center
            backYardage = calc.back
            gpsSource = calc.source
        }
        syncComplication()
    }

    private func checkAutoAdvance(location: CLLocation, state: WatchRoundState, currentHole: WatchHoleData) {
        guard lastAutoAdvancedFromHole != currentHole.number else { return }
        let sorted = state.holes.sorted { $0.number < $1.number }
        guard let idx = sorted.firstIndex(where: { $0.number == currentHole.number }),
              idx + 1 < sorted.count else { return }
        let nextHole = sorted[idx + 1]
        if let suggested = WatchGeoMath.suggestedAutoAdvance(
            playerLat: location.coordinate.latitude,
            playerLon: location.coordinate.longitude,
            currentHole: currentHole,
            nextHole: nextHole
        ) {
            lastAutoAdvancedFromHole = currentHole.number
            setHole(suggested)
        }
    }

    private func syncComplication() {
        let existing = SharedSnapshotStore.load()
        let active: ActiveRoundWidgetSnapshot? = roundState.map { s in
            ActiveRoundWidgetSnapshot(
                roundId: s.roundId,
                courseName: s.courseName,
                hole: s.currentHole,
                par: s.currentHoleData?.par ?? 4,
                frontYardage: frontYardage,
                centerYardage: centerYardage,
                backYardage: backYardage,
                unitAbbreviation: s.unitAbbreviation,
                toPar: s.toPar,
                holesPlayed: s.holesPlayed,
                totalHoles: s.totalHoles,
                updatedAt: Date()
            )
        }
        let updated = ParBuddyWidgetSnapshot(
            activeRound: active,
            lastRound: existing?.lastRound,
            handicapEstimate: existing?.handicapEstimate,
            roundsCount: existing?.roundsCount ?? 0,
            updatedAt: Date()
        )
        SharedSnapshotStore.save(updated)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func send(_ command: WatchCommand, guaranteed: Bool) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard let dict = try? WatchSyncCodec.encodeCommand(command) else { return }
        if session.isReachable {
            session.sendMessage(dict, replyHandler: nil) { _ in
                if guaranteed {
                    session.transferUserInfo(dict)
                }
            }
        } else if guaranteed {
            session.transferUserInfo(dict)
        }
    }

    private func applyIncoming(_ dict: [String: Any]) {
        if WatchSyncCodec.isRoundCleared(dict) {
            roundState = nil
            UserDefaults.standard.removeObject(forKey: cachedStateKey)
            recomputeYardages()
            return
        }
        if let state = try? WatchSyncCodec.decodeState(from: dict) {
            roundState = state
            persistCachedState(state)
            recomputeYardages()
        }
    }

    private func persistCachedState(_ state: WatchRoundState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(state) {
            UserDefaults.standard.set(data, forKey: cachedStateKey)
        }
    }

    private func loadCachedState() {
        guard let data = UserDefaults.standard.data(forKey: cachedStateKey) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        roundState = try? decoder.decode(WatchRoundState.self, from: data)
    }
}

extension WatchSessionManager: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.lastWatchLocation = latest
            self.recomputeYardages()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }
}

extension WatchSessionManager: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor in
            self.isReachable = session.isReachable
            if !session.receivedApplicationContext.isEmpty {
                self.applyIncoming(session.receivedApplicationContext)
            }
            if activationState == .activated {
                self.requestSync()
            }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.isReachable = session.isReachable
            if session.isReachable {
                self.requestSync()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.applyIncoming(applicationContext)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.applyIncoming(message)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in
            self.applyIncoming(userInfo)
        }
    }
}
