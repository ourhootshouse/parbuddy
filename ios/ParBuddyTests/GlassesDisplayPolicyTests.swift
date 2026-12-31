import XCTest
@testable import ParBuddy

final class GlassesDisplayPolicyTests: XCTestCase {
    func testPermissionDeniedStopsRetriesForTheSession() {
        var policy = GlassesInputsRetryPolicy()
        XCTAssertTrue(policy.allowsAttach)
        XCTAssertFalse(policy.recordFailure(.permissionDenied))
        XCTAssertFalse(policy.allowsAttach)
        // Later transient failures or HUD refreshes must not re-attach either.
        XCTAssertFalse(policy.recordFailure(.transient))
        XCTAssertFalse(policy.allowsAttach)
    }

    func testNewSessionAllowsOneMoreInputsAttempt() {
        var policy = GlassesInputsRetryPolicy()
        _ = policy.recordFailure(.permissionDenied)
        policy.newSession()
        XCTAssertTrue(policy.allowsAttach)
    }

    func testTransientFailuresRetryALimitedNumberOfTimes() {
        var policy = GlassesInputsRetryPolicy()
        for _ in 0..<GlassesInputsRetryPolicy.maxTransientRetries {
            XCTAssertTrue(policy.recordFailure(.transient))
        }
        XCTAssertFalse(policy.recordFailure(.transient))
        policy.recordActive()
        XCTAssertTrue(policy.recordFailure(.transient))
    }

    func testHUDIsNotClearedForSleepWhenInputsAreInactive() {
        XCTAssertFalse(GlassesDisplayPolicy.allowsSleepClear(inputsActive: false))
        XCTAssertTrue(GlassesDisplayPolicy.allowsSleepClear(inputsActive: true))
    }

    func testUnchangedHUDIsNotResent() {
        let snapshot = HUDSnapshot(
            hole: 1, par: 4, center: "463", back: "480", front: "450", toPar: "E",
            recording: false, sleeping: false, gpsWarning: false
        )
        let shown = GlassesDisplayContent.hud(snapshot, fallbackButtons: true)
        XCTAssertFalse(GlassesDisplayPolicy.shouldSend(shown, current: shown))
        XCTAssertTrue(GlassesDisplayPolicy.shouldSend(shown, current: nil))
        XCTAssertTrue(GlassesDisplayPolicy.shouldSend(.cleared, current: shown))
        // Buttons must be added when inputs drop, even if the yardage is unchanged.
        XCTAssertTrue(GlassesDisplayPolicy.shouldSend(shown, current: .hud(snapshot, fallbackButtons: false)))
        var next = snapshot
        next.hole = 2
        XCTAssertTrue(GlassesDisplayPolicy.shouldSend(.hud(next, fallbackButtons: true), current: shown))
    }

    func testSendsAreSpacedOut() {
        let now = Date()
        XCTAssertEqual(GlassesDisplayPolicy.delayBeforeSend(lastSend: nil, now: now), 0)
        XCTAssertEqual(GlassesDisplayPolicy.delayBeforeSend(lastSend: now.addingTimeInterval(-1), now: now), 0)
        let delay = GlassesDisplayPolicy.delayBeforeSend(lastSend: now.addingTimeInterval(-0.1), now: now)
        XCTAssertEqual(delay, GlassesDisplayPolicy.minimumSendInterval - 0.1, accuracy: 0.001)
    }
}
