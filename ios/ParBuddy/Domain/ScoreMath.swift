import Foundation

enum ScoreMark: Equatable, Sendable {
    case empty
    case eagleOrBetter
    case birdie
    case par
    case bogey
    case doubleOrWorse

    static func mark(strokes: Int?, par: Int) -> ScoreMark {
        guard let strokes else { return .empty }
        let delta = strokes - par
        if delta <= -2 { return .eagleOrBetter }
        if delta == -1 { return .birdie }
        if delta == 0 { return .par }
        if delta == 1 { return .bogey }
        return .doubleOrWorse
    }
}

enum ScoreMath {
    static func toPar(scores: [HoleScore], holes: [HoleGeometry]) -> Int {
        var total = 0
        for hole in holes {
            guard let strokes = scores.first(where: { $0.hole == hole.number })?.strokes else { continue }
            total += strokes - hole.par
        }
        return total
    }

    static func strokeTotal(scores: [HoleScore], holes: ClosedRange<Int>) -> Int {
        scores.filter { holes.contains($0.hole) }.compactMap(\.strokes).reduce(0, +)
    }

    static func defaultParScore(for hole: HoleGeometry) -> Int {
        hole.par
    }
}

struct RoundSummaryStats: Equatable, Sendable {
    var holesPlayed: Int
    var strokes: Int
    var toPar: Int
    var putts: Int
    var girPercent: Int?
    var firPercent: Int?
}

extension ScoreMath {
    static func summary(for round: GolfRound) -> RoundSummaryStats {
        let played = Set(round.playedHoles)
        let holes = round.course.holes.filter { played.contains($0.number) }
        let scores = round.scores.filter { played.contains($0.hole) }
        let strokes = scores.compactMap(\.strokes).reduce(0, +)
        let toPar = toPar(scores: scores, holes: holes)
        let putts = scores.compactMap(\.putts).reduce(0, +)

        let girRecorded = scores.filter { $0.gir != nil }
        let girHits = girRecorded.filter { $0.gir == .hit }.count
        let girPercent = girRecorded.isEmpty ? nil : Int((Double(girHits) / Double(girRecorded.count) * 100).rounded())

        let firHoles = holes.filter { $0.par >= 4 }
        let firRecorded = scores.filter { score in
            firHoles.contains(where: { $0.number == score.hole }) && score.fairway != nil
        }
        let firHits = firRecorded.filter { $0.fairway == .hit }.count
        let firPercent = firRecorded.isEmpty ? nil : Int((Double(firHits) / Double(firRecorded.count) * 100).rounded())

        return RoundSummaryStats(
            holesPlayed: holes.count,
            strokes: strokes,
            toPar: toPar,
            putts: putts,
            girPercent: girPercent,
            firPercent: firPercent
        )
    }
}
