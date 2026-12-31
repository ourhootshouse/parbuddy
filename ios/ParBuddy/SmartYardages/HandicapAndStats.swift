import Foundation

struct HandicapEstimate: Equatable, Sendable {
    var index: Double?
    var roundsUsed: Int
    var totalEligibleRounds: Int
    var differentials: [Double]
    var note: String

    var formattedIndex: String {
        guard let index else { return "—" }
        if index < 0 {
            return String(format: "+%.1f", abs(index))
        }
        return String(format: "%.1f", index)
    }
}

struct StrokesLostBreakdown: Equatable, Sendable {
    var driving: Double
    var approach: Double
    var shortGame: Double
    var putting: Double

    var total: Double { driving + approach + shortGame + putting }

    var biggestOpportunity: String {
        let items: [(String, Double)] = [
            ("Driving", driving),
            ("Approach", approach),
            ("Short Game", shortGame),
            ("Putting", putting),
        ]
        return items.max(by: { $0.1 < $1.1 })?.0 ?? "Approach"
    }
}

struct RoundTrendPoint: Equatable, Sendable, Identifiable {
    var id: UUID
    var date: Date
    var courseName: String
    var strokes: Int
    var par: Int
    var toPar: Int
    var putts: Int?
    var girPercent: Double?
    var firPercent: Double?
    var differential: Double
}

struct GolfStatsSummary: Equatable, Sendable {
    var roundsCount: Int
    var scoringAverage: Double?
    var bestScore: Int?
    var averageToPar: Double?
    var firPercent: Double?
    var girPercent: Double?
    var puttsPerRound: Double?
    var scramblingPercent: Double?
    var handicap: HandicapEstimate
    var strokesLost: StrokesLostBreakdown?
    var trends: [RoundTrendPoint]
}

enum HandicapMath {
    /// Calculates WHS score differential: ((Score - Course Rating) * 113) / Slope.
    static func differential(score: Int, courseRating: Double, slope: Int) -> Double {
        let clampedSlope = max(55, min(155, slope))
        return ((Double(score) - courseRating) * 113.0) / Double(clampedSlope)
    }

    /// Computes a WHS Handicap Index estimate from up to the 20 most recent score differentials.
    /// Follows the official WHS sliding table for 3..20+ rounds (best 8 of last 20).
    static func estimateIndex(differentials: [Double]) -> HandicapEstimate {
        let recent = Array(differentials.prefix(20))
        let count = recent.count
        guard count >= 3 else {
            return HandicapEstimate(
                index: nil,
                roundsUsed: 0,
                totalEligibleRounds: count,
                differentials: recent,
                note: count == 0
                    ? "Finish 3+ rounds for a WHS handicap estimate."
                    : "Finish \(3 - count) more round\(3 - count == 1 ? "" : "s") for a WHS handicap estimate."
            )
        }

        let (takeCount, adjustment): (Int, Double) = switch count {
        case 3: (1, -2.0)
        case 4: (1, -1.0)
        case 5: (1, 0.0)
        case 6: (2, -1.0)
        case 7, 8: (2, 0.0)
        case 9...11: (3, 0.0)
        case 12...14: (4, 0.0)
        case 15, 16: (5, 0.0)
        case 17, 18: (6, 0.0)
        case 19: (7, 0.0)
        default: (8, 0.0)
        }

        let best = Array(recent.sorted().prefix(takeCount))
        let avg = best.reduce(0, +) / Double(best.count)
        let rawIndex = min(54.0, max(-10.0, avg + adjustment))
        let rounded = (rawIndex * 10.0).rounded() / 10.0

        return HandicapEstimate(
            index: rounded,
            roundsUsed: takeCount,
            totalEligibleRounds: count,
            differentials: recent,
            note: "Best \(takeCount) of last \(count) differentials · Estimate"
        )
    }

