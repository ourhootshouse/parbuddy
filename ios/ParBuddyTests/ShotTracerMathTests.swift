import XCTest
@testable import ParBuddy

final class ShotTracerMathTests: XCTestCase {
    func testSmoothingReducesJitter() {
        let noisy = [
            TracePoint(x: 0.10, y: 0.80, t: 0),
            TracePoint(x: 0.40, y: 0.20, t: 1),
            TracePoint(x: 0.42, y: 0.55, t: 2),
            TracePoint(x: 0.70, y: 0.75, t: 3),
        ]
        let smoothed = ShotTracerMath.smooth(noisy, window: 1)
        XCTAssertEqual(smoothed.count, noisy.count)
        XCTAssertLessThan(abs(smoothed[2].y - 0.55), abs(0.20 - 0.55))
    }

    func testQuadraticArcAndManualSeeds() {
        let points = [
            TracePoint(x: 0.1, y: 0.8, t: 0),
            TracePoint(x: 0.3, y: 0.4, t: 1),
            TracePoint(x: 0.5, y: 0.25, t: 2),
            TracePoint(x: 0.8, y: 0.7, t: 3),
        ]
        let arc = ShotTracerMath.quadraticArc(from: points)
        XCTAssertNotNil(arc)
        let mid = ShotTracerMath.point(on: arc!, t: 0.5)
        XCTAssertGreaterThan(mid.x, 0.1)
        XCTAssertLessThan(mid.x, 0.8)

        let manual = ShotTracerMath.arcFromManualSeeds(
            launch: points[0],
            apex: points[2],
            landing: points[3]
        )
        XCTAssertEqual(manual.apex.y, 0.25, accuracy: 0.0001)
    }
}
