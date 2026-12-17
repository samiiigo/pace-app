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
    }

    func testInboxNavigation() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["inboxTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Search assignments or courses"].exists)
        XCTAssertTrue(app.buttons["Add assignment"].exists)
    }
}
