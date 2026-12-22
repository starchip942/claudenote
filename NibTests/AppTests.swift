import PencilKit
import XCTest
@testable import Nib

@MainActor
final class AppTests: XCTestCase {
    func testSqueezeReturnsToTheSameTool() {
        let e = Editor()
        for t in [Tool.pen, .highlighter, .lasso, .text] {
            e.select(t)
            e.toggleEraser(); XCTAssertEqual(e.tool, .eraser)
            e.toggleEraser(); XCTAssertEqual(e.tool, t)
        }
    }

    /// The whole trip on the real server, with a throwaway key: share a page, act as Claude, get the writing back.
    func testClaudeConnectorRoundTrip() async throws {
        let b = Bridge(key: Bridge.newKey())
        XCTAssertEqual(b.key.count, 43)
        func claude(_ tool: String, _ args: [String: Any] = [:]) async throws -> [[String: Any]] {
            var r = URLRequest(url: URL(string: b.connectorLink)!)
            r.httpMethod = "POST"
            r.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": args]] as [String: Any])
            let j = try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: r).0) as? [String: Any]
            return (j?["result"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        }
        let nothing = try await claude("look_at_page")
        XCTAssertEqual(nothing.count, 1)

        let c = PageController(page: PageInfo(), editor: Editor())
        c.loadViewIfNeeded()
        let jpeg = try XCTUnwrap(Bridge.jpeg(c.picture(c.page.rect, width: 1109)))
        let info = ScreenInfo(notebook: "n", pageId: c.page.id, rect: c.page.rect, w: 1109, h: 1568, line: 30, title: "Deneme", page: 1, part: false, notes: "")
        try await b.share(info, jpeg: jpeg)
        let seen = try await claude("look_at_page")
        XCTAssertEqual(seen.first?["data"] as? String, jpeg.base64EncodedString())

        _ = try await claude("write_on_page", ["place": "here", "items": [["type": "label", "x": 100, "y": 200, "text": "30^\\circ"], ["x": 1]]])
        let got = try await b.writings(after: 0)
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.meta?.pageId, c.page.id)
        XCTAssertEqual(got.first?.input?.items.count, 1, "The broken item is skipped and the good one kept")
        let rest = try await b.writings(after: got[0].seq)
        XCTAssertTrue(rest.isEmpty)
        await b.stop()
        let after = try await claude("look_at_page")
        XCTAssertEqual(after.count, 1)
    }

    func testNotesLandInEmptySpace() throws {
        let page = PageInfo()
        var map = SpaceMap(cols: 50, rows: 70, cell: 20, filled: Array(repeating: false, count: 3500))
        map.fill(x: 0, y: 0, w: 1000, h: 500)
        let w = try JSONDecoder().decode(PageWriting.self, from: Data(Demo.sample.utf8))
        let (marks, homeless) = Tutor.place(Tutor.convert(w, rect: page.rect, pixels: 1000, page: page), space: map, page: page)
        XCTAssertTrue(homeless.isEmpty)
        XCTAssertEqual(marks.count, 3)
        let note = MarkRenderer.bounds(marks.first { $0.kind == .note }!), hint = MarkRenderer.bounds(marks.first { $0.kind == .hint }!)
        XCTAssertGreaterThanOrEqual(note.minY, 500)
        XCTAssertFalse(note.intersects(hint))
        XCTAssertTrue(page.rect.contains(note))
    }

    func testANoteNeverCoversAFullPage() throws {
        let page = PageInfo()
        // A worksheet: lines of print with gaps too small for the note.
        var map = SpaceMap(cols: 50, rows: 70, cell: 20, filled: Array(repeating: false, count: 3500))
        for y in stride(from: 0.0, to: 1400, by: 180) { map.fill(x: 60, y: y, w: 880, h: 40) }
        let w = try JSONDecoder().decode(PageWriting.self, from: Data(Demo.sample.utf8))
        let (marks, homeless) = Tutor.place(Tutor.convert(w, rect: page.rect, pixels: 1000, page: page), space: map, page: page)
        XCTAssertEqual(homeless.map(\.kind), [.note])
        XCTAssertFalse(marks.contains { $0.kind == .note })
    }

    func testMovingANoteCanBeUndone() {
        let c = PageController(page: PageInfo(), editor: Editor())
        c.loadViewIfNeeded()
        c.undoManager?.groupsByEvent = false
        let m = Mark(kind: .note, steps: [.init(say: "a")])
        c.undoManager?.beginUndoGrouping(); c.marks.set([m], name: "Add"); c.undoManager?.endUndoGrouping()
        var moved = m; moved.origin = CGPoint(x: 50, y: 60)
        c.undoManager?.beginUndoGrouping(); c.marks.put(moved); c.undoManager?.endUndoGrouping()
        c.undoManager?.undo(); XCTAssertEqual(c.marks.items, [m])
        c.undoManager?.redo(); XCTAssertEqual(c.marks.items, [moved])
        c.undoManager?.undo(); c.undoManager?.undo(); XCTAssertTrue(c.marks.items.isEmpty)
    }
}
