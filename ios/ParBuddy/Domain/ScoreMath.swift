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
