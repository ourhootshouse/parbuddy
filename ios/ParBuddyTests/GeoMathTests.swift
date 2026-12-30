import XCTest
@testable import ParBuddy

final class GeoMathTests: XCTestCase {
    func testHaversineYardsKnownShortHop() {
        // ~111.32 m north is about 1 millidegree of latitude ≈ 121.7 yards.
        let a = LatLon(lat: 36.5681, lon: -121.9507)
        let b = LatLon(lat: 36.5691, lon: -121.9507)
        let yards = GeoMath.yards(from: a, to: b)
        XCTAssertGreaterThan(yards, 115)
        XCTAssertLessThan(yards, 130)
    }

    func testYardagesFlagWeakAccuracy() {
        let hole = HoleGeometry(
            number: 1,
            par: 4,
            yards: 380,
            tee: LatLon(lat: 36.5681, lon: -121.9507),
            green: GreenPoints(
                front: LatLon(lat: 36.5700, lon: -121.9507),
                center: LatLon(lat: 36.5702, lon: -121.9507),
                back: LatLon(lat: 36.5704, lon: -121.9507)
            )
        )
        let fix = GeoMath.yardages(
            player: hole.tee,
            hole: hole,
            horizontalAccuracyMeters: 40,
            timestamp: Date()
        )
        XCTAssertTrue(fix.isStale)
        XCTAssertEqual(fix.warning, "Tree cover / weak GPS")
        XCTAssertNotNil(fix.center)
    }

    func testToParFormatting() {
        XCTAssertEqual(GeoMath.formatToPar(0), "E")
        XCTAssertEqual(GeoMath.formatToPar(-2), "-2")
        XCTAssertEqual(GeoMath.formatToPar(3), "+3")
    }
}
