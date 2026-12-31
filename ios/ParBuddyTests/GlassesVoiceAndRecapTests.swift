import XCTest
@testable import ParBuddy

final class GlassesVoiceAndRecapTests: XCTestCase {

    // MARK: - Voice Command Parsing & Wake Phrase

    func testWakePhraseDetectionAndStripping() {
        let m1 = WakePhraseDetector.detect(in: "ParBuddy log a five")
        XCTAssertTrue(m1.triggered)
        XCTAssertEqual(m1.remainder, "log a five")

        let m2 = WakePhraseDetector.detect(in: "Hey Par Buddy, two putts")
        XCTAssertTrue(m2.triggered)
        XCTAssertEqual(m2.remainder, "two putts")

        let m3 = WakePhraseDetector.detect(in: "log a five")
        XCTAssertFalse(m3.triggered)
        XCTAssertEqual(m3.remainder, "log a five")
    }

    func testVoiceCommandParserRequiresWakePhraseWhenRequested() {
        XCTAssertNil(VoiceCommandParser.parse("log a five", requireWakePhrase: true))
        XCTAssertEqual(
            VoiceCommandParser.parse("ParBuddy log a five", requireWakePhrase: true),
            .logScore(5)
        )
    }

    func testVoiceCommandParserScoreAndRelativeTerms() {
        XCTAssertEqual(VoiceCommandParser.parse("log a five"), .logScore(5))
        XCTAssertEqual(VoiceCommandParser.parse("log 4"), .logScore(4))
        XCTAssertEqual(VoiceCommandParser.parse("I made par"), .logRelativeScore(.par))
        XCTAssertEqual(VoiceCommandParser.parse("I made birdie"), .logRelativeScore(.birdie))
        XCTAssertEqual(VoiceCommandParser.parse("made bogey"), .logRelativeScore(.bogey))
        XCTAssertEqual(VoiceCommandParser.parse("double bogey"), .logRelativeScore(.doubleBogey))
        XCTAssertEqual(VoiceCommandParser.parse("eagle"), .logRelativeScore(.eagle))
        XCTAssertEqual(VoiceCommandParser.parse("hole in one"), .logRelativeScore(.holeInOne))

        XCTAssertEqual(RelativeScoreTerm.birdie.strokes(forPar: 4), 3)
        XCTAssertEqual(RelativeScoreTerm.par.strokes(forPar: 5), 5)
        XCTAssertEqual(RelativeScoreTerm.bogey.strokes(forPar: 3), 4)
        XCTAssertEqual(RelativeScoreTerm.holeInOne.strokes(forPar: 3), 1)
    }

    func testVoiceCommandParserPuttsFairwayAndGIR() {
        XCTAssertEqual(VoiceCommandParser.parse("two putts"), .logPutts(2))
        XCTAssertEqual(VoiceCommandParser.parse("1 putt"), .logPutts(1))
        XCTAssertEqual(VoiceCommandParser.parse("three putts"), .logPutts(3))
        XCTAssertEqual(VoiceCommandParser.parse("fairway hit"), .logFairway(.hit))
        XCTAssertEqual(VoiceCommandParser.parse("fairway missed left"), .logFairway(.left))
        XCTAssertEqual(VoiceCommandParser.parse("missed right"), .logFairway(.right))
        XCTAssertEqual(VoiceCommandParser.parse("green hit"), .logGir(.hit))
        XCTAssertEqual(VoiceCommandParser.parse("green missed"), .logGir(.miss))
    }

