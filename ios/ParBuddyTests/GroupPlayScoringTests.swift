import XCTest
@testable import ParBuddy

final class GroupPlayScoringTests: XCTestCase {

    // MARK: Helpers

    /// 18 holes, par 4 each, stroke index = hole number.
    func makeGroup(
        names: [String] = ["Josh", "Corey"],
        handicaps: [Double] = [0, 0],
        games: [SideGame] = [],
        order: [Int] = Array(1...18),
        teams: [Int]? = nil,
        strokeIndexes: [Int]? = nil
    ) -> GroupRound {
        let holes = (1...18).map { GroupHoleInfo(number: $0, par: 4, strokeIndex: strokeIndexes?[$0 - 1] ?? $0) }
        let players = names.enumerated().map { i, name in
            GroupPlayer(name: name, isMe: i == 0, teeId: "white", handicap: handicaps[i], team: teams?[i] ?? (i % 2))
        }
        return GroupRound(roundId: UUID(), courseName: "Test Course", holes: holes, holeOrder: order, players: players, games: games)
    }

    func set(_ group: inout GroupRound, _ player: Int, _ scores: [Int: Int]) {
        for (hole, strokes) in scores { group.players[player].scores[hole] = strokes }
    }

    func fill(_ group: inout GroupRound, _ player: Int, holes: [Int], strokes: Int) {
        for h in holes { group.players[player].scores[h] = strokes }
    }

    // MARK: Handicap allocation

