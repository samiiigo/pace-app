import XCTest

final class PaceUITests: XCTestCase {
    func testLaunchShowsToday() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No sessions today"].exists)
        XCTAssertFalse(app.staticTexts["Up next"].exists)
        XCTAssertFalse(app.staticTexts["Upcoming sessions"].exists)
        XCTAssertFalse(app.staticTexts["Schedule check"].exists)

        app.buttons["View activity and sync log"].tap()
        XCTAssertTrue(app.staticTexts["No sync activity yet"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Account & appearance"].waitForExistence(timeout: 5))
        app.buttons["Activity"].tap()
        XCTAssertTrue(app.staticTexts["No sync activity yet"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Account & appearance"].waitForExistence(timeout: 5))
    }

    func testWeekNavigation() {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Week"].tap()
        XCTAssertTrue(app.buttons["Next week"].waitForExistence(timeout: 5))
        app.buttons["Next week"].tap()
        app.buttons["Previous week"].tap()
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: 5))
    }

    func testInboxNavigation() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["inboxTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Search assignments or courses"].exists)
        XCTAssertTrue(app.buttons["Add assignment"].exists)
    }

    func testManualAssignmentOpensDetailAndKeepsEstimate() {
        let app = XCUIApplication()
        app.launch()
        let (assignmentName, row) = openManualAssignment(in: app)
        let heading = app.staticTexts["assignmentTitle"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(heading.label, assignmentName)
        XCTAssertTrue(app.staticTexts["No due date"].exists)
        XCTAssertTrue(app.staticTexts["No steps available"].exists)

        app.buttons["Edit estimate"].tap()
        let minutes = app.textFields["Minutes"]
        XCTAssertTrue(minutes.waitForExistence(timeout: 5))
        minutes.tap()
        minutes.typeText("75")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["75 min"].waitForExistence(timeout: 5))

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["75 min"].waitForExistence(timeout: 5))

        app.buttons["Edit estimate"].tap()
        let slider = app.sliders.firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 0.5)
        let adjusted = minutes.value as? String
        XCTAssertNotEqual(adjusted, "75")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["75 min"].waitForExistence(timeout: 5))
    }

    func testFocusKeepsPausedTimeAndSavesEffort() {
        let app = XCUIApplication()
        app.launch()
        let (assignmentName, _) = openManualAssignment(in: app)
        let stepName = "Review \(assignmentName)"
        app.buttons["Edit steps"].tap()
        app.buttons["Add step"].tap()
        let step = app.descendants(matching: .any)["stepDraftTitle"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        step.tap()
        step.typeText(stepName)
        app.buttons["Save"].tap()

        app.buttons["Start next step"].tap()
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[stepName].exists)
        pause.tap()
        let elapsed = app.staticTexts["focusElapsed"]
        let pausedValue = elapsed.value as? String
        XCTAssertNotNil(pausedValue)
        app.buttons["Close"].tap()
        let reopen = app.buttons["Return to Focus"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        reopen.tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        XCTAssertEqual(elapsed.value as? String, pausedValue)

        app.buttons["Resume"].tap()
        app.buttons["End session"].tap()
        let confirm = app.buttons["Confirm effort"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()

        let start = app.buttons["Start next step"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        app.buttons["Log time"].tap()
        let minutes = app.textFields["Minutes"]
        XCTAssertTrue(minutes.waitForExistence(timeout: 5))
        minutes.tap()
        minutes.typeText("12")
        app.buttons["Save"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))

        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Today"].tap()
        app.buttons["View activity and sync log"].tap()
        XCTAssertTrue(app.staticTexts["Logged study time"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: stepName).count, 2)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "12 min ·")).firstMatch.exists)
    }

    private func openManualAssignment(in app: XCUIApplication) -> (String, XCUIElement) {
        app.buttons["Inbox"].tap()
        let add = app.buttons["Add assignment"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()

        let assignmentName = "Lab \(UUID().uuidString.prefix(6))"
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(assignmentName)
        let course = app.textFields["Course"]
        course.tap()
        course.typeText("Software Engineering")
        app.buttons["Save"].tap()

        let row = app.buttons.containing(.staticText, identifier: assignmentName).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["assignmentTitle"].waitForExistence(timeout: 5))
        return (assignmentName, row)
    }
}