    func testVoiceCommandParserNavigationYardageClubRecordUndo() {
        XCTAssertEqual(VoiceCommandParser.parse("next hole"), .nextHole)
        XCTAssertEqual(VoiceCommandParser.parse("previous hole"), .previousHole)
        XCTAssertEqual(VoiceCommandParser.parse("what's my yardage"), .speakYardage)
        XCTAssertEqual(VoiceCommandParser.parse("mark shot with 7 iron"), .markShot(club: "7i"))
        XCTAssertEqual(VoiceCommandParser.parse("mark shot with driver"), .markShot(club: "Driver"))
        XCTAssertEqual(VoiceCommandParser.parse("mark shot with pitching wedge"), .markShot(club: "PW"))
        XCTAssertEqual(VoiceCommandParser.parse("record"), .recordClip)
        XCTAssertEqual(VoiceCommandParser.parse("record shot"), .recordClip)
        XCTAssertEqual(VoiceCommandParser.parse("undo"), .undo)
        XCTAssertNil(VoiceCommandParser.parse("nice weather out here today"))
    }

    // MARK: - Hole Auto-Advance Logic

    func testHoleAutoAdvanceLeavesGreenAndDwellsAtNextTee() {
        let holes = [
            HoleGeometry(
                number: 1, par: 4, yards: 380,
                tee: LatLon(lat: 40.7000, lon: -74.0000),
                green: GreenPoints(
                    front: LatLon(lat: 40.7030, lon: -74.0000),
                    center: LatLon(lat: 40.7032, lon: -74.0000),
                    back: LatLon(lat: 40.7034, lon: -74.0000)
                )
            ),
            HoleGeometry(
                number: 2, par: 3, yards: 165,
                tee: LatLon(lat: 40.7040, lon: -74.0000),
                green: GreenPoints(
                    front: LatLon(lat: 40.7054, lon: -74.0000),
                    center: LatLon(lat: 40.7055, lon: -74.0000),
                    back: LatLon(lat: 40.7056, lon: -74.0000)
                )
            ),
        ]

        var engine = HoleAdvanceEngine(currentHole: 1, holeCount: 2, holeOrder: [1, 2])
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // On hole 1 green — should not advance
        XCTAssertNil(engine.ingest(GPSSample(coordinate: holes[0].green.center, horizontalAccuracyMeters: 5, timestamp: t0), holes: holes))
        XCTAssertFalse(engine.leftGreen)

        // Walk to hole 2 tee (~89m away from hole 1 green)
        let nearTee2 = holes[1].tee
        XCTAssertNil(engine.ingest(GPSSample(coordinate: nearTee2, horizontalAccuracyMeters: 5, timestamp: t0.addingTimeInterval(10)), holes: holes))
        XCTAssertTrue(engine.leftGreen)
        XCTAssertNil(engine.ingest(GPSSample(coordinate: nearTee2, horizontalAccuracyMeters: 5, timestamp: t0.addingTimeInterval(13)), holes: holes))

        // 3rd fix with >= 6s dwell advances to hole 2
        let advanced = engine.ingest(GPSSample(coordinate: nearTee2, horizontalAccuracyMeters: 5, timestamp: t0.addingTimeInterval(17)), holes: holes)
        XCTAssertEqual(advanced, 2)
        XCTAssertEqual(engine.currentHole, 2)
    }

    func testHoleAutoAdvanceRejectsNoisyGPS() {
        let holes = [
            HoleGeometry(
                number: 1, par: 4, yards: 380,
                tee: LatLon(lat: 40.7000, lon: -74.0000),
                green: GreenPoints(
                    front: LatLon(lat: 40.7030, lon: -74.0000),
                    center: LatLon(lat: 40.7032, lon: -74.0000),
                    back: LatLon(lat: 40.7034, lon: -74.0000)
                )
            ),
            HoleGeometry(
                number: 2, par: 3, yards: 165,
                tee: LatLon(lat: 40.7040, lon: -74.0000),
                green: GreenPoints(
                    front: LatLon(lat: 40.7054, lon: -74.0000),
                    center: LatLon(lat: 40.7055, lon: -74.0000),
                    back: LatLon(lat: 40.7056, lon: -74.0000)
                )
            ),
        ]
        var engine = HoleAdvanceEngine(currentHole: 1, holeCount: 2, holeOrder: [1, 2])
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // Bad accuracy (> 25m) is ignored
        for i in 0..<5 {
            let res = engine.ingest(
                GPSSample(coordinate: holes[1].tee, horizontalAccuracyMeters: 40, timestamp: t0.addingTimeInterval(Double(i * 4))),
                holes: holes
            )
            XCTAssertNil(res)
        }
        XCTAssertEqual(engine.currentHole, 1)
    }

