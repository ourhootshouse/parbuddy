import CoreGraphics
import XCTest
@testable import ParBuddy

final class ShotTracerPhysicsTests: XCTestCase {
    func test3DFlightHasAsymmetricApexAndSteeperDescent() {
        let pts = ShotTracerPhysics.simulate3D(
            speedMS: 60.0,
            launchAngleDeg: 15.5,
            launchDirDeg: 2.0,
            curve: -0.35
        )
        guard let last = pts.last,
              let apex = pts.max(by: { $0.y < $1.y }),
              pts.count >= 15 else {
            return XCTFail("Expected a full 3D trajectory")
        }
        // Carry should be physically realistic for a full golf shot (80m - 260m).
        XCTAssertGreaterThan(last.z, 80)
        XCTAssertLessThan(last.z, 260)
        // Apex should occur past halfway (asymmetric drag/lift profile, ~55% - 68% of carry).
        let apexRatio = apex.z / last.z
        XCTAssertGreaterThan(apexRatio, 0.52)
        XCTAssertLessThan(apexRatio, 0.72)

        // Descent angle should be steeper than launch angle.
        let p0 = pts[0], p1 = pts[1]
        let launchAngle = atan2(p1.y - p0.y, max(p1.z - p0.z, 1e-4))
        let pn0 = pts[pts.count - 2], pn1 = pts[pts.count - 1]
        let descentAngle = atan2(pn0.y - pn1.y, max(pn1.z - pn0.z, 1e-4))
        XCTAssertGreaterThan(descentAngle, launchAngle)
    }

    func testProjectionAnchorsAtBallAndStaysInsideFrame() {
        let ball = TracePoint(x: 0.46, y: 0.72, t: 0)
        let pts = ShotTracerPhysics.simulate3D(speedMS: 60, launchAngleDeg: 16, launchDirDeg: 3.5, curve: -0.45)
        let curve = ShotTracerPhysics.project(pts, ball: ball, horizonY: 0.48, vanishU: 0.52)

        XCTAssertEqual(curve.start.x, ball.x, accuracy: 0.001)
        XCTAssertEqual(curve.start.y, ball.y, accuracy: 0.001)
        XCTAssertLessThan(curve.apex.y, ball.y - 0.15)
        for p in curve.points {
            XCTAssertGreaterThanOrEqual(p.x, 0.0)
            XCTAssertLessThanOrEqual(p.x, 1.0)
            XCTAssertGreaterThanOrEqual(p.y, 0.0)
            XCTAssertLessThanOrEqual(p.y, 1.0)
        }
    }

    func testPhysicsFitPullsTowardLandingAndTrackedPoints() {
        let ball = TracePoint(x: 0.74, y: 0.63, t: 0)
        let landing = TracePoint(x: 0.58, y: 0.46, t: 1)
        let tracked = [
            TracePoint(x: 0.70, y: 0.44, t: 0.35),
            TracePoint(x: 0.66, y: 0.32, t: 0.75),
            TracePoint(x: 0.62, y: 0.25, t: 1.25)
        ]
        let curve = ShotTracerPhysics.fit(
            ball: ball,
            horizonY: 0.46,
            landing: landing,
            trackedPoints: tracked,
            config: ShotShapeConfig(shape: .straight, curveAmount: 0.0, height: .high)
        )
        XCTAssertEqual(curve.start.x, ball.x, accuracy: 0.001)
        XCTAssertEqual(curve.start.y, ball.y, accuracy: 0.001)
        XCTAssertLessThan(abs(curve.end.x - landing.x), 0.15)
        XCTAssertLessThan(curve.apex.y, 0.42)
    }

    func testShotShapeConfigPersistsToUserDefaults() {
        let suite = UserDefaults(suiteName: "parbuddy.test.shape.\(UUID().uuidString)")!
        let saved = ShotShapeConfig(shape: .fade, curveAmount: 0.62, height: .high)
        saved.save(defaults: suite)
        let loaded = ShotShapeConfig.loadSaved(defaults: suite)
        XCTAssertEqual(loaded.shape, .fade)
        XCTAssertEqual(loaded.height, .high)
        XCTAssertEqual(loaded.curveAmount, 0.62, accuracy: 0.001)
    }

    func testStabilizationSmoothingReducesJitterAndPreservesScale() {
        let noisy = [
            StabilizationSample(t: 0.0, offset: TraceOffset(dx: 0.00, dy: 0.00, scale: 1.0)),
            StabilizationSample(t: 0.1, offset: TraceOffset(dx: 0.05, dy: -0.02, scale: 1.1)),
            StabilizationSample(t: 0.2, offset: TraceOffset(dx: 0.01, dy: 0.01, scale: 1.2)),
            StabilizationSample(t: 0.3, offset: TraceOffset(dx: 0.06, dy: -0.01, scale: 1.3)),
            StabilizationSample(t: 0.4, offset: TraceOffset(dx: 0.04, dy: 0.00, scale: 1.4))
        ]
        let smoothed = ShotTracerMath.smoothStabilization(noisy)
        XCTAssertEqual(smoothed.count, noisy.count)
        let mid = ShotTracerMath.offset(at: 0.25, samples: smoothed)
        XCTAssertGreaterThan(mid.scale, 1.1)
        XCTAssertLessThan(mid.scale, 1.4)
    }
}
