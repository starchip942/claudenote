import XCTest
@testable import Nib

final class LogicTests: XCTestCase {
    func testMath() {
        XCTAssertEqual(MathParser.parse("\\frac{a}{b}"), .frac(.text("a"), .text("b")))
        XCTAssertEqual(MathParser.parse("x^2"), .row([.text("x"), .sup(.text("2"))]))
        XCTAssertEqual(MathParser.parse("a_{25}"), .row([.text("a"), .sub(.text("25"))]))
        XCTAssertEqual(MathParser.parse("90^\\circ"), .row([.text("90"), .text("°")]))
        XCTAssertEqual(MathParser.parse("2 \\cdot \\sqrt{3}"), .row([.text("2 · "), .root(.text("3"))]))
        XCTAssertEqual(MathParser.parse("10^{-3}"), .row([.text("10"), .sup(.text("−3"))]))
        // Broken input must still finish.
        for s in ["\\frac{a", "^", "}}", "\\", "{{{", "\\sqrt", "x_"] { _ = MathParser.parse(s) }
    }

    func testImageSizeStaysInLimits() {
        for (w, h) in [(1000.0, 1414.0), (1414, 1000), (300, 2000), (50, 50), (1000, 1)] {
            let s = ClaudeImage.size(width: w, height: h)
            XCTAssertLessThanOrEqual(((s.w + 27) / 28) * ((s.h + 27) / 28), 2400)
            XCTAssertLessThanOrEqual(max(s.w, s.h), 1568)
        }
    }

    func testSpaceMapAvoidsWriting() {
        var map = SpaceMap(cols: 50, rows: 70, cell: 20, filled: Array(repeating: false, count: 3500))
        map.fill(x: 0, y: 0, w: 1000, h: 600)
        let spot = map.spot(x: 100, y: 200, w: 400, h: 200)
        XCTAssertNotNil(spot)
        XCTAssertGreaterThanOrEqual(spot!.y, 600)
        XCTAssertNil(map.spot(x: 0, y: 0, w: 1000, h: 1000))
    }
}
