import Foundation

struct LatLon: Codable, Hashable, Sendable {
    var lat: Double
    var lon: Double
}

struct GreenPoints: Codable, Hashable, Sendable {
    var front: LatLon
    var center: LatLon
    var back: LatLon
}

struct HoleGeometry: Codable, Hashable, Sendable, Identifiable {
    var number: Int
    var par: Int
    var yards: Int?
    var tee: LatLon
    var green: GreenPoints
    var teeBoxes: [String: LatLon]? = nil
    var teeYards: [String: Int]? = nil

    var id: Int { number }

    func applying(teeId: String) -> HoleGeometry {
        var copy = self
        if let box = teeBoxes?[teeId] {
            copy.tee = box
        }
        if let yards = teeYards?[teeId] {
            copy.yards = yards
        }
        return copy
    }
}

struct TeeSet: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var rating: Double?
    var slope: Int?
}

struct CourseSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var city: String?
    var location: LatLon
    var source: String
    var holeCount: Int
}

struct CourseDetail: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var city: String?
    var location: LatLon
    var source: String
    var holeCount: Int
    var tees: [TeeSet]
    var holes: [HoleGeometry]

    func applying(teeId: String) -> CourseDetail {
        var copy = self
        copy.holes = holes.map { $0.applying(teeId: teeId) }
        copy.holeCount = copy.holes.count
        return copy
    }
}

enum FairwayResult: String, Codable, Sendable, CaseIterable {
    case left, hit, right
}

enum GirResult: String, Codable, Sendable {
    case hit, miss
}

struct HoleScore: Codable, Hashable, Sendable {
    var hole: Int
    var strokes: Int?
    var putts: Int?
    var fairway: FairwayResult?
    var gir: GirResult?
    var penalties: Int? = nil
}

struct ShotClip: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var hole: Int
    var createdAt: Date
    var fileName: String
    var tracerFileName: String?
}

enum DistanceUnit: String, Codable, Sendable, CaseIterable, Identifiable {
    case yards
    case meters

    var id: String { rawValue }

    var abbreviation: String {
        switch self {
        case .yards: return "yd"
        case .meters: return "m"
        }
    }

    var label: String {
        switch self {
        case .yards: return "Yards"
        case .meters: return "Meters"
        }
    }
}

enum RoundLength: String, Codable, Sendable, CaseIterable, Identifiable {
    case eighteen
    case frontNine
    case backNine
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .eighteen: return "18 Holes"
        case .frontNine: return "Front 9 (Hole 1)"
        case .backNine: return "Back 9 (Hole 10)"
        case .custom: return "Custom start"
        }
    }
}

struct RoundSettings: Codable, Hashable, Sendable {
    var trackPutts: Bool = true
    var trackFIR: Bool = true
    var trackGIR: Bool = true
    var trackPenalties: Bool = false
    var distanceUnit: DistanceUnit = .yards
    var keepScreenOn: Bool = true
}

struct RoundSetup: Equatable, Sendable {
    var teeId: String
    var length: RoundLength = .eighteen
    var startingHole: Int = 1
    var settings: RoundSettings = RoundSettings()

    static func holeOrder(course: CourseDetail, length: RoundLength, startingHole: Int) -> [Int] {
        let numbers = course.holes.map(\.number).sorted()
        guard !numbers.isEmpty else { return [1] }
        switch length {
        case .eighteen:
            return rotate(numbers, startingAt: startingHole)
        case .frontNine:
            let front = numbers.filter { $0 <= 9 }
            return front.isEmpty ? Array(numbers.prefix(9)) : front
        case .backNine:
            let back = numbers.filter { $0 >= 10 }
            return back.isEmpty ? Array(numbers.suffix(9)) : back
        case .custom:
            return rotate(numbers, startingAt: startingHole)
        }
    }

    static func resolvedStartingHole(length: RoundLength, startingHole: Int, course: CourseDetail) -> Int {
        let order = holeOrder(course: course, length: length, startingHole: startingHole)
        return order.first ?? 1
    }

    private static func rotate(_ numbers: [Int], startingAt start: Int) -> [Int] {
        guard let idx = numbers.firstIndex(of: start) else { return numbers }
        return Array(numbers[idx...]) + Array(numbers[..<idx])
    }
}

struct GolfRound: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var course: CourseDetail
    var teeId: String
    var startedAt: Date
    var endedAt: Date?
    var currentHole: Int
    var scores: [HoleScore]
    var clips: [ShotClip]
    var holeOrder: [Int]? = nil
    var settings: RoundSettings? = nil

    var teeName: String {
        course.tees.first(where: { $0.id == teeId })?.name ?? teeId
    }

    var playedHoles: [Int] {
        if let holeOrder, !holeOrder.isEmpty { return holeOrder }
        return course.holes.map(\.number)
    }

    var resolvedSettings: RoundSettings {
        settings ?? RoundSettings()
    }

    var holesPlayedCount: Int { playedHoles.count }
}

struct YardageFix: Equatable, Sendable {
    var front: Int?
    var center: Int?
    var back: Int?
    var accuracyYards: Int?
    var isStale: Bool
    var warning: String?
    var unit: DistanceUnit = .yards
}

struct TargetSplit: Equatable, Sendable {
    var playerToWaypoint: Int
    var waypointToPin: Int
    var unit: DistanceUnit
}

struct HUDSnapshot: Equatable, Sendable {
    var hole: Int
    var par: Int
    var center: String
    var back: String
    var front: String
    var toPar: String
    var recording: Bool
    var sleeping: Bool
    var gpsWarning: Bool
    var scorePromptHole: Int? = nil
    var scorePromptPar: Int? = nil
    var scorePromptStrokes: Int? = nil
    var unit: DistanceUnit = .yards
}

struct CourseBundle: Codable {
    var courses: [CourseDetail]
}
