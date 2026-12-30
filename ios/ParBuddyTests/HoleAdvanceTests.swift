import XCTest
@testable import ParBuddy

final class HoleAdvanceTests: XCTestCase {
    private func holes() -> [HoleGeometry] {
        [
            HoleGeometry(
                number: 1, par: 4, yards: 380,
                tee: LatLon(lat: 36.5600, lon: -121.9500),
                green: GreenPoints(
                    front: LatLon(lat: 36.5630, lon: -121.9500),
                    center: LatLon(lat: 36.5632, lon: -121.9500),
                    back: LatLon(lat: 36.5634, lon: -121.9500)
                )
            ),
            HoleGeometry(
                number: 2, par: 5, yards: 510,
                tee: LatLon(lat: 36.5638, lon: -121.9500),
                green: GreenPoints(
                    front: LatLon(lat: 36.5670, lon: -121.9500),
                    center: LatLon(lat: 36.5672, lon: -121.9500),
                    back: LatLon(lat: 36.5674, lon: -121.9500)
                )
            ),
        ]
    }

    func testSingleNoisySpikeDoesNotAdvance() {
        var engine = HoleAdvanceEngine(currentHole: 1, holeCount: 2)
        let spike = GPSSample(
            coordinate: LatLon(lat: 36.5638, lon: -121.9500),
            horizontalAccuracyMeters: 5,
            timestamp: Date()
        )
        XCTAssertNil(engine.ingest(spike, holes: holes()))
        XCTAssertEqual(engine.currentHole, 1)
    }

    func testLeaveGreenThenDwellAdvances() {
        var engine = HoleAdvanceEngine(currentHole: 1, holeCount: 2)
        engine.dwellSeconds = 6
        let start = Date()
        let leftGreen = GPSSample(
            coordinate: LatLon(lat: 36.5620, lon: -121.9500),
            horizontalAccuracyMeters: 4,
            timestamp: start
        )
        // Force leave-green by standing well off the green after being near it.
        _ = engine.ingest(
            GPSSample(coordinate: LatLon(lat: 36.5632, lon: -121.9500), horizontalAccuracyMeters: 4, timestamp: start),
            holes: holes()
        )
        _ = engine.ingest(leftGreen, holes: holes())
        XCTAssertTrue(engine.leftGreen)

        var advanced: Int?
        for i in 0..<4 {
            let sample = GPSSample(
                coordinate: LatLon(lat: 36.5638, lon: -121.9500),
                horizontalAccuracyMeters: 4,
                timestamp: start.addingTimeInterval(Double(i) * 2.5)
            )
            if let hole = engine.ingest(sample, holes: holes()) {
                advanced = hole
            }
        }
        XCTAssertEqual(advanced, 2)
        XCTAssertEqual(engine.currentHole, 2)
    }

    func testManualOverrideWins() {
        var engine = HoleAdvanceEngine(currentHole: 1, holeCount: 18)
        engine.manualOverride(to: 7)
        XCTAssertEqual(engine.currentHole, 7)
    }
}