    // MARK: - POV Auto-Capture & POV Tracer Physics

    func testPOVAutoCaptureTriggersWhenStationaryAndRespectsCooldown() {
        var monitor = POVAutoCaptureMonitor(enabled: true)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let ballSpot = LatLon(lat: 40.7000, lon: -74.0000)

        XCTAssertFalse(monitor.ingest(GPSSample(coordinate: ballSpot, horizontalAccuracyMeters: 4, timestamp: t0)))
        XCTAssertFalse(monitor.ingest(GPSSample(coordinate: ballSpot, horizontalAccuracyMeters: 4, timestamp: t0.addingTimeInterval(2.0))))
        // At 4.0s (>= 3.5s) triggers capture
        XCTAssertTrue(monitor.ingest(GPSSample(coordinate: ballSpot, horizontalAccuracyMeters: 4, timestamp: t0.addingTimeInterval(4.0))))
        // Immediate follow-up at same spot does NOT retrigger (cooldown + hasn't moved)
        XCTAssertFalse(monitor.ingest(GPSSample(coordinate: ballSpot, horizontalAccuracyMeters: 4, timestamp: t0.addingTimeInterval(10.0))))
    }

    func testPOVShotTracerProjectionAnchorsAtBall() {
        let ball = TracePoint(x: 0.50, y: 0.78, t: 0)
        let povCurve = ShotTracerPhysics.fit(
            ball: ball,
            horizonY: 0.38,
            config: ShotShapeConfig(shape: .straight, height: .mid),
            aspectRatio: 9.0 / 16.0,
            perspective: .pov
        )
        XCTAssertGreaterThan(povCurve.points.count, 10)
        XCTAssertEqual(povCurve.start.x, ball.x, accuracy: 0.001)
        XCTAssertEqual(povCurve.start.y, ball.y, accuracy: 0.001)
        // Apex rises well above ball
        let minY = povCurve.points.map(\.y).min() ?? 1.0
        XCTAssertLessThan(minY, ball.y - 0.15)
    }

    // MARK: - Round Recap Reel Planner & Composition Timing