    /// Computes full round statistics, WHS handicap estimate, trend points, and strokes-lost breakdown.
    static func summarize(rounds: [GolfRound]) -> GolfStatsSummary {
        let sorted = rounds.sorted { ($0.endedAt ?? $0.startedAt) > ($1.endedAt ?? $1.startedAt) }

        var trendPoints: [RoundTrendPoint] = []
        var eighteenEquivScores: [Double] = []
        var toParValues: [Double] = []
        var bestEighteenScore: Int?

        var firHits = 0
        var firOpps = 0
        var girHits = 0
        var girOpps = 0
        var scrambleSuccess = 0
        var scrambleOpps = 0
        var totalPutts = 0
        var puttHoles = 0
        var totalPenalties = 0
        var penaltyHoles = 0

        for round in sorted {
            let parByHole = Dictionary(uniqueKeysWithValues: round.course.holes.map { ($0.number, $0.par) })
            let scoredHoles = round.scores.filter { $0.strokes != nil }
            guard scoredHoles.count >= 9 else { continue }

            let strokes = scoredHoles.compactMap(\.strokes).reduce(0, +)
            let playedPar = scoredHoles.reduce(0) { $0 + (parByHole[$1.hole] ?? 4) }
            guard playedPar > 0 else { continue }

            let isFull18 = scoredHoles.count >= 16
            let scale = isFull18 ? 1.0 : (18.0 / Double(scoredHoles.count))
            let scaledScore = Double(strokes) * scale
            let toPar = Double(strokes - playedPar) * scale
            eighteenEquivScores.append(scaledScore)
            toParValues.append(toPar)

            if isFull18 {
                if let currentBest = bestEighteenScore {
                    bestEighteenScore = min(currentBest, strokes)
                } else {
                    bestEighteenScore = strokes
                }
            }

            let tee = round.course.tees.first(where: { $0.id == round.teeId })
            let courseRating: Double
            let slope = tee?.slope ?? 113
            if isFull18 {
                courseRating = tee?.rating ?? Double(playedPar)
            } else {
                let fullRating = tee?.rating ?? Double(round.course.totalPar > 0 ? round.course.totalPar : playedPar * 2)
                courseRating = fullRating
            }
            let diffScore = isFull18 ? strokes : Int(scaledScore.rounded())
            let diff = differential(score: diffScore, courseRating: courseRating, slope: slope)

            var rFirHit = 0
            var rFirOpp = 0
            var rGirHit = 0
            var rGirOpp = 0
            var rPutts = 0
            var rPuttCount = 0

            for hs in scoredHoles {
                let par = parByHole[hs.hole] ?? 4
                if par >= 4, let fw = hs.fairway {
                    rFirOpp += 1
                    firOpps += 1
                    if fw == .hit {
                        rFirHit += 1
                        firHits += 1
                    }
                }
                if let gir = hs.gir {
                    rGirOpp += 1
                    girOpps += 1
                    if gir == .hit {
                        rGirHit += 1
                        girHits += 1
                    } else if let s = hs.strokes {
                        scrambleOpps += 1
                        if s <= par {
                            scrambleSuccess += 1
                        }
                    }
                }
                if let putts = hs.putts {
                    rPutts += putts
                    rPuttCount += 1
                    totalPutts += putts
                    puttHoles += 1
                }
                if let pen = hs.penalties {
                    totalPenalties += pen
                    penaltyHoles += 1
                }
            }

            trendPoints.append(RoundTrendPoint(
                id: round.id,
                date: round.endedAt ?? round.startedAt,
                courseName: round.course.name,
                strokes: strokes,
                par: playedPar,
                toPar: strokes - playedPar,
                putts: rPuttCount >= 9 ? Int((Double(rPutts) * (18.0 / Double(rPuttCount))).rounded()) : nil,
                girPercent: rGirOpp > 0 ? (Double(rGirHit) / Double(rGirOpp)) * 100.0 : nil,
                firPercent: rFirOpp > 0 ? (Double(rFirHit) / Double(rFirOpp)) * 100.0 : nil,
                differential: diff
            ))
        }

        let handicap = estimateIndex(differentials: trendPoints.map(\.differential))
        let scoringAvg = eighteenEquivScores.isEmpty ? nil : eighteenEquivScores.reduce(0, +) / Double(eighteenEquivScores.count)
        let avgToPar = toParValues.isEmpty ? nil : toParValues.reduce(0, +) / Double(toParValues.count)
        let firPct = firOpps > 0 ? (Double(firHits) / Double(firOpps)) * 100.0 : nil
        let girPct = girOpps > 0 ? (Double(girHits) / Double(girOpps)) * 100.0 : nil
        let puttsPer18 = puttHoles > 0 ? (Double(totalPutts) / Double(puttHoles)) * 18.0 : nil
        let scramblePct = scrambleOpps > 0 ? (Double(scrambleSuccess) / Double(scrambleOpps)) * 100.0 : nil
        let penaltiesPer18 = penaltyHoles > 0 ? (Double(totalPenalties) / Double(penaltyHoles)) * 18.0 : 0.0

        let strokesLost = estimateStrokesLost(
            averageToPar: avgToPar,
            firPercent: firPct,
            girPercent: girPct,
            puttsPerRound: puttsPer18,
            scramblingPercent: scramblePct,
            penaltiesPerRound: penaltiesPer18
        )

        return GolfStatsSummary(
            roundsCount: trendPoints.count,
            scoringAverage: scoringAvg,
            bestScore: bestEighteenScore ?? trendPoints.map(\.strokes).min(),
            averageToPar: avgToPar,
            firPercent: firPct,
            girPercent: girPct,
            puttsPerRound: puttsPer18,
            scramblingPercent: scramblePct,
            handicap: handicap,
            strokesLost: strokesLost,
            trends: trendPoints.reversed()
        )
    }