    func testStrokeAllocationByStrokeIndex() {
        // 7 handicap: one stroke on SI 1...7 only.
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: 7, strokeIndex: 7, holeCount: 18), 1)
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: 7, strokeIndex: 8, holeCount: 18), 0)
        // Scratch gets nothing.
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: 0, strokeIndex: 1, holeCount: 18), 0)
        // 18: one on every hole.
        for si in 1...18 { XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: 18, strokeIndex: si, holeCount: 18), 1) }
        // 20: two strokes on SI 1 and 2, one elsewhere.
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: 20, strokeIndex: 2, holeCount: 18), 2)
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: 20, strokeIndex: 3, holeCount: 18), 1)
        // 36: two everywhere.
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: 36, strokeIndex: 18, holeCount: 18), 2)
    }

    func testPlusHandicapGivesStrokesBackOnEasiestHoles() {
        // +2 gives a stroke back on SI 18 and 17.
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: -2, strokeIndex: 18, holeCount: 18), -1)
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: -2, strokeIndex: 17, holeCount: 18), -1)
        XCTAssertEqual(GroupHandicapMath.strokesReceived(handicap: -2, strokeIndex: 16, holeCount: 18), 0)
    }

    func testNineHoleAllocationUsesRanksWithinNine() {
        let ranks = GroupHandicapMath.ranks(
            holes: (1...18).map { GroupHoleInfo(number: $0, par: 4, strokeIndex: $0) },
            played: Array(10...18)
        )
        XCTAssertEqual(ranks[10], 1)
        XCTAssertEqual(ranks[18], 9)
        // Back nine: stroke index 10 is the hardest of the nine.
        var g = makeGroup(handicaps: [4, 0], order: Array(10...18))
        XCTAssertEqual(GroupGameEngine.strokesReceived(player: g.players[0], hole: 11, group: g), 1) // rank 2, half of 4 = 2
        XCTAssertEqual(GroupGameEngine.strokesReceived(player: g.players[0], hole: 12, group: g), 0)
        g.players[0].handicap = 3 // half rounds to 2 (1.5 rounds away from zero)
        XCTAssertEqual(GroupGameEngine.strokesReceived(player: g.players[0], hole: 11, group: g), 1)
    }

    func testCourseHandicapFormula() {
        let tee = TeeSet(id: "white", name: "White", rating: 70.4, slope: 128)
        // 10 * 128/113 + (70.4 - 72) = 9.73 -> 10
        XCTAssertEqual(GroupHandicapMath.courseHandicap(index: 10, tee: tee, par: 72), 10)
        XCTAssertEqual(GroupHandicapMath.courseHandicap(index: 10.4, tee: nil, par: 72), 10)
    }

    func testDefaultStrokeIndexesRankLongestFirst() {
        func hole(_ n: Int, _ yards: Int) -> HoleGeometry {
            HoleGeometry(number: n, par: 4, yards: yards, tee: LatLon(lat: 0, lon: 0),
                         green: GreenPoints(front: LatLon(lat: 0, lon: 0), center: LatLon(lat: 0, lon: 0), back: LatLon(lat: 0, lon: 0)))
        }
        let idx = GroupHandicapMath.defaultStrokeIndexes(holes: [hole(1, 300), hole(2, 450), hole(3, 380)], teeId: nil)
        XCTAssertEqual(idx[2], 1)
        XCTAssertEqual(idx[3], 2)
        XCTAssertEqual(idx[1], 3)
    }

    func testNetScoreSubtractsAllocatedStrokes() {
        var g = makeGroup(handicaps: [0, 5])
        set(&g, 1, [3: 5, 9: 5])
        XCTAssertEqual(GroupGameEngine.netScore(player: g.players[1], hole: 3, group: g), 4)
        XCTAssertEqual(GroupGameEngine.netScore(player: g.players[1], hole: 9, group: g), 5)
    }

    // MARK: Skins

    func testSkinsGrossUniqueLowScoreWins() {
        var game = SideGame.make(.skins)
        game.stake = GroupStake(amount: 2, unit: .dollars)
        var g = makeGroup(games: [game])
        set(&g, 0, [1: 3, 2: 4])
        set(&g, 1, [1: 4, 2: 4])
        let r = GroupGameEngine.skins(game, .init(group: g))
        XCTAssertTrue(r.ledger[0].text.contains("Josh wins the skin"))
        XCTAssertTrue(r.statusLine.contains("carries: 1"))
        // Hole 1: Corey pays Josh $2. Hole 2 tied.
        XCTAssertEqual(r.balances[g.players[0].id], 2)
        XCTAssertEqual(r.balances[g.players[1].id], -2)
    }

    func testSkinsCarryoverAwardsMultipleSkins() {
        let game = SideGame.make(.skins)
        var g = makeGroup(names: ["Josh", "Corey", "Ann"], handicaps: [0, 0, 0], games: [game])
        // Holes 1 and 2 tie, hole 3 Josh wins 3 skins.
        set(&g, 0, [1: 4, 2: 5, 3: 3])
        set(&g, 1, [1: 4, 2: 4, 3: 4])
        set(&g, 2, [1: 5, 2: 4, 3: 5])
        let r = GroupGameEngine.skins(game, .init(group: g))
        XCTAssertTrue(r.ledger[2].text.contains("Josh wins 3 skins"))
        // 3 skins × 1 pt from each of 2 opponents = 6; each opponent pays 3.
        XCTAssertEqual(r.balances[g.players[0].id], 6)
        XCTAssertEqual(r.balances[g.players[1].id], -3)
        XCTAssertEqual(r.balances[g.players[2].id], -3)
    }

    func testSkinsWithoutCarryoverTiedHoleAwardsNothing() {
        var game = SideGame.make(.skins)
        game.skinsCarryovers = false
        var g = makeGroup(games: [game])
        set(&g, 0, [1: 4, 2: 3])
        set(&g, 1, [1: 4, 2: 4])
        let r = GroupGameEngine.skins(game, .init(group: g))
        XCTAssertTrue(r.ledger[0].text.contains("no skin"))
        XCTAssertEqual(r.balances[g.players[0].id], 1)
    }

    func testSkinsNetUsesHandicapStrokes() {
        var game = SideGame.make(.skins)
        game.useNet = true
        var g = makeGroup(handicaps: [0, 1], games: [game])
        // Hole 1 SI 1: Corey gets a stroke, 5 -> 4 ties Josh's 4.
        set(&g, 0, [1: 4, 2: 4])
        set(&g, 1, [1: 5, 2: 4])
        let r = GroupGameEngine.skins(game, .init(group: g))
        XCTAssertTrue(r.ledger[0].text.contains("tied"))
        // Hole 2 SI 2: no stroke, tie 4-4, carries 2.
        XCTAssertEqual(r.statusLine, "Skin carries: 2 · next hole worth 3")
    }

    func testSkinsStopsAtFirstIncompleteHole() {
        let game = SideGame.make(.skins)
        var g = makeGroup(games: [game])
        set(&g, 0, [1: 3, 3: 3])
        set(&g, 1, [1: 4, 3: 4])
        let r = GroupGameEngine.skins(game, .init(group: g))
        XCTAssertEqual(r.ledger.count, 1)
    }

    func testSkinsLeftoverCarrySplitAtEnd() {
        let game = SideGame.make(.skins)
        var g = makeGroup(games: [game])
        fill(&g, 0, holes: Array(1...18), strokes: 4)
        fill(&g, 1, holes: Array(1...18), strokes: 4)
        g.players[0].scores[1] = 3 // Josh wins hole 1
        let r = GroupGameEngine.skins(game, .init(group: g))
        XCTAssertTrue(r.isComplete)
        // 17 carried skins split: Josh 1 + 8.5 = 9.5, Corey 8.5. Difference 1 skin -> Corey owes 1.
        XCTAssertEqual(r.settlement.count, 1)
        XCTAssertEqual(r.settlement[0].text, "Corey owes Josh 1 pts")
    }

    func testSkinsThreePlayersEachPaysWinner() {
        var game = SideGame.make(.skins)
        game.stake = GroupStake(amount: 5, unit: .dollars)
        var g = makeGroup(names: ["Josh", "Corey", "Ann"], handicaps: [0, 0, 0], games: [game])
        set(&g, 0, [1: 5])
        set(&g, 1, [1: 4])
        set(&g, 2, [1: 6])
        let r = GroupGameEngine.skins(game, .init(group: g))
        XCTAssertEqual(r.balances[g.players[1].id], 10)
        let lines = r.settlement.map(\.text).sorted()
        XCTAssertEqual(lines, ["Ann owes Corey $5", "Josh owes Corey $5"])
    }

    // MARK: Stableford

    func testStablefordPointsTable() {
        XCTAssertEqual(GroupGameEngine.stablefordPoints(score: 6, par: 4), 0) // double bogey
        XCTAssertEqual(GroupGameEngine.stablefordPoints(score: 8, par: 4), 0)
        XCTAssertEqual(GroupGameEngine.stablefordPoints(score: 5, par: 4), 1) // bogey
        XCTAssertEqual(GroupGameEngine.stablefordPoints(score: 4, par: 4), 2) // par
        XCTAssertEqual(GroupGameEngine.stablefordPoints(score: 3, par: 4), 3) // birdie
        XCTAssertEqual(GroupGameEngine.stablefordPoints(score: 2, par: 4), 4) // eagle
        XCTAssertEqual(GroupGameEngine.stablefordPoints(score: 1, par: 4), 5) // albatross
    }

    func testStablefordGrossTotalsAndPairwiseSettlement() {
        var game = SideGame.make(.stableford)
        game.stake = GroupStake(amount: 1, unit: .dollars)
        var g = makeGroup(names: ["Josh", "Corey", "Ann"], handicaps: [0, 0, 0], games: [game])
        set(&g, 0, [1: 3, 2: 4]) // 3 + 2 = 5
        set(&g, 1, [1: 4, 2: 5]) // 2 + 1 = 3
        set(&g, 2, [1: 6, 2: 4]) // 0 + 2 = 2
        let r = GroupGameEngine.stableford(game, .init(group: g))
        XCTAssertTrue(r.statusLine.contains("Josh 5"))
        // Josh-Corey 2, Josh-Ann 3, Corey-Ann 1.
        XCTAssertEqual(r.balances[g.players[0].id], 5)
        XCTAssertEqual(r.balances[g.players[1].id], -1)
        XCTAssertEqual(r.balances[g.players[2].id], -4)
        let total = r.settlement.reduce(0) { $0 + $1.amount }
        XCTAssertEqual(total, 5)
    }

    func testStablefordNetAddsHandicapStrokes() {
        var game = SideGame.make(.stableford)
        game.useNet = true
        var g = makeGroup(handicaps: [0, 18], games: [game])
        set(&g, 1, [5: 5]) // net 4 -> 2 points
        set(&g, 0, [5: 5]) // 1 point
        let r = GroupGameEngine.stableford(game, .init(group: g))
        XCTAssertEqual(r.balances[g.players[1].id], 1)
        XCTAssertEqual(r.balances[g.players[0].id], -1)
    }

    func testStablefordTieSettlesNothing() {
        let game = SideGame.make(.stableford)
        var g = makeGroup(games: [game])
        set(&g, 0, [1: 4])
        set(&g, 1, [1: 4])
        let r = GroupGameEngine.stableford(game, .init(group: g))
        XCTAssertTrue(r.settlement.isEmpty)
    }

    // MARK: Match play

    func testMatchPlayStatusUpThruAndCloseOut() {
        var game = SideGame.make(.matchPlay)
        game.stake = GroupStake(amount: 10, unit: .dollars)
        var g = makeGroup(games: [game])
        // Josh wins holes 1 and 2, hole 3 halved -> 2 up thru 3.
        set(&g, 0, [1: 3, 2: 3, 3: 4])
        set(&g, 1, [1: 4, 2: 4, 3: 4])
        var r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Josh 2 up thru 3")
        XCTAssertTrue(r.settlement.isEmpty)

        // Josh wins 4...9 -> after hole 8: 7 up with 10 played? compute: wins 1,2,4..8 = 7 up thru 8, remaining 10 -> not closed.
        for h in 4...8 { g.players[0].scores[h] = 3; g.players[1].scores[h] = 4 }
        r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Josh 7 up thru 8")
        // Hole 9: halved -> 7 up thru 9, 9 remaining -> not closed. Hole 10 halved -> 7 up, 8 remaining not closed.
        // Simpler: Josh wins 9 and 10 -> 9 up thru 10, remaining 8 -> closed 9 & 8.
        g.players[0].scores[9] = 3; g.players[1].scores[9] = 4
        r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Josh 8 up thru 9")
        g.players[0].scores[10] = 3; g.players[1].scores[10] = 4
        r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Final · Josh wins 9 & 8")
        XCTAssertEqual(r.settlement.first?.text, "Corey owes Josh $10")
    }

    func testMatchPlayHandicapDifferenceGivesStrokesToHigherHandicap() {
        let game = SideGame.make(.matchPlay) // net by default
        var g = makeGroup(handicaps: [4, 10], games: [game])
        // Difference 6: Corey gets a stroke on SI 1...6.
        set(&g, 0, [1: 4, 7: 4])
        set(&g, 1, [1: 5, 7: 5])
        // Holes 2-6 (stroke holes for Corey): halved net scores.
        for h in 2...6 { g.players[0].scores[h] = 4; g.players[1].scores[h] = 5 }
        let r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.ledger.count, 7)
        XCTAssertTrue(r.ledger[0].text.contains("halved"))
        XCTAssertTrue(r.ledger[6].text.contains("Josh"))
        XCTAssertEqual(r.statusLine, "Josh 1 up thru 7")
    }

    func testMatchPlayGrossIgnoresHandicaps() {
        var game = SideGame.make(.matchPlay)
        game.useNet = false
        var g = makeGroup(handicaps: [0, 18], games: [game])
        set(&g, 0, [1: 4])
        set(&g, 1, [1: 5])
        let r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Josh 1 up thru 1")
    }

    func testMatchPlayAllSquareAndDormieAndHalved() {
        let game = SideGame.make(.matchPlay)
        var g = makeGroup(games: [game])
        set(&g, 0, [1: 4, 2: 3])
        set(&g, 1, [1: 4, 2: 4])
        XCTAssertEqual(GroupGameEngine.matchPlay(game, .init(group: g)).statusLine, "Josh 1 up thru 2")
        g.players[0].scores[3] = 5
        g.players[1].scores[3] = 4
        XCTAssertEqual(GroupGameEngine.matchPlay(game, .init(group: g)).statusLine, "All square thru 3")

        // Dormie: 2 up with 2 to play.
        var d = makeGroup(games: [game])
        for h in 1...16 { d.players[0].scores[h] = 4; d.players[1].scores[h] = 4 }
        d.players[0].scores[1] = 3
        d.players[0].scores[2] = 3
        XCTAssertEqual(GroupGameEngine.matchPlay(game, .init(group: d)).statusLine, "Josh dormie 2 thru 16")
        d.players[0].scores[17] = 4; d.players[1].scores[17] = 4
        d.players[0].scores[18] = 4; d.players[1].scores[18] = 4
        let final = GroupGameEngine.matchPlay(game, .init(group: d))
        XCTAssertEqual(final.statusLine, "Final · Josh wins 2 & 1")

        var halved = makeGroup(games: [game])
        fill(&halved, 0, holes: Array(1...18), strokes: 4)
        fill(&halved, 1, holes: Array(1...18), strokes: 4)
        let h = GroupGameEngine.matchPlay(game, .init(group: halved))
        XCTAssertEqual(h.statusLine, "Final · Halved")
        XCTAssertTrue(h.settlement.isEmpty)
    }

    func testBestBallTwoVTwo() {
        var game = SideGame.make(.matchPlay)
        game.matchFormat = .bestBall
        game.useNet = false
        game.stake = GroupStake(amount: 3, unit: .points)
        var g = makeGroup(names: ["Josh", "Corey", "Ann", "Ben"], handicaps: [0, 0, 0, 0], games: [game], teams: [0, 1, 0, 1])
        // Team A: Josh & Ann, Team B: Corey & Ben.
        set(&g, 0, [1: 5]); set(&g, 2, [1: 3]) // A best 3
        set(&g, 1, [1: 4]); set(&g, 3, [1: 4]) // B best 4
        var r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Josh & Ann 1 up thru 1")
        // Tie on best ball.
        set(&g, 2, [2: 4]); set(&g, 0, [2: 6]); set(&g, 1, [2: 4]); set(&g, 3, [2: 5])
        r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Josh & Ann 1 up thru 2")
        // B wins hole 3, all square.
        set(&g, 0, [3: 5]); set(&g, 2, [3: 5]); set(&g, 1, [3: 4]); set(&g, 3, [3: 6])
        r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "All square thru 3")
    }

    func testBestBallNeedsFourPlayers() {
        var game = SideGame.make(.matchPlay)
        game.matchFormat = .bestBall
        let g = makeGroup(names: ["A", "B", "C"], handicaps: [0, 0, 0], games: [game])
        XCTAssertEqual(GroupGameEngine.matchPlay(game, .init(group: g)).statusLine, "2 v 2 needs four players")
    }

    func testBestBallNetUsesDifferenceFromLowestHandicap() {
        var game = SideGame.make(.matchPlay)
        game.matchFormat = .bestBall
        // Lowest handicap is 2 (Corey). Josh 6 gets 4, Ann 2 gets 0, Ben 3 gets 1.
        var g = makeGroup(names: ["Josh", "Corey", "Ann", "Ben"], handicaps: [6, 2, 2, 3], games: [game], teams: [0, 1, 0, 1])
        // Hole SI 1: Josh 8 - 1 = 7; Ann 5; Corey 5; Ben 5 - 1 = 4. B best 4, A best 5 -> B wins.
        set(&g, 0, [1: 8]); set(&g, 2, [1: 5]); set(&g, 1, [1: 5]); set(&g, 3, [1: 5])
        let r = GroupGameEngine.matchPlay(game, .init(group: g))
        XCTAssertEqual(r.statusLine, "Corey & Ben 1 up thru 1")
    }

    // MARK: Nassau

    func testNassauFrontBackOverall() {
        var game = SideGame.make(.nassau)
        game.useNet = false
        game.stake = GroupStake(amount: 5, unit: .dollars)
        var g = makeGroup(games: [game])
        fill(&g, 0, holes: Array(1...18), strokes: 4)
        fill(&g, 1, holes: Array(1...18), strokes: 4)
        // Front: Josh wins hole 1 -> Josh wins front.
        g.players[0].scores[1] = 3
        // Back: Corey wins 10 and 11 -> Corey wins back.
        g.players[1].scores[10] = 3
        g.players[1].scores[11] = 3
        // Overall: Josh 1, Corey 2 -> Corey wins overall.
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertTrue(r.isComplete)
        XCTAssertTrue(r.detailLines[0].hasPrefix("Front: Josh wins 1 up"), r.detailLines[0])
        XCTAssertTrue(r.detailLines[1].hasPrefix("Back: Corey wins 2 & 1"), r.detailLines[1])
        XCTAssertTrue(r.detailLines[2].hasPrefix("Overall: Corey wins 1 up"), r.detailLines[2])
        // Josh won $5, lost $10 -> Josh owes Corey $5.
        XCTAssertEqual(r.settlement.map(\.text), ["Josh owes Corey $5"])
    }

    func testNassauHalvedBetPaysNothing() {
        var game = SideGame.make(.nassau)
        game.useNet = false
        var g = makeGroup(games: [game])
        fill(&g, 0, holes: Array(1...18), strokes: 4)
        fill(&g, 1, holes: Array(1...18), strokes: 4)
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertTrue(r.settlement.isEmpty)
        XCTAssertTrue(r.detailLines.allSatisfy { $0.contains("Halved") })
    }

    func testNassauLiveStatusShowsThru() {
        var game = SideGame.make(.nassau)
        game.useNet = false
        var g = makeGroup(games: [game])
        set(&g, 0, [1: 3, 2: 4])
        set(&g, 1, [1: 4, 2: 4])
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertTrue(r.detailLines[0].contains("Front: Josh 1 up thru 2"), r.detailLines[0])
        XCTAssertTrue(r.detailLines[1].contains("Back: Not started"), r.detailLines[1])
        XCTAssertTrue(r.detailLines[2].contains("Overall: Josh 1 up thru 2"), r.detailLines[2])
    }

    func testNassauAutoPressAtTwoDown() {
        var game = SideGame.make(.nassau)
        game.useNet = false
        game.nassauAutoPress = true
        var g = makeGroup(games: [game])
        // Josh wins 1 and 2: Corey is 2 down, auto press starts on hole 3 (front and overall).
        set(&g, 0, [1: 3, 2: 3, 3: 5, 4: 5])
        set(&g, 1, [1: 4, 2: 4, 3: 4, 4: 4])
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertTrue(r.detailLines[0].contains("Auto press from 3: Corey 2 up thru 4"), r.detailLines[0])
        XCTAssertTrue(r.detailLines[2].contains("Auto press from 3"), r.detailLines[2])
        XCTAssertFalse(r.detailLines[1].contains("press"), r.detailLines[1])
    }

    func testNassauNoAutoPressWhenDisabled() {
        var game = SideGame.make(.nassau)
        game.useNet = false
        var g = makeGroup(games: [game])
        set(&g, 0, [1: 3, 2: 3])
        set(&g, 1, [1: 4, 2: 4])
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertFalse(r.detailLines.joined().contains("press"))
    }

    func testNassauManualPress() {
        var game = SideGame.make(.nassau)
        game.useNet = false
        game.nassauPresses = [NassauPress(segment: .front, startHole: 5)]
        var g = makeGroup(games: [game])
        fill(&g, 0, holes: Array(1...9), strokes: 4)
        fill(&g, 1, holes: Array(1...9), strokes: 4)
        g.players[1].scores[6] = 3
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertTrue(r.detailLines[0].contains("Press from 5: Corey wins 1 up"), r.detailLines[0])
        // Corey wins the press; front halved.
        XCTAssertEqual(r.settlement.map(\.text), ["Josh owes Corey 2 pts"])
    }

    func testNassauNetHandicapDifference() {
        let game = SideGame.make(.nassau)
        var g = makeGroup(handicaps: [0, 9], games: [game])
        // Corey gets a stroke on SI 1...9. Hole 1: Corey 5 -> net 4, halved.
        set(&g, 0, [1: 4])
        set(&g, 1, [1: 5])
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertTrue(r.detailLines[0].contains("All square thru 1"), r.detailLines[0])
    }

    func testNassauThreePlayersRoundRobin() {
        var game = SideGame.make(.nassau)
        game.useNet = false
        var g = makeGroup(names: ["Josh", "Corey", "Ann"], handicaps: [0, 0, 0], games: [game])
        for i in 0..<3 { fill(&g, i, holes: Array(1...18), strokes: 4) }
        g.players[0].scores[1] = 3 // Josh beats both on hole 1
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertEqual(r.detailLines.count, 9)
        // Josh wins front and overall vs each of the two others: 4 pts.
        XCTAssertEqual(r.balances[g.players[0].id], 4)
        XCTAssertEqual(r.balances[g.players[1].id], -2)
        XCTAssertEqual(r.balances[g.players[2].id], -2)
    }

    func testNassauNineHoleRoundHasSingleSegment() {
        let game = SideGame.make(.nassau)
        let g = makeGroup(games: [game], order: Array(1...9))
        let r = GroupGameEngine.nassau(game, .init(group: g))
        XCTAssertEqual(r.detailLines.count, 1)
    }

    // MARK: Settlement

    func testSettlementSimplifiesDebts() {
        let a = UUID(), b = UUID(), c = UUID()
        let lines = SettlementMath.settle(balances: [a: 15, b: -10, c: -5], names: [a: "Josh", b: "Corey", c: "Ann"], stake: GroupStake(amount: 1, unit: .dollars))
        XCTAssertEqual(lines.map(\.text), ["Corey owes Josh $10", "Ann owes Josh $5"])
    }

    func testStakeFormatting() {
        XCTAssertEqual(GroupStake(amount: 15, unit: .dollars).format(15), "$15")
        XCTAssertEqual(GroupStake(amount: 1, unit: .points).format(2.5), "2.50 pts")
    }

    // MARK: Sync model

    func testJoinCodeParser() {
        XCTAssertEqual(GroupJoinCodeParser.parse(URL(string: "parbuddy://group/ab12cd")!), "AB12CD")
        XCTAssertEqual(GroupJoinCodeParser.parse(URL(string: "https://parbuddy.ourhootshouse.workers.dev/group/XY34ZT")!), "XY34ZT")
        XCTAssertNil(GroupJoinCodeParser.parse(URL(string: "parbuddy://invite/abc123")!))
        XCTAssertNil(GroupJoinCodeParser.parse(URL(string: "https://evil.example.com/group/abc123")!))
    }

    func testApplyRemoteKeepsPendingLocalEdits() throws {
        var g = makeGroup()
        let pid = g.players[1].id
        g.players[1].scores[1] = 6
        let remotePlayers = g.players.map { p in
            RemoteGroupPlayer(id: p.id.uuidString.lowercased(), userId: nil, name: p.name, teeId: "white", handicap: p.handicap, team: p.team,
                              scores: p.id == pid ? ["1": 4] : [:])
        }
        let remote = RemoteGroup(id: "r1", joinCode: "ABC123", hostUserId: "host", courseName: "Test Course", status: "active", version: 3,
                                 holeOrder: Array(1...18), holes: g.remoteHoles(), players: remotePlayers, games: [], events: nil, updatedAt: "")
        var copy = g
        copy.apply(remote: remote, myUserId: "host", pendingKeys: ["\(pid.uuidString.lowercased()):1"])
        XCTAssertEqual(copy.players[1].scores[1], 6)
        var overwritten = g
        overwritten.apply(remote: remote, myUserId: "host")
        XCTAssertEqual(overwritten.players[1].scores[1], 4)
        XCTAssertEqual(overwritten.joinCode, "ABC123")
        XCTAssertTrue(overwritten.isHost)
    }

    func testSideGameEncodesForWorker() throws {
        var game = SideGame.make(.nassau)
        game.nassauPresses = [NassauPress(segment: .back, startHole: 12)]
        let data = try JSONEncoder().encode([game])
        let decoded = try JSONDecoder().decode([SideGame].self, from: data)
        XCTAssertEqual(decoded, [game])
    }
}
