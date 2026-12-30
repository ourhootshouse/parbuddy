import XCTest
@testable import ParBuddy

final class RoundStoreTests: XCTestCase {
    func testActiveRoundSurvivesReload() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = RoundStore(directory: dir)
        let course = CourseDetail(
            id: "demo",
            name: "Test",
            city: nil,
            location: LatLon(lat: 0, lon: 0),
            source: "demo",
            holeCount: 1,
            tees: [TeeSet(id: "white", name: "White", rating: nil, slope: nil)],
            holes: [
                HoleGeometry(
                    number: 1, par: 4, yards: 380,
                    tee: LatLon(lat: 1, lon: 1),
                    green: GreenPoints(
                        front: LatLon(lat: 1.1, lon: 1),
                        center: LatLon(lat: 1.2, lon: 1),
                        back: LatLon(lat: 1.3, lon: 1)
                    )
                ),
            ]
        )
        let round = GolfRound(
            id: UUID(),
            course: course,
            teeId: "white",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            endedAt: nil,
            currentHole: 1,
            scores: [HoleScore(hole: 1, strokes: 4, putts: 2, fairway: .hit, gir: .hit)],
            clips: []
        )
        store.saveActiveRound(round)

        let reloaded = RoundStore(directory: dir)
        let loaded = reloaded.loadActiveRound()
        XCTAssertEqual(loaded?.id, round.id)
        XCTAssertEqual(loaded?.scores.first?.strokes, 4)
        XCTAssertEqual(loaded?.course.name, "Test")
    }
}
