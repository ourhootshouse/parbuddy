import Foundation

public struct WatchHoleData: Codable, Equatable, Sendable, Identifiable {
    public var number: Int
    public var par: Int
    public var yards: Int?
    public var teeLat: Double
    public var teeLon: Double
    public var frontLat: Double
    public var frontLon: Double
    public var centerLat: Double
    public var centerLon: Double
    public var backLat: Double
    public var backLon: Double

    public var id: Int { number }

    public init(
        number: Int,
        par: Int,
        yards: Int?,
        teeLat: Double,
        teeLon: Double,
        frontLat: Double,
        frontLon: Double,
        centerLat: Double,
        centerLon: Double,
        backLat: Double,
        backLon: Double
    ) {
        self.number = number
        self.par = par
        self.yards = yards
        self.teeLat = teeLat
        self.teeLon = teeLon
        self.frontLat = frontLat
        self.frontLon = frontLon
        self.centerLat = centerLat
        self.centerLon = centerLon
        self.backLat = backLat
        self.backLon = backLon
    }
}

public struct WatchHoleScore: Codable, Equatable, Sendable {
    public var hole: Int
    public var strokes: Int?
    public var putts: Int?

    public init(hole: Int, strokes: Int?, putts: Int? = nil) {
        self.hole = hole
        self.strokes = strokes
        self.putts = putts
    }
}

public struct WatchRoundState: Codable, Equatable, Sendable {
    public var roundId: String
    public var courseId: String
    public var courseName: String
    public var currentHole: Int
    public var totalHoles: Int
    public var unit: String
    public var phoneFront: Int?
    public var phoneCenter: Int?
    public var phoneBack: Int?
    public var phoneGpsTimestamp: Date?
    public var holes: [WatchHoleData]
    public var scores: [WatchHoleScore]
    public var toPar: Int
    public var holesPlayed: Int
    public var updatedAt: Date

    public init(
        roundId: String,
        courseId: String,
        courseName: String,
        currentHole: Int,
        totalHoles: Int,
        unit: String = "yards",
        phoneFront: Int? = nil,
        phoneCenter: Int? = nil,
        phoneBack: Int? = nil,
        phoneGpsTimestamp: Date? = nil,
        holes: [WatchHoleData],
        scores: [WatchHoleScore],
        toPar: Int,
        holesPlayed: Int,
        updatedAt: Date = Date()
    ) {
        self.roundId = roundId
        self.courseId = courseId
        self.courseName = courseName
        self.currentHole = currentHole
        self.totalHoles = totalHoles
        self.unit = unit
        self.phoneFront = phoneFront
        self.phoneCenter = phoneCenter
        self.phoneBack = phoneBack
        self.phoneGpsTimestamp = phoneGpsTimestamp
        self.holes = holes
        self.scores = scores
        self.toPar = toPar
        self.holesPlayed = holesPlayed
        self.updatedAt = updatedAt
    }

    public var isMeters: Bool { unit == "meters" }
    public var unitAbbreviation: String { isMeters ? "m" : "yd" }

    public var currentHoleData: WatchHoleData? {
        holes.first(where: { $0.number == currentHole }) ?? holes.first
    }

    public var toParText: String {
        if toPar == 0 { return "E" }
        return toPar > 0 ? "+\(toPar)" : "\(toPar)"
    }

    public func score(for holeNumber: Int) -> WatchHoleScore? {
        scores.first(where: { $0.hole == holeNumber })
    }
}

public enum WatchCommand: Codable, Equatable, Sendable {
    case saveScore(roundId: String, hole: Int, strokes: Int, putts: Int?)
    case changeHole(roundId: String, hole: Int)
    case requestSync
}

public enum WatchSyncError: Error, Equatable {
    case missingPayload
    case invalidType
}

