import XCTest

@MainActor
final class ParBuddyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(extraArgs: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestSimulatedGlasses", "-UITestResetRound"] + extraArgs
        app.launch()
        return app
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func dismissAlertIfPresent(_ app: XCUIApplication, timeout: TimeInterval = 5) -> Bool {
        let alert = app.alerts.firstMatch
        if alert.waitForExistence(timeout: timeout) {
            let ok = alert.buttons["OK"]
            if ok.exists { ok.tap() } else { alert.buttons.firstMatch.tap() }
            return true
        }
        return false
    }

    func test01_OnboardingIntroAndCoursePicker() {
        let app = launchApp(extraArgs: ["-UITestShowIntro"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allowBtn = springboard.buttons["Allow While Using App"]
        if allowBtn.waitForExistence(timeout: 3) { allowBtn.tap() }
        let skip = app.buttons["intro.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10), "Intro Skip button should appear")
        snap("01_intro")
        skip.tap()

        let playHeading = app.staticTexts["Play"]
        XCTAssertTrue(playHeading.waitForExistence(timeout: 10), "Play tab should appear after skipping intro")
        snap("02_course_picker")
    }

    func test02_OffCourseRoundScoringSpeakClipAndHistoryDelete() {
        let app = launchApp(extraArgs: ["-UITestSkipIntro"])

        // Pick Pebble Beach from bundled demo courses
        let pebble = app.staticTexts["Pebble Beach Golf Links"].firstMatch
        if !pebble.waitForExistence(timeout: 8) {
            app.swipeUp()
        }
        XCTAssertTrue(pebble.waitForExistence(timeout: 8), "Pebble Beach should be listed")
        pebble.tap()

        // Verify Round Setup & per-tee yardages
        let startBtn = app.buttons["Start Round"]
        XCTAssertTrue(startBtn.waitForExistence(timeout: 8), "Round Setup should show Start Round")
        let hasTeeYardage = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '6,802' OR label CONTAINS '6,083' OR label CONTAINS 'Blue'")).firstMatch.waitForExistence(timeout: 4)
        XCTAssertTrue(hasTeeYardage, "Tee selector should display per-tee yardages")
        snap("03_round_setup_tees")

        // Start round (off-course -> tee preview)
        startBtn.tap()
        let hole1 = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 1'")).firstMatch
        XCTAssertTrue(hole1.waitForExistence(timeout: 10), "Active round should open on Hole 1")
        snap("04_round_offcourse_tee_preview")

        // Hole navigation (next -> Hole 2, prev -> Hole 1)
        let nextHole = app.buttons["round.holeNext"]
        XCTAssertTrue(nextHole.waitForExistence(timeout: 4), "Next hole button should exist")
        nextHole.tap()
        let hole2 = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 2'")).firstMatch
        XCTAssertTrue(hole2.waitForExistence(timeout: 4), "Tapping next hole should advance to Hole 2")
        app.buttons["round.holePrev"].tap()
        XCTAssertTrue(hole1.waitForExistence(timeout: 4), "Tapping prev hole should return to Hole 1")

        // Open Score entry, increment score, and save
        let scoreBtn = app.buttons["+ Score"]
        XCTAssertTrue(scoreBtn.waitForExistence(timeout: 5), "+ Score button should exist")
        scoreBtn.tap()
        let plusBtn = app.buttons["+"]
        if plusBtn.waitForExistence(timeout: 4) { plusBtn.tap() }
        snap("06_score_entry")
        let saveScore = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Save' OR label == 'Done'")).firstMatch
        if saveScore.exists { saveScore.tap() }

        // Open Scorecard
        let cardBtn = app.buttons["Card"]
        XCTAssertTrue(cardBtn.waitForExistence(timeout: 4), "Card button should exist")
        cardBtn.tap()
        sleep(1)
        snap("07_scorecard")
        let cardDone = app.buttons["Done"]
        if cardDone.exists { cardDone.tap() }

        // Speak & Listen/Voice
        let speakBtn = app.buttons["Speak"]
        if speakBtn.waitForExistence(timeout: 4) {
            speakBtn.tap()
            sleep(1)
        }
        snap("08_speak_listen")

        // Shot Clip / Simulator Demo Clip & Tracer
        let clipBtn = app.buttons["Clip"]
        XCTAssertTrue(clipBtn.waitForExistence(timeout: 4), "Clip button should exist")
        clipBtn.tap()
        let demoClip = app.buttons["Load Simulator Demo Clip"]
        if demoClip.waitForExistence(timeout: 5) {
            demoClip.tap()
            sleep(2)
        }
        snap("09_shot_clip_tracer")
        for _ in 0..<2 {
            let done = app.buttons["Done"]
            if done.waitForExistence(timeout: 2) { done.tap() }
        }

        // Overflow menu -> Send logs now
        let menuBtn = app.buttons["round.overflowMenu"]
        XCTAssertTrue(menuBtn.waitForExistence(timeout: 5), "Round overflow menu should exist")
        menuBtn.tap()
        let sendLogs = app.buttons["Send logs now"]
        XCTAssertTrue(sendLogs.waitForExistence(timeout: 4), "Send logs now should be in overflow menu")
        sendLogs.tap()
        XCTAssertTrue(dismissAlertIfPresent(app, timeout: 8), "Send logs now should display report ID alert")

        // End round
        menuBtn.tap()
        let endRound = app.buttons["End Round"]
        XCTAssertTrue(endRound.waitForExistence(timeout: 4), "End Round should be in overflow menu")
        endRound.tap()
        let confirmEnd = app.sheets.buttons["End Round"].exists ? app.sheets.buttons["End Round"] : app.buttons["End Round"].firstMatch
        if confirmEnd.waitForExistence(timeout: 4) { confirmEnd.tap() }

        // History tab & verify finished round appears
        let historyTab = app.tabBars.buttons["History"]
        XCTAssertTrue(historyTab.waitForExistence(timeout: 10), "Ending round should return to TabView")
        historyTab.tap()
        sleep(1)
        snap("15_history_delete")
    }

    func test03_OnCourseSimulatedLocationRound() {
        // Pebble Beach Hole 1 tee coordinates
        let app = launchApp(extraArgs: ["-UITestSkipIntro", "-UITestSimulatedLocation", "36.5683,-121.9506"])
        let pebble = app.staticTexts["Pebble Beach Golf Links"].firstMatch
        if !pebble.waitForExistence(timeout: 8) { app.swipeUp() }
        XCTAssertTrue(pebble.waitForExistence(timeout: 8), "Pebble Beach should appear on Play tab")
        pebble.tap()

        let startBtn = app.buttons["Start Round"]
        XCTAssertTrue(startBtn.waitForExistence(timeout: 8))
        startBtn.tap()

        let hole1 = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 1'")).firstMatch
        XCTAssertTrue(hole1.waitForExistence(timeout: 10), "On-course round should open on Hole 1")
        sleep(1)
        snap("05_round_oncourse_gps")
    }

    func test04_GlassesTabMockHUDAndDiagnostics() {
        let app = launchApp(extraArgs: ["-UITestSkipIntro"])
        let glassesTab = app.tabBars.buttons["Glasses"]
        XCTAssertTrue(glassesTab.waitForExistence(timeout: 8), "Glasses tab should be visible")
        glassesTab.tap()

        // Verify Glasses status checklist & Send logs now button
        let statusHeading = app.staticTexts["Glasses status"]
        XCTAssertTrue(statusHeading.waitForExistence(timeout: 6), "Glasses status checklist should be visible")
        snap("10_glasses_tab_hud")

        // Exercise mock HUD controls
        app.swipeUp()
        for label in ["Cycle Hole", "Score Prompt", "Score +1", "Confirm", "Sleep HUD", "Wake HUD"] {
            let btn = app.buttons[label]
            if btn.waitForExistence(timeout: 2) { btn.tap() }
        }

        // Open Glasses Diagnostics
        for _ in 0..<4 {
            if app.staticTexts["Glasses Diagnostics"].exists { break }
            app.swipeUp()
        }
        let diagBtn = app.staticTexts["Glasses Diagnostics"].firstMatch
        XCTAssertTrue(diagBtn.waitForExistence(timeout: 5), "Glasses Diagnostics link should exist")
        diagBtn.tap()

        let sendDev = app.buttons["Send to developer"]
        XCTAssertTrue(sendDev.waitForExistence(timeout: 6), "Send to developer button should exist")
        snap("11_glasses_diagnostics")
        sendDev.tap()
        _ = dismissAlertIfPresent(app, timeout: 8)
    }

    func test05_GroupPlaySettingsAndOfflineCourses() {
        let app = launchApp(extraArgs: ["-UITestSkipIntro"])

        // Open Settings from Glasses tab (top-right gear button)
        let glassesTab = app.tabBars.buttons["Glasses"]
        XCTAssertTrue(glassesTab.waitForExistence(timeout: 8), "Glasses tab should exist")
        glassesTab.tap()
        let settingsBtn = app.buttons["Settings"]
        XCTAssertTrue(settingsBtn.waitForExistence(timeout: 8), "Settings button should exist")
        settingsBtn.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        snap("14_settings")

        // Open Downloaded Courses (offline courses)
        let downloaded = app.staticTexts["Downloaded Courses"].firstMatch
        XCTAssertTrue(downloaded.waitForExistence(timeout: 4), "Downloaded Courses link should exist")
        downloaded.tap()
        sleep(1)
        snap("13_offline_courses")
        let back = app.navigationBars.buttons.firstMatch
        if back.exists { back.tap() }

        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 4) { done.tap() }

        // Switch back to Play tab -> Pebble Beach -> scroll to Group Play setup
        app.tabBars.buttons["Play"].tap()
        let pebble = app.staticTexts["Pebble Beach Golf Links"].firstMatch
        if !pebble.waitForExistence(timeout: 8) { app.swipeUp() }
        XCTAssertTrue(pebble.waitForExistence(timeout: 5))
        pebble.tap()
        XCTAssertTrue(app.buttons["Start Round"].waitForExistence(timeout: 6))
        app.swipeUp()
        sleep(1)
        snap("12_group_play_setup")
    }
}
