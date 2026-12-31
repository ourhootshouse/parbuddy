import Foundation

enum RecapHighlightKind: String, Codable, Equatable, Sendable {
    case holeInOne
    case albatross
    case eagle
    case birdie
    case longestDrive
    case tracedShot
    case shotClip

    var badgeText: String {
        switch self {
        case .holeInOne: return "HOLE IN ONE"
        case .albatross: return "ALBATROSS"
        case .eagle: return "EAGLE"
        case .birdie: return "BIRDIE"
        case .longestDrive: return "LONGEST DRIVE"
        case .tracedShot: return "TRACED SHOT"
        case .shotClip: return "HIGHLIGHT"
        }
    }

    var priority: Int {
        switch self {
        case .holeInOne: return 100
        case .albatross: return 90
        case .eagle: return 80
        case .birdie: return 70
        case .longestDrive: return 60
        case .tracedShot: return 40
        case .shotClip: return 20
        }
    }
}

struct RecapClipSegment: Equatable, Sendable, Identifiable {
    var id: UUID { clip.id }
    var clip: ShotClip
    var holeNumber: Int
    var par: Int
    var strokes: Int?
    var club: String?
    var highlight: RecapHighlightKind
    var startTime: Double
    var duration: Double
    var sourceTrimStart: Double
    var useTracedMedia: Bool

    var endTime: Double { startTime + duration }

    var overlayTitle: String {
        let scorePart: String
        if let strokes {
            scorePart = " · \(strokes)"
        } else {
            scorePart = ""
        }
        return "Hole \(holeNumber) · Par \(par)\(scorePart)"
    }

    var overlaySubtitle: String {
        if let club, !club.isEmpty {
            return "\(highlight.badgeText) · \(club)"
        }
        return highlight.badgeText
    }
}

struct RecapTimeline: Equatable, Sendable {
    var courseName: String
    var teeName: String
    var date: Date
    var totalStrokes: Int
    var toParText: String
    var introDuration: Double
    var outroDuration: Double
    var transitionOverlap: Double
    var segments: [RecapClipSegment]

    var totalDuration: Double {
        let clipsEnd = segments.last?.endTime ?? introDuration
        return clipsEnd + outroDuration
    }

    var outroStartTime: Double {
        segments.last?.endTime ?? introDuration
    }

    var isEmpty: Bool { segments.isEmpty }
}

enum RoundRecapPlanner {
    static let defaultIntroDuration: Double = 2.5
    static let defaultOutroDuration: Double = 2.2
    static let defaultMaxClipDuration: Double = 6.0
    static let defaultTransitionOverlap: Double = 0.0
    static let defaultMaxClips: Int = 6

    /// Ranks a round's clips and builds a deterministic timeline for the Round Recap Reel.
    /// clipDurations maps clip.id to its media duration in seconds (defaults to 5.0s if omitted).
    static func plan(
        round: GolfRound,
        clipDurations: [UUID: Double] = [:],
        maxClips: Int = defaultMaxClips,
        maxClipDuration: Double = defaultMaxClipDuration,
        introDuration: Double = defaultIntroDuration,
        outroDuration: Double = defaultOutroDuration
    ) -> RecapTimeline {
        let stats = ScoreMath.summary(for: round)
        let toPar = GeoMath.formatToPar(stats.toPar)

        guard !round.clips.isEmpty else {
            return RecapTimeline(
                courseName: round.course.name,
                teeName: round.teeName,
                date: round.endedAt ?? round.startedAt,
                totalStrokes: stats.strokes,
                toParText: toPar,
                introDuration: introDuration,
                outroDuration: outroDuration,
                transitionOverlap: defaultTransitionOverlap,
                segments: []
            )
        }

        let longestDriveClipID = identifyLongestDriveClipID(in: round)

        struct RankedClip {
            let clip: ShotClip
            let holePar: Int
            let strokes: Int?
            let highlight: RecapHighlightKind
            let score: Int
        }

        let ranked: [RankedClip] = round.clips.map { clip in
            let hole = round.course.holes.first(where: { $0.number == clip.hole })
            let par = hole?.par ?? 4
            let strokes = round.scores.first(where: { $0.hole == clip.hole })?.strokes
            let kind = classify(clip: clip, par: par, strokes: strokes, longestDriveClipID: longestDriveClipID)
            let tracerBonus = clip.tracerFileName != nil ? 10 : 0
            let yardBonus = min((clip.estimatedYards ?? 0) / 30, 9)
            return RankedClip(
                clip: clip,
                holePar: par,
                strokes: strokes,
                highlight: kind,
                score: kind.priority + tracerBonus + yardBonus
            )
        }

        let top = ranked
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.clip.hole != rhs.clip.hole { return lhs.clip.hole < rhs.clip.hole }
                return lhs.clip.createdAt < rhs.clip.createdAt
            }
            .prefix(max(1, maxClips))
            .sorted { lhs, rhs in
                if lhs.clip.hole != rhs.clip.hole { return lhs.clip.hole < rhs.clip.hole }
                return lhs.clip.createdAt < rhs.clip.createdAt
            }

        var cursor = introDuration
        var segments: [RecapClipSegment] = []
        for item in top {
            let rawDur = clipDurations[item.clip.id] ?? 5.0
            let clampedDur = max(1.0, min(rawDur, maxClipDuration))
            let seg = RecapClipSegment(
                clip: item.clip,
                holeNumber: item.clip.hole,
                par: item.holePar,
                strokes: item.strokes,
                club: item.clip.club,
                highlight: item.highlight,
                startTime: cursor,
                duration: clampedDur,
                sourceTrimStart: 0,
                useTracedMedia: item.clip.tracerFileName != nil
            )
            segments.append(seg)
            cursor += clampedDur
        }

        return RecapTimeline(
            courseName: round.course.name,
            teeName: round.teeName,
            date: round.endedAt ?? round.startedAt,
            totalStrokes: stats.strokes,
            toParText: toPar,
            introDuration: introDuration,
            outroDuration: outroDuration,
            transitionOverlap: defaultTransitionOverlap,
            segments: segments
        )
    }

    private static func identifyLongestDriveClipID(in round: GolfRound) -> UUID? {
        let withYards = round.clips.filter { ($0.estimatedYards ?? 0) > 0 }
        if let best = withYards.max(by: { ($0.estimatedYards ?? 0) < ($1.estimatedYards ?? 0) }) {
            return best.id
        }
        return round.clips.first { clip in
            let par = round.course.holes.first(where: { $0.number == clip.hole })?.par ?? 4
            return par >= 4 && clip.club?.lowercased() == "driver"
        }?.id
    }

    private static func classify(
        clip: ShotClip,
        par: Int,
        strokes: Int?,
        longestDriveClipID: UUID?
    ) -> RecapHighlightKind {
        if let strokes {
            if strokes == 1 { return .holeInOne }
            let diff = strokes - par
            if diff <= -3 { return .albatross }
            if diff == -2 { return .eagle }
            if diff == -1 { return .birdie }
        }
        if clip.id == longestDriveClipID {
            return .longestDrive
        }
        if clip.tracerFileName != nil {
            return .tracedShot
        }
        return .shotClip
    }
}
