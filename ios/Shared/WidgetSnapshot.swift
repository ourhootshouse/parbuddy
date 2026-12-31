import Foundation
import Security

public struct ActiveRoundWidgetSnapshot: Codable, Equatable, Sendable {
    public var roundId: String
    public var courseName: String
    public var hole: Int
    public var par: Int
    public var frontYardage: Int?
    public var centerYardage: Int?
    public var backYardage: Int?
    public var unitAbbreviation: String
    public var toPar: Int
    public var holesPlayed: Int
    public var totalHoles: Int
    public var updatedAt: Date

    public init(
        roundId: String,
        courseName: String,
        hole: Int,
        par: Int,
        frontYardage: Int?,
        centerYardage: Int?,
        backYardage: Int?,
        unitAbbreviation: String = "yd",
        toPar: Int,
        holesPlayed: Int,
        totalHoles: Int,
        updatedAt: Date = Date()
    ) {
        self.roundId = roundId
        self.courseName = courseName
        self.hole = hole
        self.par = par
        self.frontYardage = frontYardage
        self.centerYardage = centerYardage
        self.backYardage = backYardage
        self.unitAbbreviation = unitAbbreviation
        self.toPar = toPar
        self.holesPlayed = holesPlayed
        self.totalHoles = totalHoles
        self.updatedAt = updatedAt
    }

    public var toParText: String {
        if toPar == 0 { return "E" }
        return toPar > 0 ? "+\(toPar)" : "\(toPar)"
    }
}

public struct LastRoundWidgetSnapshot: Codable, Equatable, Sendable {
    public var courseName: String
    public var playedAt: Date
    public var strokes: Int
    public var par: Int
    public var toPar: Int
    public var holesPlayed: Int
    public var putts: Int?

    public init(
        courseName: String,
        playedAt: Date,
        strokes: Int,
        par: Int,
        toPar: Int,
        holesPlayed: Int,
        putts: Int? = nil
    ) {
        self.courseName = courseName
        self.playedAt = playedAt
        self.strokes = strokes
        self.par = par
        self.toPar = toPar
        self.holesPlayed = holesPlayed
        self.putts = putts
    }

    public var toParText: String {
        if toPar == 0 { return "E" }
        return toPar > 0 ? "+\(toPar)" : "\(toPar)"
    }
}

public struct ParBuddyWidgetSnapshot: Codable, Equatable, Sendable {
    public var activeRound: ActiveRoundWidgetSnapshot?
    public var lastRound: LastRoundWidgetSnapshot?
    public var handicapEstimate: Double?
    public var roundsCount: Int
    public var updatedAt: Date

    public init(
        activeRound: ActiveRoundWidgetSnapshot? = nil,
        lastRound: LastRoundWidgetSnapshot? = nil,
        handicapEstimate: Double? = nil,
        roundsCount: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.activeRound = activeRound
        self.lastRound = lastRound
        self.handicapEstimate = handicapEstimate
        self.roundsCount = roundsCount
        self.updatedAt = updatedAt
    }

    public var handicapText: String {
        guard let handicapEstimate else { return "—" }
        return String(format: "%.1f", handicapEstimate)
    }
}

public struct HandicapRoundInput: Equatable, Sendable {
    public var strokes: Int
    public var par: Int
    public var rating: Double?
    public var slope: Int?
    public var holesPlayed: Int

    public init(strokes: Int, par: Int, rating: Double?, slope: Int?, holesPlayed: Int) {
        self.strokes = strokes
        self.par = par
        self.rating = rating
        self.slope = slope
        self.holesPlayed = holesPlayed
    }
}

public enum HandicapEstimator {
    /// Estimates a USGA-style handicap index from completed rounds (9 or 18 holes).
    public static func estimate(from rounds: [HandicapRoundInput]) -> Double? {
        let valid = rounds.filter { $0.holesPlayed >= 9 && $0.strokes > 0 && $0.par > 0 }
        guard !valid.isEmpty else { return nil }

        let differentials: [Double] = valid.prefix(20).map { r in
            let scale = r.holesPlayed < 18 ? 2.0 : 1.0
            let scaledStrokes = Double(r.strokes) * scale
            let courseRating = r.rating ?? (Double(r.par) * scale)
            let slope = Double(r.slope ?? 113)
            let safeSlope = max(55.0, min(155.0, slope))
            let diff = ((scaledStrokes - courseRating) * 113.0) / safeSlope
            return max(-5.0, min(54.0, diff))
        }

        let sorted = differentials.sorted()
        let takeCount: Int
        switch sorted.count {
        case 1...5: takeCount = 1
        case 6...8: takeCount = 2
        case 9...11: takeCount = 3
        case 12...14: takeCount = 4
        case 15...16: takeCount = 5
        case 17...18: takeCount = 6
        case 19: takeCount = 7
        default: takeCount = 8
        }

        let avg = sorted.prefix(takeCount).reduce(0, +) / Double(takeCount)
        return (avg * 10.0).rounded() / 10.0
    }
}

public enum SharedSnapshotStore {
    public static let keychainAccessGroup = "35D764JJVH.com.ourhootshouse.parbuddy.shared"
    public static let serviceName = "com.ourhootshouse.parbuddy.widget-snapshot"
    public static let accountName = "snapshot-v1"
    public static let fallbackDefaultsKey = "parbuddy.widgetSnapshot.v1"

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

    public static func save(_ snapshot: ParBuddyWidgetSnapshot, useKeychain: Bool = true) {
        guard let data = try? encoder.encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: fallbackDefaultsKey)
        guard useKeychain else { return }
        saveToKeychain(data)
    }

    public static func load(useKeychain: Bool = true) -> ParBuddyWidgetSnapshot? {
        if useKeychain, let data = loadFromKeychain(),
           let decoded = try? decoder.decode(ParBuddyWidgetSnapshot.self, from: data) {
            return decoded
        }
        if let data = UserDefaults.standard.data(forKey: fallbackDefaultsKey),
           let decoded = try? decoder.decode(ParBuddyWidgetSnapshot.self, from: data) {
            return decoded
        }
        return nil
    }

    private static func saveToKeychain(_ data: Data) {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountName,
            kSecAttrAccessGroup as String: keychainAccessGroup,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func loadFromKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountName,
            kSecAttrAccessGroup as String: keychainAccessGroup,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }
}
