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

    /// SwiftUI Menu items sometimes report an invalid activation point while visible.
    /// Tap the center coordinate in that case; callers still assert the resulting UI.
    private func tapMenuItem(_ item: XCUIElement, menuButton: XCUIElement) {
        if !item.waitForExistence(timeout: 4) {
            menuButton.tap()
        }
        XCTAssertTrue(item.waitForExistence(timeout: 4), "Menu item \(item) should be visible")
        // Avoid isHittable, which fails the test outright when a SwiftUI menu has no activation point.
        var frame = item.frame
        for _ in 0..<5 {
            if frame.width > 1, frame.height > 1, frame.origin.x.isFinite, frame.origin.y.isFinite { break }
            usleep(300_000)
            frame = item.frame
        }
        if frame.width > 1, frame.height > 1, frame.origin.x.isFinite, frame.origin.y.isFinite {
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        // The menu closed between queries. Open it again and tap the item's center.
        menuButton.tap()
        XCTAssertTrue(item.waitForExistence(timeout: 4), "Menu item should reappear after reopening the menu")
        if item.isHittable {
            item.tap()
        } else {
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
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
        let tracerDone = app.buttons["shotTracer.done"]
        if tracerDone.waitForExistence(timeout: 3) {
            tracerDone.tap()
        }
        let galleryDone = app.buttons["shotGallery.done"]
        XCTAssertTrue(galleryDone.waitForExistence(timeout: 4), "Shot clips gallery should still be open after closing the tracer")
        galleryDone.tap()
        XCTAssertTrue(app.buttons["round.overflowMenu"].waitForExistence(timeout: 5), "Closing shot clips should return to the round")

        // Overflow menu -> Send logs now
        let menuBtn = app.buttons["round.overflowMenu"]
        XCTAssertTrue(menuBtn.waitForExistence(timeout: 5), "Round overflow menu should exist")
        menuBtn.tap()
        let sendLogs = app.buttons["round.menuSendLogs"]
        XCTAssertTrue(sendLogs.waitForExistence(timeout: 4), "Send logs now should be in overflow menu")
        tapMenuItem(sendLogs, menuButton: menuBtn)
        XCTAssertTrue(dismissAlertIfPresent(app, timeout: 8), "Send logs now should display report ID alert")

        // End round
        menuBtn.tap()
        let endRound = app.buttons["round.menuEnd"]
        XCTAssertTrue(endRound.waitForExistence(timeout: 4), "End Round should be in overflow menu")
        tapMenuItem(endRound, menuButton: menuBtn)
        let confirmEnd = app.buttons.matching(identifier: "round.confirmEnd").firstMatch
        if !confirmEnd.waitForExistence(timeout: 3) {
            // A menu tap can be reported as delivered without activating the item.
            if !endRound.exists {
                menuBtn.tap()
            }
            XCTAssertTrue(endRound.waitForExistence(timeout: 4), "End Round should be in overflow menu")
            endRound.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(confirmEnd.waitForExistence(timeout: 4), "End Round confirmation should appear")
        if confirmEnd.isHittable {
            confirmEnd.tap()
        } else {
            // confirmationDialog buttons can report an invalid activation point while still visible.
            confirmEnd.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }

        // History tab, then delete the finished round
        let historyTab = app.tabBars.buttons["History"]
        XCTAssertTrue(historyTab.waitForExistence(timeout: 10), "Ending round should return to TabView")
        historyTab.tap()
        let saved = app.staticTexts["Pebble Beach Golf Links"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 6), "Finished round should appear in History")
        snap("15_history_delete")
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 4), "History Edit button should exist")
        edit.tap()
        let selectAll = app.buttons["Select all"]
        XCTAssertTrue(selectAll.waitForExistence(timeout: 4), "Select all should exist in edit mode")
        selectAll.tap()
        let deleteSelected = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete'")).firstMatch
        XCTAssertTrue(deleteSelected.waitForExistence(timeout: 4), "Delete selected button should exist")
        deleteSelected.tap()
        let confirm = app.alerts.buttons["Delete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4), "Delete confirmation should appear")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No rounds yet"].waitForExistence(timeout: 6), "History should be empty after deleting the round")
        snap("16_history_after_delete")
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
        let groupToggle = app.switches["Play as a group"]
        for _ in 0..<4 {
            if groupToggle.exists && groupToggle.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(groupToggle.waitForExistence(timeout: 5), "Play as a group toggle should exist")
        groupToggle.tap()
        let guest = app.textFields["Guest name"]
        XCTAssertTrue(guest.waitForExistence(timeout: 5), "Guest name field should appear when group play is on")
        guest.tap()
        guest.typeText("Alex")
        // The keyboard can cover Add Guest. Return dismisses it and, with onSubmit, adds the guest.
        guest.typeText("\n")
        let alex = app.staticTexts["Alex"]
        if !alex.waitForExistence(timeout: 3) {
            let addGuest = app.buttons["Add Guest"]
            XCTAssertTrue(addGuest.waitForExistence(timeout: 4), "Add Guest should exist")
            if !addGuest.isHittable { app.swipeUp() }
            addGuest.tap()
        }
        XCTAssertTrue(
            alex.waitForExistence(timeout: 4) || app.buttons["Remove Alex"].waitForExistence(timeout: 2),
            "Guest Alex should be added"
        )
        let skins = app.switches["Skins"]
        if skins.waitForExistence(timeout: 3) {
            skins.tap()
        } else {
            XCTFail("Skins side-game toggle should exist")
        }
        snap("12_group_play_setup")

        app.buttons["Start Round"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 1'")).firstMatch.waitForExistence(timeout: 10))
        let groupDock = app.buttons["Group"]
        XCTAssertTrue(groupDock.waitForExistence(timeout: 6), "Group button should appear during a group round")
        groupDock.tap()
        XCTAssertTrue(app.buttons["Settle"].waitForExistence(timeout: 6), "Group sheet should show Settle")

        // Score Me at par and Alex one over so skins has a winner.
        let pluses = app.buttons.matching(identifier: "group.stepper.plus")
        XCTAssertTrue(pluses.element(boundBy: 1).waitForExistence(timeout: 5), "Each player should have a plus stepper")
        XCTAssertGreaterThanOrEqual(pluses.count, 2, "Each player should have a plus stepper")
        pluses.element(boundBy: 0).tap()
        pluses.element(boundBy: 1).tap()
        pluses.element(boundBy: 1).tap()

        app.buttons["Settle"].tap()
        sleep(1)
        snap("17_group_settlement")
        let settlementVisible = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'owes' OR label CONTAINS[c] 'square' OR label CONTAINS[c] 'Skins' OR label CONTAINS[c] 'Settle'")).firstMatch
        XCTAssertTrue(settlementVisible.waitForExistence(timeout: 5), "Settlement view should show the side-game result")
    }
}
