import XCTest

@MainActor
final class ChaosGlassesUITests: XCTestCase {
    func testSimulatedTenMinuteChaosRound() {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestSimulatedGlasses", "-UITestResetRound", "-UITestSkipIntro", "-UITestChaosGlasses"]
        app.launch()

        let pebble = app.staticTexts["Pebble Beach Golf Links"].firstMatch
        if !pebble.waitForExistence(timeout: 8) { app.swipeUp() }
        XCTAssertTrue(pebble.waitForExistence(timeout: 8))
        pebble.tap()
        let startBtn = app.buttons["Start Round"]
        XCTAssertTrue(startBtn.waitForExistence(timeout: 8))
        startBtn.tap()

        let status = app.staticTexts["chaosStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "Chaos status should appear during a simulated chaos round")

        let finished = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Chaos glasses finished'")).firstMatch
        XCTAssertTrue(finished.waitForExistence(timeout: 45), "Time-compressed 10-minute chaos round should finish")

        let blank = app.staticTexts["chaosLongestBlank"]
        XCTAssertTrue(blank.exists)
        let blankText = blank.label
        let seconds = Double(blankText.replacingOccurrences(of: "Longest blank ", with: "").replacingOccurrences(of: " s", with: "")) ?? 99
        XCTAssertLessThanOrEqual(seconds, 2, "Yardage HUD stayed blank longer than 2 seconds: \(blankText)")

        XCTAssertEqual(app.staticTexts["chaosRestartStorms"].label, "Restart storms 0")
        XCTAssertEqual(app.staticTexts["chaosFallback"].label, "Display-only fallback on")
        XCTAssertEqual(app.staticTexts["chaosPhantomScores"].label, "Phantom score entries 0")
        XCTAssertTrue(app.staticTexts["chaosHealth"].label.hasPrefix("Glasses health:"))
        XCTAssertTrue(app.staticTexts["chaosDrops"].exists)
        XCTAssertNotEqual(app.staticTexts["chaosDrops"].label, "Drops 0")
    }
}
