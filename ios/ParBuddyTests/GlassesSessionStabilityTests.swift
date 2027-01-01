import XCTest
@testable import ParBuddy

final class GlassesSessionStabilityTests: XCTestCase {
    func testBackoffGrowsTwoFiveTenThenCaps() {
        var policy = GlassesSessionReconnectPolicy()
        let t0 = Date(timeIntervalSince1970: 1_000)
        var delays: [TimeInterval] = []
        var now = t0
        for _ in 0..<6 {
            policy.sessionStarted(now: now)
            now = now.addingTimeInterval(3) // session dies quickly, streak continues
            policy.sessionEndedByDevice(now: now)
            delays.append(policy.automaticRetryDelay(now: now))
            now = now.addingTimeInterval(policy.automaticRetryDelay(now: now))
        }
        XCTAssertEqual(delays, [2, 5, 10, 20, 30, 30])
    }

    func testAutomaticRestartWaitsForBackoff() {
        var policy = GlassesSessionReconnectPolicy()
        let t0 = Date(timeIntervalSince1970: 5_000)
        XCTAssertTrue(policy.allowsAutomaticStart(now: t0), "No drop yet, starting is allowed")
        policy.sessionStarted(now: t0)
        policy.sessionEndedByDevice(now: t0.addingTimeInterval(10))
        XCTAssertFalse(policy.allowsAutomaticStart(now: t0.addingTimeInterval(11)))
        XCTAssertTrue(policy.allowsAutomaticStart(now: t0.addingTimeInterval(12)))
    }

    func testStableSessionResetsBackoff() {
        var policy = GlassesSessionReconnectPolicy()
        var now = Date(timeIntervalSince1970: 9_000)
        for _ in 0..<3 {
            policy.sessionStarted(now: now)
            now = now.addingTimeInterval(2)
            policy.sessionEndedByDevice(now: now)
            now = now.addingTimeInterval(30)
        }
        XCTAssertEqual(policy.consecutiveDrops, 3)
        policy.sessionStarted(now: now)
        now = now.addingTimeInterval(45)
        policy.sessionEndedByDevice(now: now)
        XCTAssertEqual(policy.automaticRetryDelay(now: now), 2, "A session that stayed up 30s+ resets the streak")
    }

    func testUserConnectSkipsBackoff() {
        var policy = GlassesSessionReconnectPolicy()
        let t0 = Date(timeIntervalSince1970: 20_000)
        policy.sessionStarted(now: t0)
        policy.sessionEndedByDevice(now: t0.addingTimeInterval(1))
        XCTAssertFalse(policy.allowsAutomaticStart(now: t0.addingTimeInterval(1)))
        policy.userRequestedConnect()
        XCTAssertTrue(policy.allowsAutomaticStart(now: t0.addingTimeInterval(1)))
    }

    func testInputsIgnoredDuringSettleWindow() {
        let active = Date(timeIntervalSince1970: 100)
        XCTAssertTrue(GlassesInputGuard.isSettling(inputsActiveSince: nil, now: active), "Inputs not active yet")
        XCTAssertTrue(GlassesInputGuard.isSettling(inputsActiveSince: active, now: active.addingTimeInterval(0.2)))
        XCTAssertTrue(GlassesInputGuard.isSettling(inputsActiveSince: active, now: active.addingTimeInterval(1.49)))
        XCTAssertFalse(GlassesInputGuard.isSettling(inputsActiveSince: active, now: active.addingTimeInterval(1.5)))
    }

    func testRepeatedActionIsDebounced() {
        let t = Date(timeIntervalSince1970: 200)
        XCTAssertTrue(GlassesInputGuard.isDuplicate(action: .scoreConfirm, lastAction: .scoreConfirm, lastAt: t, now: t.addingTimeInterval(0.1)))
        XCTAssertFalse(GlassesInputGuard.isDuplicate(action: .scoreConfirm, lastAction: .scoreConfirm, lastAt: t, now: t.addingTimeInterval(0.5)))
        XCTAssertFalse(GlassesInputGuard.isDuplicate(action: .scoreNudge(1), lastAction: .scoreConfirm, lastAt: t, now: t.addingTimeInterval(0.1)))
        XCTAssertFalse(GlassesInputGuard.isDuplicate(action: .scoreConfirm, lastAction: nil, lastAt: nil, now: t))
    }

    func testOnlyTouchpadSelectMayOpenScoreEntry() {
        XCTAssertTrue(GlassesInputGuard.selectMayOpenScoreEntry(source: .captouch))
        XCTAssertFalse(GlassesInputGuard.selectMayOpenScoreEntry(source: .neuralBand))
        XCTAssertFalse(GlassesInputGuard.selectMayOpenScoreEntry(source: .neuralBandDrag))
        XCTAssertFalse(GlassesInputGuard.selectMayOpenScoreEntry(source: .other))
    }

    func testActionButtonStillOpensScoreEntry() {
        var mapper = GlassesInputMapper()
        XCTAssertEqual(mapper.action(for: .button(.action, .actionButton)), .scorePrompt)
    }
}

final class GlassesDisplayOnlyFallbackTests: XCTestCase {
    func testTwoDropsWithinAMinuteTriggerDisplayOnly() {
        var fallback = GlassesDisplayOnlyFallback()
        let t0 = Date()
        XCTAssertFalse(fallback.recordDrop(now: t0))
        XCTAssertTrue(fallback.recordDrop(now: t0.addingTimeInterval(40)))
    }

    func testDropsMoreThanAMinuteApartDoNotTrigger() {
        var fallback = GlassesDisplayOnlyFallback()
        let t0 = Date()
        XCTAssertFalse(fallback.recordDrop(now: t0))
        XCTAssertFalse(fallback.recordDrop(now: t0.addingTimeInterval(75)))
        XCTAssertTrue(fallback.recordDrop(now: t0.addingTimeInterval(100)))
    }

    func testResetClearsDropHistory() {
        var fallback = GlassesDisplayOnlyFallback()
        let t0 = Date()
        _ = fallback.recordDrop(now: t0)
        fallback.reset()
        XCTAssertFalse(fallback.recordDrop(now: t0.addingTimeInterval(10)))
    }

    func testControlsSettingDefaultsOnAndPersists() {
        let defaults = UserDefaults(suiteName: "glasses-controls-test")!
        defaults.removePersistentDomain(forName: "glasses-controls-test")
        XCTAssertTrue(GlassesControlsSetting.isEnabled(defaults: defaults))
        GlassesControlsSetting.setEnabled(false, defaults: defaults)
        XCTAssertFalse(GlassesControlsSetting.isEnabled(defaults: defaults))
        GlassesControlsSetting.setEnabled(true, defaults: defaults)
        XCTAssertTrue(GlassesControlsSetting.isEnabled(defaults: defaults))
    }
}
