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
        if app.buttons["claude.open"].exists { app.buttons["claude.open"].tap(); sleep(12); shot("7a-claude-connect"); app.buttons["claude.added"].tap() }
        sleep(12); shot("7b-claude-chat")
        XCTAssertTrue(app.staticTexts["Claude can see this page"].exists)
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
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap(); sleep(1)
        app.buttons["insert"].tap(); sleep(1); shot("10b-insert")
        app.buttons["New page"].tap(); sleep(2)
        app.buttons["bookmark"].tap()
        app.buttons["pages"].tap(); sleep(2); shot("11-pages")
    }

    func testTypingTapeAndSearch() {
        app.launchArguments = ["-demo", "-open", "-fingerDraw"]
        app.launch()
        XCTAssertTrue(app.buttons["tool.tape"].waitForExistence(timeout: 20))
        app.buttons["tool.tape"].tap()
        let at = { (x: Double, y: Double) in self.app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        at(0.1, 0.6).press(forDuration: 0.05, thenDragTo: at(0.6, 0.6))
        sleep(1)
        app.buttons["tool.text"].tap()
        at(0.15, 0.7).tap()
        let field = app.textViews["text.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Diskriminant sifirsa kokler esit")
        sleep(1); shot("12-typing")
        at(0.8, 0.45).tap(); sleep(1)
        XCTAssertFalse(field.exists)
        shot("13-tape-and-text")
        app.buttons["Back to notebooks"].tap(); sleep(1)
        app.buttons["Search"].tap()
        let box = app.searchFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap(); box.typeText("diskriminant"); sleep(2); shot("14-search")
    }

    func testPDF() {
        app.launchArguments = ["-demo", "-pdf"]
        app.launch()
        XCTAssertTrue(app.buttons["pages"].waitForExistence(timeout: 20))
        sleep(2); shot("15-pdf")
        app.buttons["bookmark"].tap()
        app.swipeLeft(); sleep(1); shot("16-pdf-next")
        app.buttons["pages"].tap(); sleep(2); shot("17-pdf-pages")
        if app.buttons["Contents"].exists { app.buttons["Contents"].tap(); sleep(1); shot("18-pdf-contents") }
    }
}
