import XCTest

final class PaceUITests: XCTestCase {
    func testLaunchShowsToday() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Up next"].exists)
        XCTAssertTrue(app.buttons["Start focus"].exists)
    }

    func testInboxNavigation() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Inbox"].tap()
        XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Assignments"].exists)
    }
}
