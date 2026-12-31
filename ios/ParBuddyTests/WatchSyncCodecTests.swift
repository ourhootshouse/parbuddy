import XCTest
@testable import ParBuddy

final class WatchSyncCodecTests: XCTestCase {
    func testEncodeDecodeWatchRoundState() throws {
        let state = WatchRoundState(
            roundId: "round-123",
            courseId: "demo-overpeck",
            courseName: "Overpeck Golf Course",
            currentHole: 7,
            totalHoles: 18,
            unit: "yards",
            phoneFront: 141,
            phoneCenter: 152,
            phoneBack: 168,
            phoneGpsTimestamp: Date(timeIntervalSince1970: 1_700_000_000),
            holes: [
                WatchHoleData(
                    number: 7,
                    par: 4,
                    yards: 398,
                    teeLat: 40.8730,
                    teeLon: -74.0010,
                    frontLat: 40.8760,
                    frontLon: -74.0010,
                    centerLat: 40.8762,
                    centerLon: -74.0010,
                    backLat: 40.8764,
                    backLon: -74.0010
                ),
            ],
            scores: [
                WatchHoleScore(hole: 6, strokes: 4, putts: 2),
            ],
            toPar: -1,
            holesPlayed: 6,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_010)
        )

        let dict = try WatchSyncCodec.encodeState(state)
        let decoded = try WatchSyncCodec.decodeState(from: dict)
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.toParText, "-1")
        XCTAssertEqual(decoded.unitAbbreviation, "yd")
    }

    func testEncodeDecodeWatchCommands() throws {
        let commands: [WatchCommand] = [
            .saveScore(roundId: "r-1", hole: 7, strokes: 5, putts: 2),
            .saveScore(roundId: "r-1", hole: 8, strokes: 3, putts: nil),
            .changeHole(roundId: "r-1", hole: 9),
            .requestSync,
        ]

        for command in commands {
            let dict = try WatchSyncCodec.encodeCommand(command)
            let decoded = try WatchSyncCodec.decodeCommand(from: dict)
            XCTAssertEqual(decoded, command)
        }
    }

    func testRoundClearedSignal() {
        let cleared = WatchSyncCodec.encodeRoundCleared()
        XCTAssertTrue(WatchSyncCodec.isRoundCleared(cleared))
        XCTAssertThrowsError(try WatchSyncCodec.decodeState(from: cleared))
    }

    func testWatchGeoMathYardagesAndAutoAdvance() {
        let hole1 = WatchHoleData(
            number: 1, par: 4, yards: 390,
            teeLat: 40.8730, teeLon: -74.0010,
            frontLat: 40.8760, frontLon: -74.0010,
            centerLat: 40.8762, centerLon: -74.0010,
            backLat: 40.8764, backLon: -74.0010
        )
        let hole2 = WatchHoleData(
            number: 2, par: 3, yards: 165,
            teeLat: 40.8770, teeLon: -74.0010,
            frontLat: 40.8784, frontLon: -74.0010,
            centerLat: 40.8785, centerLon: -74.0010,
            backLat: 40.8786, backLon: -74.0010
        )

        let yardages = WatchGeoMath.yardages(
            playerLat: 40.8750,
            playerLon: -74.0010,
            hole: hole1,
            meters: false
        )
        XCTAssertLessThan(yardages.front, yardages.center)
        XCTAssertLessThan(yardages.center, yardages.back)
        XCTAssertEqual(yardages.source, "Watch GPS")

        // Standing right on hole 2 tee (> 85m from hole 1 green) triggers auto-advance
        let suggested = WatchGeoMath.suggestedAutoAdvance(
            playerLat: 40.8770,
            playerLon: -74.0010,
            currentHole: hole1,
            nextHole: hole2
        )
        XCTAssertEqual(suggested, 2)

        // Standing on hole 1 fairway does not trigger auto-advance
        let noAdvance = WatchGeoMath.suggestedAutoAdvance(
            playerLat: 40.8750,
            playerLon: -74.0010,
            currentHole: hole1,
            nextHole: hole2
        )
        XCTAssertNil(noAdvance)
    }

    func testHandicapEstimatorAndWidgetSnapshotRoundTrip() throws {
        let hcp = HandicapEstimator.estimate(from: [
            HandicapRoundInput(strokes: 82, par: 72, rating: 71.0, slope: 120, holesPlayed: 18),
            HandicapRoundInput(strokes: 85, par: 72, rating: 71.0, slope: 120, holesPlayed: 18),
        ])
        XCTAssertNotNil(hcp)
        XCTAssertEqual(hcp ?? 0, 10.4, accuracy: 0.2)

        let snapshot = ParBuddyWidgetSnapshot(
            activeRound: nil,
            lastRound: LastRoundWidgetSnapshot(
                courseName: "Overpeck",
                playedAt: Date(timeIntervalSince1970: 1_700_000_000),
                strokes: 82,
                par: 72,
                toPar: 10,
                holesPlayed: 18,
                putts: 32
            ),
            handicapEstimate: hcp,
            roundsCount: 2,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        SharedSnapshotStore.save(snapshot, useKeychain: false)
        let loaded = SharedSnapshotStore.load(useKeychain: false)
        XCTAssertEqual(loaded, snapshot)
    }
}
