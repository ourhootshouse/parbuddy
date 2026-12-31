import XCTest
@testable import ParBuddy

final class SmartYardagesTests: XCTestCase {

    // MARK: - Plays-Like Math

    func testPlaysLikeUphillAddsDistanceAndDownhillSubtracts() {
        let uphill = PlaysLikeMath.calculate(
            actualDistance: 150,
            shotBearingDegrees: 0,
            playerElevationMeters: 100,
            greenElevationMeters: 109.144, // +10 yd uphill
            windSpeedMph: 0,
            windFromDegrees: 0,
            temperatureF: 70,
            unit: .yards
        )
        XCTAssertEqual(uphill.elevationDelta, 11)
        XCTAssertEqual(uphill.playsLikeDistance, 161)
        XCTAssertTrue(uphill.breakdownText.contains("↑ +11 elev"))

        let downhill = PlaysLikeMath.calculate(
            actualDistance: 150,
            shotBearingDegrees: 0,
            playerElevationMeters: 109.144,
            greenElevationMeters: 100, // -10 yd downhill
            windSpeedMph: 0,
            windFromDegrees: 0,
            temperatureF: 70,
            unit: .yards
        )
        XCTAssertEqual(downhill.elevationDelta, -9)
        XCTAssertEqual(downhill.playsLikeDistance, 141)
    }

    func testPlaysLikeHeadwindHurtsMoreThanTailwindHelps() {
        let headwind = PlaysLikeMath.calculate(
            actualDistance: 160,
            shotBearingDegrees: 0,
            playerElevationMeters: nil,
            greenElevationMeters: nil,
            windSpeedMph: 10,
            windFromDegrees: 0,
            temperatureF: 70
        )
        XCTAssertEqual(headwind.windDelta, 16)

        let tailwind = PlaysLikeMath.calculate(
            actualDistance: 160,
            shotBearingDegrees: 0,
            playerElevationMeters: nil,
            greenElevationMeters: nil,
            windSpeedMph: 10,
            windFromDegrees: 180,
            temperatureF: 70
        )
        XCTAssertEqual(tailwind.windDelta, -8)

        let crosswind = PlaysLikeMath.calculate(
            actualDistance: 160,
            shotBearingDegrees: 0,
            playerElevationMeters: nil,
            greenElevationMeters: nil,
            windSpeedMph: 12,
            windFromDegrees: 90,
            temperatureF: 70
        )
        XCTAssertEqual(crosswind.windDelta, 0)
    }

    func testPlaysLikeTemperatureColdPlaysLongerWarmPlaysShorter() {
        let cold = PlaysLikeMath.calculate(
            actualDistance: 200,
            shotBearingDegrees: 0,
            playerElevationMeters: nil,
            greenElevationMeters: nil,
            windSpeedMph: 0,
            windFromDegrees: 0,
            temperatureF: 50
        )
        XCTAssertEqual(cold.temperatureDelta, 4)

        let warm = PlaysLikeMath.calculate(
            actualDistance: 200,
            shotBearingDegrees: 0,
            playerElevationMeters: nil,
            greenElevationMeters: nil,
            windSpeedMph: 0,
            windFromDegrees: 0,
            temperatureF: 90
        )
        XCTAssertEqual(warm.temperatureDelta, -4)
    }

    // MARK: - WHS Handicap & Stats

    func testWHSDifferentialAndSlidingTable() {
        let diff = HandicapMath.differential(score: 85, courseRating: 71.5, slope: 128)
        XCTAssertEqual(diff, 11.918, accuracy: 0.01)

        let tooFew = HandicapMath.estimateIndex(differentials: [12.0, 14.0])
        XCTAssertNil(tooFew.index)

        let three = HandicapMath.estimateIndex(differentials: [15.0, 12.0, 18.0])
        XCTAssertEqual(three.index, 10.0)
        XCTAssertEqual(three.roundsUsed, 1)

        let twenty = (1...20).map { Double($0) }
        let est20 = HandicapMath.estimateIndex(differentials: twenty)
        XCTAssertEqual(est20.index, 4.5)
        XCTAssertEqual(est20.roundsUsed, 8)
        XCTAssertTrue(est20.note.contains("Estimate"))
    }

