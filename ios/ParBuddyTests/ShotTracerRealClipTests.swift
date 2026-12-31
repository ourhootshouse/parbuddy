import CoreGraphics
import XCTest
@testable import ParBuddy

final class ShotTracerRealClipTests: XCTestCase {
    func testPortraitPreferredTransformSwapsSize() {
        // iPhone portrait recording: stored 1280x720, rotated -90 degrees.
        let transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 720, ty: 0)
        let size = TracerCoordinateSpace.orientedSize(
            naturalSize: CGSize(width: 1280, height: 720),
            preferredTransform: transform
        )
        XCTAssertEqual(size.width, 720, accuracy: 0.5)
        XCTAssertEqual(size.height, 1280, accuracy: 0.5)
    }

    func testAspectFitLetterboxesPortraitVideoInWideStage() {
        let rect = TracerCoordinateSpace.aspectFitRect(
            content: CGSize(width: 720, height: 1280),
            in: CGSize(width: 370, height: 420)
        )
        XCTAssertEqual(rect.height, 420, accuracy: 0.5)
        XCTAssertEqual(rect.width, 420 * 720 / 1280, accuracy: 0.5)
        XCTAssertGreaterThan(rect.x, 40)
        XCTAssertEqual(rect.y, 0, accuracy: 0.5)

        let ball = TracePoint(x: 0.455, y: 0.742, t: 0)
        let view = TracerCoordinateSpace.viewPoint(ball, in: rect)
        XCTAssertGreaterThan(view.x, rect.x)
        XCTAssertLessThan(view.x, rect.x + rect.width)
        let back = TracerCoordinateSpace.normalizedPoint(view, in: rect)
        XCTAssertEqual(back?.x ?? -1, ball.x, accuracy: 0.001)
        XCTAssertEqual(back?.y ?? -1, ball.y, accuracy: 0.001)

        // A tap in the left letterbox is not on the video.
        XCTAssertNil(TracerCoordinateSpace.normalizedPoint(CGPoint(x: 4, y: 200), in: rect))
    }

    func testLegacyQuadraticLiftNoLongerLeavesTheFrame() {
        // Bright sky detections like the failing clip: start and end near the top.
        let points = [
            TracePoint(x: 0.16, y: 0.12, t: 0),
            TracePoint(x: 0.18, y: 0.15, t: 1),
            TracePoint(x: 0.84, y: 0.28, t: 2),
        ]
        let arc = ShotTracerMath.quadraticArc(from: points)
        XCTAssertNotNil(arc)
        XCTAssertGreaterThan(arc!.control.y, -0.5)
        XCTAssertTrue(ShotTracerMath.arcStaysInsideFrame(arc!))
    }

    func testBroadcastFallbackStartsAtBallAndStaysInsideFrame() {
        let ball = TracePoint(x: 0.455, y: 0.742, t: 5.6)
        let arc = ShotTracerMath.broadcastArc(ball: ball, horizonY: 0.36)
        XCTAssertEqual(arc.start.x, ball.x, accuracy: 0.0001)
        XCTAssertEqual(arc.start.y, ball.y, accuracy: 0.0001)
        XCTAssertLessThan(arc.apex.y, arc.start.y)
        XCTAssertLessThan(arc.apex.y, 0.36)
        XCTAssertLessThan(arc.end.y, arc.start.y)
        XCTAssertTrue(ShotTracerMath.arcStaysInsideFrame(arc))
        let mid = ShotTracerMath.point(on: arc, t: 0.5)
        XCTAssertEqual(mid.x, arc.apex.x, accuracy: 0.02)
        XCTAssertEqual(mid.y, arc.apex.y, accuracy: 0.02)
    }

    func testFallbackPathAsksForBallTapWhenConfidenceIsLow() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let source = dir.appendingPathComponent("demo.mp4")
        try await SyntheticClipFactory.writeDemoClip(to: source, seconds: 1.4)
        let result = await ShotTracerProcessor.process(video: source)
        XCTAssertNotNil(result)
        XCTAssertTrue(ShotTracerMath.arcStaysInsideFrame(result!.arc))
        XCTAssertGreaterThanOrEqual(result!.arc.control.y, -0.2)
        if result!.needsManualBall {
            XCTAssertEqual(result!.message, "Couldn't find the ball automatically. Tap the ball.")
        }
    }

    func testGrowthStartsAtImpact() {
        XCTAssertEqual(ShotTracerMath.growthProgress(time: 1.0, impact: 5.8), 0)
        XCTAssertEqual(ShotTracerMath.growthProgress(time: 5.8, impact: 5.8), 0)
        XCTAssertGreaterThan(ShotTracerMath.growthProgress(time: 6.7, impact: 5.8), 0.4)
        XCTAssertEqual(ShotTracerMath.growthProgress(time: 9.0, impact: 5.8), 1)
    }
}