    func testRoundRecapPlannerRanksHighlightsAndComputesExactTiming() {
        let holes = (1...9).map { n in
            HoleGeometry(
                number: n,
                par: n == 3 ? 3 : (n == 5 ? 5 : 4),
                yards: 360,
                tee: LatLon(lat: 40.7, lon: -74.0),
                green: GreenPoints(
                    front: LatLon(lat: 40.703, lon: -74.0),
                    center: LatLon(lat: 40.7031, lon: -74.0),
                    back: LatLon(lat: 40.7032, lon: -74.0)
                )
            )
        }
        let course = CourseDetail(
            id: "test-course", name: "Pebble Demo", city: "NY",
            location: LatLon(lat: 40.7, lon: -74.0), source: "demo",
            holeCount: 9, tees: [TeeSet(id: "blue", name: "Blue", rating: nil, slope: nil)], holes: holes
        )
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let aceClip = ShotClip(id: UUID(), hole: 3, createdAt: t0, fileName: "h3.mp4", tracerFileName: "h3-traced.mp4", club: "7i", source: .metaGlasses, isPOV: true, estimatedYards: 165)
        let birdieClip = ShotClip(id: UUID(), hole: 5, createdAt: t0.addingTimeInterval(60), fileName: "h5.mp4", tracerFileName: "h5-traced.mp4", club: "PW", source: .metaGlasses, isPOV: true, estimatedYards: 130)
        let driveClip = ShotClip(id: UUID(), hole: 1, createdAt: t0.addingTimeInterval(-60), fileName: "h1.mp4", tracerFileName: nil, club: "Driver", source: .metaGlasses, isPOV: true, estimatedYards: 295)

        let scores = [
            HoleScore(hole: 1, strokes: 4, putts: nil, fairway: nil, gir: nil),
            HoleScore(hole: 3, strokes: 1, putts: nil, fairway: nil, gir: nil), // Hole in one!
            HoleScore(hole: 5, strokes: 4, putts: nil, fairway: nil, gir: nil), // Birdie on par 5
        ]
        let round = GolfRound(
            id: UUID(), course: course, teeId: "blue", startedAt: t0, endedAt: t0.addingTimeInterval(3600),
            currentHole: 9, scores: scores, clips: [aceClip, birdieClip, driveClip]
        )

        let durations: [UUID: Double] = [
            driveClip.id: 8.5,   // clamped to 6.0s
            aceClip.id: 4.2,
            birdieClip.id: 3.8,
        ]
        let timeline = RoundRecapPlanner.plan(round: round, clipDurations: durations)

        XCTAssertEqual(timeline.segments.count, 3)
        // Ordered by hole number for narrative flow: Hole 1, Hole 3, Hole 5
        XCTAssertEqual(timeline.segments.map(\.holeNumber), [1, 3, 5])
        XCTAssertEqual(timeline.segments[0].highlight, .longestDrive)
        XCTAssertEqual(timeline.segments[1].highlight, .holeInOne)
        XCTAssertEqual(timeline.segments[2].highlight, .birdie)

        // Exact timing verification
        XCTAssertEqual(timeline.introDuration, 2.5, accuracy: 0.001)
        XCTAssertEqual(timeline.segments[0].startTime, 2.5, accuracy: 0.001)
        XCTAssertEqual(timeline.segments[0].duration, 6.0, accuracy: 0.001)
        XCTAssertEqual(timeline.segments[1].startTime, 8.5, accuracy: 0.001)
        XCTAssertEqual(timeline.segments[1].duration, 4.2, accuracy: 0.001)
        XCTAssertEqual(timeline.segments[2].startTime, 12.7, accuracy: 0.001)
        XCTAssertEqual(timeline.segments[2].duration, 3.8, accuracy: 0.001)
        XCTAssertEqual(timeline.outroStartTime, 16.5, accuracy: 0.001)
        XCTAssertEqual(timeline.totalDuration, 18.7, accuracy: 0.001)
    }

    func testRoundRecapPlannerCapsAtMaxClipsAndPrefersBestHighlights() {
        let holes = (1...9).map { n in
            HoleGeometry(
                number: n, par: 4, yards: 380,
                tee: LatLon(lat: 40.7, lon: -74.0),
                green: GreenPoints(front: LatLon(lat: 40.703, lon: -74.0), center: LatLon(lat: 40.7031, lon: -74.0), back: LatLon(lat: 40.7032, lon: -74.0))
            )
        }
        let course = CourseDetail(
            id: "c", name: "Test", city: nil, location: LatLon(lat: 40.7, lon: -74.0),
            source: "demo", holeCount: 9, tees: [TeeSet(id: "w", name: "White", rating: nil, slope: nil)], holes: holes
        )
        let t0 = Date()
        let clips = (1...9).map { n in
            ShotClip(id: UUID(), hole: n, createdAt: t0.addingTimeInterval(Double(n)), fileName: "h\(n).mp4", tracerFileName: n <= 7 ? "t\(n).mp4" : nil)
        }
        let scores = (1...9).map { n in
            HoleScore(hole: n, strokes: n == 9 ? 2 : 4, putts: nil, fairway: nil, gir: nil) // Hole 9 is an eagle!
        }
        let round = GolfRound(id: UUID(), course: course, teeId: "w", startedAt: t0, endedAt: t0, currentHole: 9, scores: scores, clips: clips)
        let timeline = RoundRecapPlanner.plan(round: round, maxClips: 6)

        XCTAssertEqual(timeline.segments.count, 6)
        // Eagle on hole 9 MUST be included even though there are 9 clips
        XCTAssertTrue(timeline.segments.contains(where: { $0.holeNumber == 9 && $0.highlight == .eagle }))
    }
}