    func testStrokesLostSumsToAverageOverPar() {
        let breakdown = HandicapMath.estimateStrokesLost(
            averageToPar: 12.0,
            firPercent: 45,
            girPercent: 33,
            puttsPerRound: 34,
            scramblingPercent: 25,
            penaltiesPerRound: 1.5
        )
        XCTAssertNotNil(breakdown)
        if let breakdown {
            XCTAssertEqual(breakdown.total, 12.0, accuracy: 0.25)
            XCTAssertGreaterThan(breakdown.approach, 0)
            XCTAssertGreaterThan(breakdown.putting, 0)
        }
    }

    // MARK: - Hazard Distance Geometry & Layups

    func testHazardFrontAndCarryAlongHoleLine() {
        let player = LatLon(lat: 36.5680, lon: -121.9500)
        let pin = LatLon(lat: 36.5709, lon: -121.9500)

        let bunkerAhead = CourseHazard(
            id: "b1",
            kind: .bunker,
            name: "Fairway Bunker",
            center: LatLon(lat: 36.56955, lon: -121.9500),
            polygon: [
                LatLon(lat: 36.56945, lon: -121.95005),
                LatLon(lat: 36.56965, lon: -121.94995),
            ]
        )

        let waterOffLine = CourseHazard(
            id: "w-far",
            kind: .water,
            name: "Far Pond",
            center: LatLon(lat: 36.5695, lon: -121.9480),
            polygon: []
        )

        let bunkerBehind = CourseHazard(
            id: "b-behind",
            kind: .bunker,
            name: "Behind",
            center: LatLon(lat: 36.5675, lon: -121.9500),
            polygon: []
        )

        let callouts = HazardMath.callouts(
            hazards: [bunkerAhead, waterOffLine, bunkerBehind],
            player: player,
            pin: pin,
            unit: .yards
        )
        XCTAssertEqual(callouts.count, 1)
        XCTAssertEqual(callouts[0].hazard.id, "b1")
        XCTAssertGreaterThan(callouts[0].carryDistance, callouts[0].frontDistance)
        XCTAssertTrue((170...185).contains(callouts[0].frontDistance))
        XCTAssertTrue((190...210).contains(callouts[0].carryDistance))

        let layups = HazardMath.layups(player: player, pin: pin, unit: .yards, leaves: [100, 150])
        XCTAssertEqual(layups.count, 2)
        XCTAssertEqual(layups[0].leaveDistance, 100)
        XCTAssertEqual(layups[1].leaveDistance, 150)
        XCTAssertGreaterThan(layups[0].hitDistance, layups[1].hitDistance)
    }

    // MARK: - Club Averages & Recommendations

    func testClubAveragesLearnAfterThreeShotsAndRecommendClub() {
        let clubs = GolfClub.standardBag
        let roundId = UUID()
        let start = LatLon(lat: 36.568, lon: -121.950)

        let shots = [160, 165, 168, 167].map { yds in
            TrackedShot(
                id: UUID(),
                roundId: roundId,
                hole: 1,
                clubId: "7i",
                clubName: "7 Iron",
                clubShortName: "7i",
                start: start,
                end: nil,
                distanceYards: yds,
                timestamp: Date()
            )
        }

        let stats = ClubAnalytics.stats(clubs: clubs, shots: shots)
        let sevenIron = stats.first(where: { $0.club.id == "7i" })
        XCTAssertNotNil(sevenIron)
        XCTAssertEqual(sevenIron?.sampleCount, 4)
        XCTAssertTrue(sevenIron?.isLearned == true)
        XCTAssertEqual(sevenIron?.effectiveCarryYards, 165)

        let rec = ClubAnalytics.recommend(playsLikeDistance: 164, unit: .yards, clubStats: stats)
        XCTAssertNotNil(rec)
        XCTAssertEqual(rec?.primary.effectiveCarryYards, 165)
    }
}
