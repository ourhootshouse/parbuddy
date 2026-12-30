import XCTest
@testable import ParBuddy

@MainActor
final class ScorePromptBinderTests: XCTestCase {
    func testAutoAdvanceBindsPromptToCompletedParFour() {
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: MockGlassesBridge())
        session.startRound(course: twoHoleCourse(), teeId: "white")

        XCTAssertNil(session.score(for: 1))
        session.applyAutoAdvance(to: 2)

        XCTAssertEqual(session.round?.currentHole, 2)
        XCTAssertEqual(session.pendingScoreHole, 1)
        XCTAssertEqual(session.pendingScore, 4)

        session.confirmScore()

        XCTAssertEqual(session.score(for: 1), 4)
        XCTAssertNil(session.score(for: 2))
        XCTAssertNil(session.pendingScoreHole)
        XCTAssertEqual(session.stepperValue, 3)
        XCTAssertEqual(session.round?.currentHole, 2)
    }

    func testGlassesSwipeAdjustsCompletedHoleOnly() {
        let glasses = MockGlassesBridge()
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: glasses)
        session.startRound(course: twoHoleCourse(), teeId: "white")
        session.applyAutoAdvance(to: 2)

        glasses.simulateSwipeUp()
        XCTAssertEqual(session.pendingScoreHole, 1)
        XCTAssertEqual(session.pendingScore, 5)

        glasses.simulateConfirm()
        XCTAssertEqual(session.score(for: 1), 5)
        XCTAssertNil(session.score(for: 2))
        XCTAssertEqual(session.stepperValue, 3)
    }

    private func twoHoleCourse() -> CourseDetail {
        CourseDetail(
            id: "test",
            name: "Test",
            city: nil,
            location: LatLon(lat: 0, lon: 0),
            source: "demo",
            holeCount: 2,
            tees: [TeeSet(id: "white", name: "White", rating: nil, slope: nil)],
            holes: [
                HoleGeometry(
                    number: 1, par: 4, yards: 380,
                    tee: LatLon(lat: 1, lon: 1),
                    green: GreenPoints(front: LatLon(lat: 1.1, lon: 1), center: LatLon(lat: 1.2, lon: 1), back: LatLon(lat: 1.3, lon: 1))
                ),
                HoleGeometry(
                    number: 2, par: 3, yards: 160,
                    tee: LatLon(lat: 1.4, lon: 1),
                    green: GreenPoints(front: LatLon(lat: 1.5, lon: 1), center: LatLon(lat: 1.6, lon: 1), back: LatLon(lat: 1.7, lon: 1))
                ),
            ]
        )
    }
}
