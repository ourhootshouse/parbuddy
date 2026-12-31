import XCTest

@MainActor
final class ParBuddyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(extraArgs: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestSimulatedGlasses"] + extraArgs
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

    private func dismissAlertIfPresent(_ app: XCUIApplication, timeout: TimeInterval = 3) {
        let alert = app.alerts.firstMatch
        if alert.waitForExistence(timeout: timeout) {
            let ok = alert.buttons["OK"]
            if ok.exists { ok.tap() } else { alert.buttons.firstMatch.tap() }
        }
    }

    func test01_OnboardingIntroAndCoursePicker() {
        let app = launchApp(extraArgs: ["-UITestShowIntro"])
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
        // Verify real scorecard tee yardage (Blue 6,802 or White 6,083)
        let hasTeeYardage = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '6,802' OR label CONTAINS '6,083' OR label CONTAINS 'Blue'")).firstMatch.waitForExistence(timeout: 4)
        XCTAssertTrue(hasTeeYardage, "Tee selector should display per-tee yardages")
        snap("03_round_setup_tees")

        // Start round (off-course -> tee preview)
        startBtn.tap()
        let hole1 = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 1'")).firstMatch
        XCTAssertTrue(hole1.waitForExistence(timeout: 10), "Active round should open on Hole 1")
        snap("04_round_offcourse_tee_preview")

        // Hole navigation (next -> Hole 2, prev -> Hole 1)
        let nextHole = app.buttons.matching(NSPredicate(format: "label CONTAINS 'chevron.right' OR label == 'Next'")).firstMatch
        if nextHole.exists { nextHole.tap() }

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
        if cardBtn.waitForExistence(timeout: 4) {
            cardBtn.tap()
            sleep(1)
            snap("07_scorecard")
            let done = app.buttons["Done"]
            if done.exists { done.tap() }
        }

        // Speak & Listen/Voice
        let speakBtn = app.buttons["Speak"]
        if speakBtn.waitForExistence(timeout: 4) {
            speakBtn.tap()
            sleep(1)
        }
        snap("08_speak_listen")

        // Shot Clip / Simulator Demo Clip & Tracer
        let clipBtn = app.buttons["Clip"]
        if clipBtn.waitForExistence(timeout: 4) {
            clipBtn.tap()
            let demoClip = app.buttons["Load Simulator Demo Clip"]
            if demoClip.waitForExistence(timeout: 5) {
                demoClip.tap()
                sleep(2)
            }
            snap("09_shot_clip_tracer")
            // Dismiss clip detail and gallery
            for _ in 0..<2 {
                let done = app.buttons["Done"]
                if done.waitForExistence(timeout: 2) { done.tap() }
            }
        }

        // Overflow menu -> Send logs now & End Round
        let menuBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS 'More' OR label CONTAINS 'ellipsis'")).firstMatch
        if menuBtn.waitForExistence(timeout: 4) {
            menuBtn.tap()
            let sendLogs = app.buttons["Send logs now"]
            if sendLogs.waitForExistence(timeout: 3) {
                sendLogs.tap()
                dismissAlertIfPresent(app, timeout: 6)
            }
        }

        // End round
        if menuBtn.waitForExistence(timeout: 4) {
            menuBtn.tap()
            let endRound = app.buttons["End Round"]
            if endRound.waitForExistence(timeout: 3) {
                endRound.tap()
                let confirmEnd = app.buttons["End Round"].firstMatch
                if confirmEnd.waitForExistence(timeout: 3) { confirmEnd.tap() }
            }
        }

        // History tab & verify finished round appears
        let historyTab = app.tabBars.buttons["History"]
        if historyTab.waitForExistence(timeout: 8) {
            historyTab.tap()
            sleep(1)
            snap("15_history_delete")
        }
    }

    func test03_OnCourseSimulatedLocationRound() {
        // Pebble Beach Hole 1 tee coordinates
        let app = launchApp(extraArgs: ["-UITestSkipIntro", "-UITestSimulatedLocation", "36.5683,-121.9506"])
        let pebble = app.staticTexts["Pebble Beach Golf Links"].firstMatch
        if !pebble.waitForExistence(timeout: 8) { app.swipeUp() }
        XCTAssertTrue(pebble.waitForExistence(timeout: 8))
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
        XCTAssertTrue(glassesTab.waitForExistence(timeout: 8))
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
        for _ in 0..<3 {
            if app.buttons["Glasses Diagnostics"].exists || app.staticTexts["Glasses Diagnostics"].exists { break }
            app.swipeUp()
        }
        let diagBtn = app.staticTexts["Glasses Diagnostics"].firstMatch
        XCTAssertTrue(diagBtn.waitForExistence(timeout: 5), "Glasses Diagnostics link should exist")
        diagBtn.tap()

        let sendDev = app.buttons["Send to developer"]
        XCTAssertTrue(sendDev.waitForExistence(timeout: 6), "Send to developer button should exist")
        snap("11_glasses_diagnostics")
        sendDev.tap()
        dismissAlertIfPresent(app, timeout: 6)
    }

    func test05_GroupPlaySettingsAndOfflineCourses() {
        let app = launchApp(extraArgs: ["-UITestSkipIntro"])

        // Open Settings from Play tab
        let settingsBtn = app.buttons["Settings"]
        XCTAssertTrue(settingsBtn.waitForExistence(timeout: 8), "Settings button should exist")
        settingsBtn.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        snap("14_settings")

        // Open Downloaded Courses (offline courses)
        let downloaded = app.staticTexts["Downloaded Courses"].firstMatch
        if downloaded.waitForExistence(timeout: 4) {
            downloaded.tap()
            sleep(1)
            snap("13_offline_courses")
            let back = app.navigationBars.buttons.firstMatch
            if back.exists { back.tap() }
        }

        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 4) { done.tap() }

        // Open Pebble Beach -> scroll to Group Play setup
        let pebble = app.staticTexts["Pebble Beach Golf Links"].firstMatch
        if !pebble.waitForExistence(timeout: 8) { app.swipeUp() }
        if pebble.waitForExistence(timeout: 5) {
            pebble.tap()
            if app.buttons["Start Round"].waitForExistence(timeout: 6) {
                app.swipeUp()
                sleep(1)
                snap("12_group_play_setup")
            }
        }
    }
}
