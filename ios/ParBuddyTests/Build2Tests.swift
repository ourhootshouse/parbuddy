import XCTest
@testable import ParBuddy

final class Build2Tests: XCTestCase {
    func testTargetSplitYardsAndMeters() {
        let player = LatLon(lat: 40.880000, lon: -73.996000)
        let waypoint = LatLon(lat: 40.881200, lon: -73.996000)
        let pin = LatLon(lat: 40.882400, lon: -73.996000)

        let yards = GeoMath.targetSplit(player: player, waypoint: waypoint, pin: pin, unit: .yards)
        let meters = GeoMath.targetSplit(player: player, waypoint: waypoint, pin: pin, unit: .meters)

        XCTAssertEqual(yards.unit, .yards)
        XCTAssertEqual(meters.unit, .meters)
        XCTAssertGreaterThan(yards.playerToWaypoint, 120)
        XCTAssertLessThan(yards.playerToWaypoint, 160)
        XCTAssertGreaterThan(yards.waypointToPin, 120)
        XCTAssertLessThan(yards.waypointToPin, 160)
        XCTAssertEqual(meters.playerToWaypoint, GeoMath.meters(from: player, to: waypoint))
        XCTAssertEqual(meters.waypointToPin, GeoMath.meters(from: waypoint, to: pin))
        XCTAssertEqual(
            yards.playerToWaypoint,
            GeoMath.yards(from: player, to: waypoint)
        )
        XCTAssertNotEqual(yards.playerToWaypoint, meters.playerToWaypoint)
    }

    func testFrontNineBackNineAndCustomStart() {
        let course = eighteenHoleCourse()

        let eighteen = RoundSetup.holeOrder(course: course, length: .eighteen, startingHole: 1)
        XCTAssertEqual(eighteen, Array(1...18))

        let front = RoundSetup.holeOrder(course: course, length: .frontNine, startingHole: 1)
        XCTAssertEqual(front, Array(1...9))
        XCTAssertEqual(RoundSetup.resolvedStartingHole(length: .frontNine, startingHole: 7, course: course), 1)

        let back = RoundSetup.holeOrder(course: course, length: .backNine, startingHole: 1)
        XCTAssertEqual(back, Array(10...18))
        XCTAssertEqual(RoundSetup.resolvedStartingHole(length: .backNine, startingHole: 1, course: course), 10)

        let shotgun = RoundSetup.holeOrder(course: course, length: .custom, startingHole: 10)
        XCTAssertEqual(shotgun.first, 10)
        XCTAssertEqual(shotgun, Array(10...18) + Array(1...9))
        XCTAssertEqual(shotgun.count, 18)
    }

    @MainActor
    func testStartRoundHonorsBackNine() {
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: MockGlassesBridge())
        session.startRound(
            course: eighteenHoleCourse(),
            setup: RoundSetup(teeId: "white", length: .backNine, startingHole: 10)
        )
        XCTAssertEqual(session.round?.currentHole, 10)
        XCTAssertEqual(session.round?.playedHoles, Array(10...18))
        session.stepHole(1)
        XCTAssertEqual(session.round?.currentHole, 11)
        session.finishRound()
    }

    func testHistorySummaryPuttsGirFir() {
        let course = eighteenHoleCourse()
        var scores: [HoleScore] = []
        for hole in course.holes {
            scores.append(
                HoleScore(
                    hole: hole.number,
                    strokes: hole.par,
                    putts: hole.number <= 9 ? 2 : 1,
                    fairway: hole.par >= 4 ? (hole.number.isMultiple(of: 2) ? .hit : .left) : nil,
                    gir: hole.number <= 12 ? .hit : .miss
                )
            )
        }
        let round = GolfRound(
            id: UUID(),
            course: course,
            teeId: "white",
            startedAt: Date(),
            endedAt: Date(),
            currentHole: 18,
            scores: scores,
            clips: [],
            holeOrder: Array(1...18),
            settings: RoundSettings()
        )
        let stats = ScoreMath.summary(for: round)
        XCTAssertEqual(stats.holesPlayed, 18)
        XCTAssertEqual(stats.strokes, course.holes.map(\.par).reduce(0, +))
        XCTAssertEqual(stats.toPar, 0)
        XCTAssertEqual(stats.putts, 9 * 2 + 9 * 1)
        XCTAssertEqual(stats.girPercent, 67) // 12 hits / 18
        // FIR eligible: par 4/5 holes. Course uses par 4 on every hole.
        XCTAssertEqual(stats.firPercent, 50)
    }

    private func eighteenHoleCourse() -> CourseDetail {
        let holes = (1...18).map { number in
            HoleGeometry(
                number: number,
                par: 4,
                yards: 380,
                tee: LatLon(lat: 40.0 + Double(number) * 0.001, lon: -74.0),
                green: GreenPoints(
                    front: LatLon(lat: 40.002 + Double(number) * 0.001, lon: -74.0),
                    center: LatLon(lat: 40.0022 + Double(number) * 0.001, lon: -74.0),
                    back: LatLon(lat: 40.0024 + Double(number) * 0.001, lon: -74.0)
                )
            )
        }
        return CourseDetail(
            id: "test-18",
            name: "Test 18",
            city: "Test",
            location: LatLon(lat: 40, lon: -74),
            source: "demo",
            holeCount: 18,
            tees: [TeeSet(id: "white", name: "White", rating: nil, slope: nil)],
            holes: holes
        )
    }
}
