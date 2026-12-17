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
        app.buttons["Back to Today"].tap()

        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Account & appearance"].waitForExistence(timeout: 5))
        app.buttons["Activity"].tap()
        XCTAssertTrue(app.staticTexts["No sync activity yet"].waitForExistence(timeout: 5))
        app.buttons["Back to Settings"].tap()
        XCTAssertTrue(app.staticTexts["Account & appearance"].waitForExistence(timeout: 5))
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

        app.buttons["assignmentBack"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["75 min"].waitForExistence(timeout: 5))
    }
}
