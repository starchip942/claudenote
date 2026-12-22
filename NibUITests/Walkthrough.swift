import XCTest

final class Walkthrough: XCTestCase {
    let app = XCUIApplication()

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }

    override func setUp() { continueAfterFailure = true; XCUIDevice.shared.orientation = .portrait }

    func testLibrary() {
        app.launchArguments = ["-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["notebook"].firstMatch.waitForExistence(timeout: 20))
        sleep(2); shot("1-library")
        app.buttons["notebook"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 10))
        sleep(1); shot("2-page")
        app.buttons["tool.pen"].tap(); sleep(1); shot("3-pen-options")
    }

    func testClaudeWritesAndNotesMove() {
        app.launchArguments = ["-demo", "-open", "-answer"]
        app.launch()
        XCTAssertTrue(app.buttons["claude"].waitForExistence(timeout: 20))
        sleep(6); shot("4-answer")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.52))
        from.tap(); sleep(1); shot("5-selected")
        from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)))
        sleep(1); shot("6-moved")
        XCTAssertTrue(app.buttons["undo"].isEnabled)
        app.buttons["claude"].tap(); sleep(1); shot("7-claude-panel")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2); shot("8-landscape")
    }

    func testDrawAndPages() {
        app.launchArguments = ["-demo", "-open", "-fingerDraw"]
        app.launch()
        XCTAssertTrue(app.buttons["tool.pen"].waitForExistence(timeout: 20))
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.8)))
        sleep(2); shot("9-drawn")
        XCTAssertTrue(app.buttons["undo"].isEnabled)
        app.buttons["more"].tap(); sleep(1); shot("10-menu")
        app.buttons["Add page here"].tap(); sleep(2)
        app.buttons["pages"].tap(); sleep(2); shot("11-pages")
    }
}