    /// Simple strokes-lost breakdown against scratch golfer baseline tables:
    /// Scratch baselines: FIR 62%, GIR 65%, Putts/18 = 29.5, Scrambling 58%.
    static func estimateStrokesLost(
        averageToPar: Double?,
        firPercent: Double?,
        girPercent: Double?,
        puttsPerRound: Double?,
        scramblingPercent: Double?,
        penaltiesPerRound: Double = 0
    ) -> StrokesLostBreakdown? {
        guard let avgToPar = averageToPar else { return nil }
        let targetTotal = max(0, avgToPar)

        let firGapHoles = max(0, (62.0 - (firPercent ?? 50.0)) / 100.0) * 14.0
        let rawDriving = firGapHoles * 0.35 + penaltiesPerRound * 0.85

        let girGapHoles = max(0, (65.0 - (girPercent ?? 40.0)) / 100.0) * 18.0
        let rawApproach = girGapHoles * 0.55

        let missedGreens = (1.0 - (girPercent ?? 40.0) / 100.0) * 18.0
        let scrambleGap = max(0, (58.0 - (scramblingPercent ?? 35.0)) / 100.0)
        let rawShortGame = missedGreens * scrambleGap * 0.75

        let rawPutting = max(0, (puttsPerRound ?? 33.0) - 29.5)

        let rawSum = rawDriving + rawApproach + rawShortGame + rawPutting
        guard rawSum > 0.05, targetTotal > 0.05 else {
            return StrokesLostBreakdown(
                driving: max(0, rawDriving),
                approach: max(0, rawApproach),
                shortGame: max(0, rawShortGame),
                putting: max(0, rawPutting)
            )
        }

        let scale = targetTotal / rawSum
        return StrokesLostBreakdown(
            driving: (rawDriving * scale * 10).rounded() / 10,
            approach: (rawApproach * scale * 10).rounded() / 10,
            shortGame: (rawShortGame * scale * 10).rounded() / 10,
            putting: (rawPutting * scale * 10).rounded() / 10
        )
    }
}
