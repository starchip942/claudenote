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

    private func wobble(_ p: [CGPoint]) -> [CGPoint] {
        p.enumerated().map { i, q in CGPoint(x: q.x + 1.8 * sin(CGFloat(i) * 0.7), y: q.y + 1.8 * cos(CGFloat(i) * 0.9)) }
    }
    private func walk(_ c: [CGPoint]) -> [CGPoint] {
        zip(c, c.dropFirst()).flatMap { a, b in (0..<25).map { CGPoint(x: a.x + (b.x - a.x) * CGFloat($0) / 25, y: a.y + (b.y - a.y) * CGFloat($0) / 25) } }
    }

    func testShapes() {
        func kind(_ p: [CGPoint]) -> String {
            switch ShapeGuess.from(wobble(p)) {
            case .line: "line"
            case .ellipse: "ellipse"
            case .polygon(let c): "polygon\(c.count)"
            case nil: "none"
            }
        }
        let P = { (x: CGFloat, y: CGFloat) in CGPoint(x: x, y: y) }
        XCTAssertEqual(kind(walk([P(0, 0), P(200, 5)])), "line")
        XCTAssertEqual(kind((0...60).map { let a = CGFloat($0) / 60 * 6.2; return P(100 + 80 * cos(a), 100 + 80 * sin(a)) }), "ellipse")
        XCTAssertEqual(kind((0...60).map { let a = CGFloat($0) / 60 * 6.2; return P(100 + 140 * cos(a), 100 + 60 * sin(a)) }), "ellipse")
        XCTAssertEqual(kind(walk([P(0, 0), P(200, 0), P(200, 120), P(0, 120), P(2, 4)])), "polygon5")
        XCTAssertEqual(kind(walk([P(0, 150), P(90, 0), P(180, 150), P(3, 148)])), "polygon4")
        XCTAssertEqual(kind(walk([P(0, 0), P(0, 200), P(220, 200)])), "polygon3")
        // A gentle curve stays as you drew it.
        XCTAssertEqual(kind((0...40).map { let t = CGFloat($0) / 40; return P(200 * t, 160 * t * t) }), "none")
    }

    func testScribbleIsNotWriting() {
        let P = { (x: CGFloat, y: CGFloat) in CGPoint(x: x, y: y) }
        XCTAssertEqual(Scribble.looksLikeErasing(walk((0..<8).map { P($0 % 2 == 0 ? 0 : 120, CGFloat($0) * 5) })), true)
        XCTAssertEqual(Scribble.looksLikeErasing(walk((0..<10).map { P(CGFloat($0) * 20, $0 % 2 == 0 ? 0 : 40) })), false)
        XCTAssertEqual(Scribble.looksLikeErasing(walk([P(0, 0), P(200, 0)])), false)
    }

    func testSearchIgnoresTurkishAccents() {
        XCTAssertEqual(searchKey("ISI ve SICAKLIK İğne"), searchKey("ısı ve sıcaklık igne"))
    }
}