public enum WatchSyncCodec {
    public static let kindKey = "kind"
    public static let payloadKey = "payload"
    public static let stateKind = "round_state"
    public static let clearKind = "round_cleared"
    public static let commandKind = "watch_command"

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func encodeState(_ state: WatchRoundState) throws -> [String: Any] {
        let data = try encoder.encode(state)
        return [
            kindKey: stateKind,
            payloadKey: data,
        ]
    }

    public static func encodeRoundCleared() -> [String: Any] {
        [
            kindKey: clearKind,
            "timestamp": Date().timeIntervalSince1970,
        ]
    }

    public static func isRoundCleared(_ dict: [String: Any]) -> Bool {
        (dict[kindKey] as? String) == clearKind
    }

    public static func decodeState(from dict: [String: Any]) throws -> WatchRoundState {
        guard (dict[kindKey] as? String) == stateKind else { throw WatchSyncError.invalidType }
        guard let data = dict[payloadKey] as? Data else { throw WatchSyncError.missingPayload }
        return try decoder.decode(WatchRoundState.self, from: data)
    }

    public static func encodeCommand(_ command: WatchCommand) throws -> [String: Any] {
        let data = try encoder.encode(command)
        return [
            kindKey: commandKind,
            payloadKey: data,
        ]
    }

    public static func decodeCommand(from dict: [String: Any]) throws -> WatchCommand {
        guard (dict[kindKey] as? String) == commandKind else { throw WatchSyncError.invalidType }
        guard let data = dict[payloadKey] as? Data else { throw WatchSyncError.missingPayload }
        return try decoder.decode(WatchCommand.self, from: data)
    }
}

public struct WatchYardages: Equatable, Sendable {
    public var front: Int
    public var center: Int
    public var back: Int
    public var source: String

    public init(front: Int, center: Int, back: Int, source: String) {
        self.front = front
        self.center = center
        self.back = back
        self.source = source
    }
}

public enum WatchGeoMath {
    private static let earthRadiusMeters = 6_371_000.0
    private static let metersPerYard = 0.9144

    public static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let rLat1 = lat1 * .pi / 180
        let rLat2 = lat2 * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(rLat1) * cos(rLat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadiusMeters * asin(min(1, sqrt(h)))
    }

    public static func distance(lat1: Double, lon1: Double, lat2: Double, lon2: Double, meters: Bool) -> Int {
        let d = haversineMeters(lat1: lat1, lon1: lon1, lat2: lat2, lon2: lon2)
        return meters ? Int(d.rounded()) : Int((d / metersPerYard).rounded())
    }

    public static func yardages(
        playerLat: Double,
        playerLon: Double,
        hole: WatchHoleData,
        meters: Bool,
        source: String = "Watch GPS"
    ) -> WatchYardages {
        WatchYardages(
            front: distance(lat1: playerLat, lon1: playerLon, lat2: hole.frontLat, lon2: hole.frontLon, meters: meters),
            center: distance(lat1: playerLat, lon1: playerLon, lat2: hole.centerLat, lon2: hole.centerLon, meters: meters),
            back: distance(lat1: playerLat, lon1: playerLon, lat2: hole.backLat, lon2: hole.backLon, meters: meters),
            source: source
        )
    }

    /// Returns the next hole number if player is within 28m of the next tee and > 35m from current green.
    public static func suggestedAutoAdvance(
        playerLat: Double,
        playerLon: Double,
        currentHole: WatchHoleData,
        nextHole: WatchHoleData?
    ) -> Int? {
        guard let nextHole else { return nil }
        let distToNextTee = haversineMeters(lat1: playerLat, lon1: playerLon, lat2: nextHole.teeLat, lon2: nextHole.teeLon)
        let distToCurrentGreen = haversineMeters(lat1: playerLat, lon1: playerLon, lat2: currentHole.centerLat, lon2: currentHole.centerLon)
        if distToNextTee <= 28.0 && distToCurrentGreen >= 35.0 {
            return nextHole.number
        }
        return nil
    }
}
