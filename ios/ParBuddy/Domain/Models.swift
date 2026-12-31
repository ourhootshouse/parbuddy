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

    var totalPar: Int {
        holes.map(\.par).reduce(0, +)
    }

    func totalYards(teeId: String) -> Int {
        holes.compactMap { holeYards(for: $0, teeId: teeId) }.reduce(0, +)
    }

    /// True when at least one hole carries a scorecard yardage for this tee.
    func hasScorecardYardage(teeId: String) -> Bool {
        holes.contains { $0.teeYards?[teeId] != nil }
    }

    private func holeYards(for hole: HoleGeometry, teeId: String) -> Int? {
        if let yards = hole.teeYards?[teeId] { return yards }
        // Only fall back to the hole's single yardage when the course has no per-tee
        // scorecard at all. Otherwise a tee without data would silently borrow
        // another tee's yardage and every tee would show the same total.
        if holes.contains(where: { !($0.teeYards ?? [:]).isEmpty }) { return nil }
        return hole.yards
    }

    /// Honest tee list for display and round setup.
    ///
    /// When a course has no per-tee yardages (most OpenStreetMap courses, and older
    /// bundled data), listing several named tees makes every tee show the same total.
    /// In that case collapse to a single "Course" tee that carries the one known
    /// yardage, the way golf apps show only the tees a scorecard actually has.
    /// When per-tee yardages exist, drop any tee that has none.
    func normalizedTees() -> CourseDetail {
        var copy = self
        let withData = tees.filter { hasScorecardYardage(teeId: $0.id) }
        if !withData.isEmpty {
            copy.tees = withData
            return copy
        }
        guard tees.count > 1 || tees.isEmpty else { return copy }
        copy.tees = [TeeSet(id: CourseDetail.courseTeeId, name: "Course", rating: nil, slope: nil)]
        copy.holes = holes.map { hole in
            var h = hole
            if h.yards == nil {
                let measured = GeoMath.yards(from: h.tee, to: h.green.center)
                if measured > 0 { h.yards = measured }
            }
            return h
        }
        return copy
    }

    static let courseTeeId = "course"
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

struct ShotMarker: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var hole: Int
    var club: String
    var coordinate: LatLon?
    var createdAt: Date
}

enum TracerCameraPerspective: String, Codable, Hashable, Sendable {
    case downTheLine
    case pov
}

struct ShotClip: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var hole: Int
    var createdAt: Date
    var fileName: String
    var tracerFileName: String?
    var club: String? = nil
    var source: ShotCaptureSource? = nil
    var isPOV: Bool? = nil
    var estimatedYards: Int? = nil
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

enum GlassesHUDMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case live
    case simulated
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .live: return "Live Meta Glasses"
        case .simulated: return "Simulated HUD Preview"
        case .off: return "Off"
        }
    }

    var shortTitle: String {
        switch self {
        case .live: return "Live"
        case .simulated: return "Simulated"
        case .off: return "Off"
        }
    }
}

enum GlassesConnectionState: String, Equatable, Sendable {
    case connected
    case simulated
    case offline

    var label: String {
        switch self {
        case .connected: return "Connected"
        case .simulated: return "Simulated"
        case .offline: return "Offline"
        }
    }
}

struct CourseCardInfo: Equatable, Sendable, Identifiable {
    var summary: CourseSummary
    var par: Int?
    var teeCount: Int
    var offlineReady: Bool

    var id: String { summary.id }
}

struct RoundSettings: Codable, Hashable, Sendable {
    var trackPutts: Bool = true
    var trackFIR: Bool = true
    var trackGIR: Bool = true
    var trackPenalties: Bool = false
    var distanceUnit: DistanceUnit = .yards
    var keepScreenOn: Bool = true
    var glassesHUDMode: GlassesHUDMode = .simulated
    var voiceYardageAnnouncements: Bool = true
    var shareLiveWithFriends: Bool = true

    init(
        trackPutts: Bool = true,
        trackFIR: Bool = true,
        trackGIR: Bool = true,
        trackPenalties: Bool = false,
        distanceUnit: DistanceUnit = .yards,
        keepScreenOn: Bool = true,
        glassesHUDMode: GlassesHUDMode = .simulated,
        voiceYardageAnnouncements: Bool = true,
        shareLiveWithFriends: Bool = true
    ) {
        self.trackPutts = trackPutts
        self.trackFIR = trackFIR
        self.trackGIR = trackGIR
        self.trackPenalties = trackPenalties
        self.distanceUnit = distanceUnit
        self.keepScreenOn = keepScreenOn
        self.glassesHUDMode = glassesHUDMode
        self.voiceYardageAnnouncements = voiceYardageAnnouncements
        self.shareLiveWithFriends = shareLiveWithFriends
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        trackPutts = try container.decodeIfPresent(Bool.self, forKey: .trackPutts) ?? true
        trackFIR = try container.decodeIfPresent(Bool.self, forKey: .trackFIR) ?? true
        trackGIR = try container.decodeIfPresent(Bool.self, forKey: .trackGIR) ?? true
        trackPenalties = try container.decodeIfPresent(Bool.self, forKey: .trackPenalties) ?? false
        distanceUnit = try container.decodeIfPresent(DistanceUnit.self, forKey: .distanceUnit) ?? .yards
        keepScreenOn = try container.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? true
        glassesHUDMode = try container.decodeIfPresent(GlassesHUDMode.self, forKey: .glassesHUDMode) ?? .simulated
        voiceYardageAnnouncements = try container.decodeIfPresent(Bool.self, forKey: .voiceYardageAnnouncements) ?? true
        shareLiveWithFriends = try container.decodeIfPresent(Bool.self, forKey: .shareLiveWithFriends) ?? true
    }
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
    var shotMarkers: [ShotMarker]? = nil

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
    var isTeePreview: Bool = false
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
    var toast: String? = nil
    var playsLike: String? = nil
    var recommendedClub: String? = nil
    var nextHazard: String? = nil
}

enum HUDPreviewMode: String, CaseIterable, Identifiable, Sendable {
    case throughTheLens
    case rawOptical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .throughTheLens: return "Through the Lens"
        case .rawOptical: return "Raw Optical"
        }
    }

    static let `default`: HUDPreviewMode = .throughTheLens
}

enum ShotCaptureSource: String, Codable, Hashable, Sendable {
    case iPhoneCamera
    case photosLibrary
    case metaGlasses
    case simulatorDemo
}

enum ShotCapturePolicy {
    static func showsMetaGlassesCamera(mode: GlassesHUDMode, glassesConnected: Bool) -> Bool {
        mode == .live && glassesConnected
    }

    static func showsSimulatorDemoClip(isSimulator: Bool) -> Bool {
        isSimulator
    }

    static func shouldAutoGenerateSyntheticClip(source: ShotCaptureSource) -> Bool {
        source == .simulatorDemo
    }
}

struct CourseBundle: Codable {
    var courses: [CourseDetail]
}
