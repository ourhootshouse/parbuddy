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

    var id: Int { number }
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
}

struct ShotClip: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var hole: Int
    var createdAt: Date
    var fileName: String
    var tracerFileName: String?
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

    var teeName: String {
        course.tees.first(where: { $0.id == teeId })?.name ?? teeId
    }
}

struct YardageFix: Equatable, Sendable {
    var front: Int?
    var center: Int?
    var back: Int?
    var accuracyYards: Int?
    var isStale: Bool
    var warning: String?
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
}

struct CourseBundle: Codable {
    var courses: [CourseDetail]
}
