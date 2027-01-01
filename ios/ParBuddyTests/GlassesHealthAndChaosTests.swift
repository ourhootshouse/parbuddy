import XCTest
@testable import ParBuddy

@MainActor
final class GlassesHealthAndChaosTests: XCTestCase {
    func testChaosTimelineIsDeterministicAndCoversKnownFailures() {
        let a = ChaosScenario.timeline(seed: 1830)
        let b = ChaosScenario.timeline(seed: 1830)
        let c = ChaosScenario.timeline(seed: 1150)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        let kinds = Set(a.map { $0.kind })
        for kind in [ChaosEventKind.deviceEndedSession, .rapidRepeatedEnds, .neuralBandTap, .inputsPermissionDenied, .inputsCommunicationError, .displayStoppedAfterSleepClear, .slowDisplayAck, .droppedDisplayAck, .background, .foreground] {
            XCTAssertTrue(kinds.contains(kind), "Missing chaos scenario \(kind)")
        }
        let drops = a.filter { $0.kind == .deviceEndedSession }.map { $0.at }
        for pair in zip(drops, drops.dropFirst()) {
            let gap = pair.1 - pair.0
            XCTAssertGreaterThanOrEqual(gap, 10)
            XCTAssertLessThanOrEqual(gap, 30)
        }
    }

    func testTenMinuteChaosRoundMeetsReliabilityInvariants() {
        let result = ChaosGlassesEngine(seed: 1830).run(duration: 600)
        XCTAssertLessThanOrEqual(result.longestBlankWhileSessionUp, 2, "Yardage stayed blank too long while the session was up")
        XCTAssertEqual(result.restartStorms, 0, "Reconnect backoff allowed a restart storm")
        XCTAssertGreaterThanOrEqual(result.minimumRestartGap, 1.5)
        XCTAssertTrue(result.fallbackActivated, "Display-only fallback should kick in after repeated drops")
        XCTAssertEqual(result.phantomScoreEntries, 0, "A Neural Band tap opened a score entry")
        XCTAssertGreaterThan(result.health.deviceEndedSessions, 0)
        XCTAssertFalse(result.health.passed, "A round with device drops should fail the default bar")
        XCTAssertEqual(result.health.unintendedScoreEntries, 0)
        XCTAssertGreaterThan(result.health.displayOnlySwitches, 0)
        XCTAssertGreaterThan(result.health.backgroundCount, 0)
        XCTAssertGreaterThan(result.health.strayOrIgnoredInputs, 0)
        XCTAssertEqual(result.health.durationSeconds, 600, accuracy: 1)
    }

    func testSecondSeedAlsoHoldsInvariants() {
        let result = ChaosGlassesEngine(seed: 1150).run(duration: 600)
        XCTAssertLessThanOrEqual(result.longestBlankWhileSessionUp, 2)
        XCTAssertEqual(result.restartStorms, 0)
        XCTAssertTrue(result.fallbackActivated)
        XCTAssertEqual(result.phantomScoreEntries, 0)
    }

    func testHealthBarFailsOnDropsAndPassesCleanRound() {
        let recorder = GlassesHealthRecorder()
        let start = Date(timeIntervalSince1970: 10_000)
        recorder.startRound(id: "clean", mode: "live", chaos: false, now: start)
        recorder.sessionStarted(now: start)
        recorder.displayVisible(true, now: start)
        recorder.hudRequested(now: start.addingTimeInterval(1))
        recorder.hudAcknowledged(now: start.addingTimeInterval(1.2))
        let clean = recorder.finishRound(now: start.addingTimeInterval(600))
        XCTAssertEqual(clean?.passed, true)
        XCTAssertEqual(clean?.hudLatencyP95 ?? -1, 0.2, accuracy: 0.01)

        recorder.startRound(id: "drop", mode: "live", chaos: false, now: start)
        recorder.sessionStarted(now: start)
        recorder.displayVisible(true, now: start)
        recorder.sessionEndedByDevice(now: start.addingTimeInterval(30))
        recorder.sessionStarted(now: start.addingTimeInterval(35))
        recorder.displayVisible(true, now: start.addingTimeInterval(35))
        let dropped = recorder.finishRound(now: start.addingTimeInterval(600))
        XCTAssertEqual(dropped?.passed, false)
        XCTAssertEqual(dropped?.deviceEndedSessions, 1)
        XCTAssertEqual(dropped?.reconnects, 1)
        XCTAssertEqual(dropped?.averageReconnectSeconds ?? -1, 5, accuracy: 0.01)
    }

    func testRemoteHealthBarDecoding() {
        let data = Data(#"{"min_build":35,"glasses_health":{"max_device_drops_per_10_min":2,"min_display_uptime_percent":95,"max_p95_hud_latency_seconds":3,"max_unintended_score_entries":1}}"#.utf8)
        let bar = GlassesHealthConfig.bar(from: data)
        XCTAssertEqual(bar?.maxDeviceDropsPer10Min, 2)
        XCTAssertEqual(bar?.minDisplayUptimePercent, 95)
        XCTAssertEqual(bar?.maxP95HUDLatencySeconds, 3)
        XCTAssertEqual(bar?.maxUnintendedScoreEntries, 1)
    }
}
