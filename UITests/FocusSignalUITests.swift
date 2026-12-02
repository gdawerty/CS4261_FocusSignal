import XCTest

final class FocusSignalUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()
    }

    private func startDemo() {
        XCTAssertTrue(app.buttons["setupSession"].waitForExistence(timeout: 10))
        app.buttons["setupSession"].tap()
        let start = app.buttons["startFocusSession"]
        for _ in 0..<4 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isHittable)
        start.tap()
        XCTAssertTrue(app.staticTexts["activeSession"].waitForExistence(timeout: 5))
    }

    private func startShortcutsSession() {
        XCTAssertTrue(app.buttons["setupSession"].waitForExistence(timeout: 10))
        app.buttons["setupSession"].tap()
        let mode = app.segmentedControls["sessionMode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.buttons["Shortcuts"].tap()
        XCTAssertFalse(app.textFields["participantCode"].exists, "Participant codes must not be entered manually")
        let start = app.buttons["startFocusSession"]
        for _ in 0..<5 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isHittable)
        start.tap()
        XCTAssertTrue(app.staticTexts["activeSession"].waitForExistence(timeout: 5))
    }

    private func selectExperimentCondition(_ title: String) {
        let condition = app.segmentedControls["experimentCondition"]
        for _ in 0..<5 where !condition.isHittable { app.swipeUp() }
        XCTAssertTrue(condition.waitForExistence(timeout: 5))
        condition.buttons[title].tap()
    }

    private func openTestingPanel() {
        let panel = app.buttons["testingPanel"]
        for _ in 0..<3 where !panel.isHittable { app.swipeUp() }
        panel.tap()
        XCTAssertTrue(app.buttons["simulate.video"].waitForExistence(timeout: 5))
    }

    func testDemoIgnoresProductiveAppsAndPersistsGoBackResults() {
        startDemo()
        openTestingPanel()
        app.buttons["simulate.productive"].tap()
        XCTAssertTrue(app.staticTexts["attemptCount"].label.contains("0"))
        app.buttons["simulate.video"].tap()
        app.buttons["simulate.feed"].tap()
        XCTAssertFalse(app.staticTexts["frictionTitle"].exists)
        app.buttons["simulate.forum"].tap()
        XCTAssertTrue(app.staticTexts["frictionTitle"].waitForExistence(timeout: 5))
        app.buttons["friction.goBack"].tap()
        XCTAssertTrue(
            app.staticTexts["frictionTitle"].waitForNonExistence(timeout: 10),
            "Go Back should dismiss the intervention before navigating the underlying session"
        )
        XCTAssertTrue(app.buttons["simulate.video"].waitForExistence(timeout: 5))
        let backToSession = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backToSession.waitForExistence(timeout: 5))
        XCTAssertTrue(backToSession.isHittable)
        backToSession.tap()
        let end = app.buttons["endSession"]
        for _ in 0..<4 where !end.isHittable { app.swipeUp() }
        end.tap()
        XCTAssertTrue(app.navigationBars["Session results"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["results.goBack"].label.contains("100%"))
        let taskReturnPicker = app.descendants(matching: .any)["taskReturnPicker"]
        for _ in 0..<4 where !taskReturnPicker.isHittable { app.swipeUp() }
        XCTAssertTrue(taskReturnPicker.waitForExistence(timeout: 5))
        taskReturnPicker.tap()
        let yesOption = app.buttons["Yes"]
        XCTAssertTrue(yesOption.waitForExistence(timeout: 5))
        yesOption.tap()
        let autosaveStatus = app.staticTexts["feedback.autosaveStatus"]
        for _ in 0..<4 where !autosaveStatus.isHittable { app.swipeUp() }
        XCTAssertTrue(autosaveStatus.waitForExistence(timeout: 5))
        XCTAssertTrue(autosaveStatus.isHittable)
        XCTAssertTrue(autosaveStatus.label.contains("saved"))
        XCTAssertFalse(app.buttons["saveRatings"].exists, "Feedback should not require a manual save button")
        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        let recentSession = app.buttons.containing(.staticText, identifier: "Studying").firstMatch
        for _ in 0..<5 where !recentSession.exists { app.swipeUp() }
        XCTAssertTrue(recentSession.waitForExistence(timeout: 5))
        recentSession.tap()
        XCTAssertTrue(app.descendants(matching: .any)["results.goBack"].label.contains("100%"))
        let restoredTaskReturn = app.descendants(matching: .any)["taskReturnPicker"]
        for _ in 0..<8 where !restoredTaskReturn.isHittable { app.swipeUp() }
        XCTAssertTrue(restoredTaskReturn.waitForExistence(timeout: 5))
        XCTAssertTrue(restoredTaskReturn.label.contains("Yes"), "Auto-saved feedback should persist after relaunch")
    }

    func testContinueExemptionSurvivesRelaunchAndOtherAppCanTrigger() {
        startDemo()
        openTestingPanel()
        app.buttons["triggerNow"].tap()
        XCTAssertTrue(app.buttons["friction.continue"].waitForExistence(timeout: 5))
        app.buttons["friction.continue"].tap()
        XCTAssertTrue(app.staticTexts["Why do you want to continue?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["continueReason.needSomething"].exists)
        app.buttons["continueReason.needSomething"].tap()
        // Force chooses the first available app (feed), because selected demo IDs are sorted.
        app.buttons["simulate.feed"].tap()
        XCTAssertTrue(app.staticTexts["demoFeedback"].label.contains("Allowed until"))
        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        XCTAssertTrue(app.staticTexts["activeSession"].waitForExistence(timeout: 5))
        openTestingPanel()
        app.buttons["simulate.feed"].tap()
        XCTAssertTrue(app.staticTexts["demoFeedback"].label.contains("Allowed until"))
        app.buttons["triggerNow"].tap()
        XCTAssertTrue(app.buttons["friction.goBack"].waitForExistence(timeout: 5))
        app.buttons["friction.goBack"].tap()
        XCTAssertTrue(app.staticTexts["triggerCount"].label.contains("2"))
    }

    func testZeroDecisionSessionDoesNotShowMisleadingPercentages() {
        startDemo()
        let end = app.buttons["endSession"]
        for _ in 0..<4 where !end.isHittable { app.swipeUp() }
        end.tap()
        XCTAssertTrue(app.navigationBars["Session results"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["results.goBack"].label.contains("—"))
        XCTAssertTrue(app.descendants(matching: .any)["results.continue"].label.contains("—"))
        let taskReturn = app.descendants(matching: .any)["taskReturnPicker"]
        let endReason = app.descendants(matching: .any)["endReasonPicker"]
        for _ in 0..<8 where !endReason.exists { app.swipeUp() }
        XCTAssertTrue(taskReturn.waitForExistence(timeout: 5))
        XCTAssertTrue(endReason.exists)
    }

    func testPastSessionRowImmediatelyOpensResults() {
        startDemo()
        let end = app.buttons["endSession"]
        for _ in 0..<4 where !end.isHittable { app.swipeUp() }
        end.tap()
        XCTAssertTrue(app.navigationBars["Session results"].waitForExistence(timeout: 5))
        let done = app.buttons["resultsDone"]
        for _ in 0..<8 where !done.isHittable { app.swipeUp() }
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(app.buttons["setupSession"].waitForExistence(timeout: 5), "Done should return to the home screen")

        let allSessions = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "View All Past Sessions")
        ).firstMatch
        for _ in 0..<10 where !allSessions.exists { app.swipeUp() }
        for _ in 0..<3 where !allSessions.isHittable { app.swipeUp() }
        XCTAssertTrue(allSessions.waitForExistence(timeout: 5))
        XCTAssertTrue(allSessions.isHittable)
        allSessions.tap()
        XCTAssertTrue(app.navigationBars["All Past Sessions"].waitForExistence(timeout: 5))

        let sessionRow = app.buttons["pastSessionRow"].firstMatch
        XCTAssertTrue(sessionRow.waitForExistence(timeout: 5))
        sessionRow.tap()
        XCTAssertTrue(app.navigationBars["Session results"].waitForExistence(timeout: 5))
        let resultsDone = app.buttons["resultsDone"]
        for _ in 0..<8 where !resultsDone.isHittable { app.swipeUp() }
        XCTAssertTrue(resultsDone.isHittable)
    }

    func testManagedPresetPersistsAndItsSelectedAliasProducesTestEvents() {
        let manage = app.buttons["manageDistractingApps"]
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        manage.tap()

        let addMenu = app.buttons["addAppProfile"]
        XCTAssertTrue(addMenu.waitForExistence(timeout: 5))
        addMenu.tap()
        let instagramPreset = app.buttons["Instagram"]
        XCTAssertTrue(instagramPreset.waitForExistence(timeout: 5))
        instagramPreset.tap()
        XCTAssertTrue(app.buttons["appProfile.edit.instagram"].waitForExistence(timeout: 5))

        // Profiles are stored separately from sessions and survive normal relaunches.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        app.buttons["manageDistractingApps"].tap()
        XCTAssertTrue(app.buttons["appProfile.edit.instagram"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["setupSession"].tap()
        let instagramSelection = app.switches["setupApp.instagram"]
        for _ in 0..<5 where !instagramSelection.isHittable { app.swipeUp() }
        XCTAssertTrue(instagramSelection.waitForExistence(timeout: 5))
        XCTAssertEqual(instagramSelection.value as? String, "1", "New profiles are selected by default")
        let start = app.buttons["startFocusSession"]
        for _ in 0..<5 where !start.isHittable { app.swipeUp() }
        start.tap()
        XCTAssertTrue(app.staticTexts["activeSession"].waitForExistence(timeout: 5))

        openTestingPanel()
        let instagramEvent = app.buttons["simulate.instagram"]
        XCTAssertTrue(instagramEvent.waitForExistence(timeout: 5))
        instagramEvent.tap()
        XCTAssertTrue(app.staticTexts["attemptCount"].label.contains("1"))
    }

    func testAutomationGuideVerificationRequestPersistsAndCanBeCancelled() {
        let manage = app.buttons["manageDistractingApps"]
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        manage.tap()

        let setup = app.buttons["automationSetup.feed"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        setup.tap()
        XCTAssertTrue(app.staticTexts["Before you start"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Create one automation for Social feed")).firstMatch.exists)

        let verify = app.buttons["automation.verify.feed"]
        for _ in 0..<6 where !verify.isHittable { app.swipeUp() }
        XCTAssertTrue(verify.waitForExistence(timeout: 5))
        XCTAssertTrue(verify.isHittable)
        verify.tap()
        XCTAssertTrue(app.staticTexts["Waiting for app open"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        app.buttons["manageDistractingApps"].tap()
        app.buttons["automationSetup.feed"].tap()
        let waitingStatus = app.staticTexts["Waiting for app open"]
        let cancel = app.buttons["automation.cancelVerification"]
        for _ in 0..<8 where !cancel.isHittable { app.swipeUp() }
        XCTAssertTrue(waitingStatus.waitForExistence(timeout: 5),
                      "The outstanding verification request is local and survives relaunch")
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(app.staticTexts["Not verified"].waitForExistence(timeout: 5))
    }

    func testShortcutURLEventsOpenFrictionAtConfiguredThreshold() {
        startShortcutsSession()
        // The accessibility element type differs across iOS versions.
        let shortcutLink = app.descendants(matching: .any)["shortcutTestLink"]
        for _ in 0..<5 where !shortcutLink.isHittable { app.swipeUp() }
        XCTAssertTrue(shortcutLink.waitForExistence(timeout: 5))

        shortcutLink.tap()
        XCTAssertFalse(app.staticTexts["frictionTitle"].exists)
        shortcutLink.tap()
        XCTAssertFalse(app.staticTexts["frictionTitle"].exists)
        shortcutLink.tap()

        XCTAssertTrue(app.staticTexts["frictionTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reportedIntent.distracting"].exists)
        app.buttons["reportedIntent.distracting"].tap()
        XCTAssertTrue(app.buttons["friction.goBack"].exists)
        XCTAssertTrue(app.buttons["friction.continue"].exists)
        app.buttons["friction.continue"].tap()
        XCTAssertTrue(app.buttons["continueReason.takingBreak"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["continueReason.cancel"].exists)
        app.buttons["continueReason.cancel"].tap()
        app.buttons["friction.goBack"].tap()

        // A later reported selected-app event is follow-up evidence even while cooldown
        // prevents it from becoming another intervention trigger.
        shortcutLink.tap()
        let end = app.buttons["endSession"]
        for _ in 0..<5 where !end.isHittable { app.swipeUp() }
        end.tap()
        XCTAssertTrue(app.navigationBars["Session results"].waitForExistence(timeout: 5))
        // The follow-up metrics are below the first results sections in a List, so
        // they are not in the accessibility tree until their rows are brought onscreen.
        let reopenedMetric = app.descendants(matching: .any)["results.reopened"]
        for _ in 0..<8 where !reopenedMetric.exists { app.swipeUp() }
        XCTAssertTrue(reopenedMetric.waitForExistence(timeout: 5))
        XCTAssertTrue(reopenedMetric.label.contains("1"))
        XCTAssertTrue(app.descendants(matching: .any)["results.noReopen"].label.contains("0"))
    }

    func testEveryOpenConditionIntervenesOnFirstReportedOpen() {
        XCTAssertTrue(app.buttons["setupSession"].waitForExistence(timeout: 10))
        app.buttons["setupSession"].tap()
        let mode = app.segmentedControls["sessionMode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.buttons["Shortcuts"].tap()
        selectExperimentCondition("Every Open")
        let start = app.buttons["startFocusSession"]
        for _ in 0..<5 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isHittable)
        start.tap()
        XCTAssertTrue(app.staticTexts["activeSession"].waitForExistence(timeout: 5))

        let shortcutLink = app.descendants(matching: .any)["shortcutTestLink"]
        for _ in 0..<5 where !shortcutLink.isHittable { app.swipeUp() }
        XCTAssertTrue(shortcutLink.waitForExistence(timeout: 5))
        shortcutLink.tap()
        XCTAssertTrue(app.staticTexts["frictionTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reportedIntent.distracting"].exists)
    }
}
