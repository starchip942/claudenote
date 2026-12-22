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

    func testStreamIsPutBackTogether() throws {
        var r = StreamReader()
        var writing: PageWriting?, text = ""
        for l in [
            #"{"type":"message_start","message":{}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Mer"}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"haba"}}"#,
            #"{"type":"content_block_stop","index":1}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t1","name":"write_on_page","input":{}}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"place\":\"here\",\"items\":[{\"type\":\"label\",\"x\":10,"}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"\"y\":20,\"text\":\"30^\\\\circ\"},{\"x\":1}]}"}}"#,
            #"{"type":"content_block_stop","index":2}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#,
            #"{"type":"message_stop"}"#,
        ] {
            for e in try r.read(Data(l.utf8)) {
                switch e { case .text(let t): text += t; case .writing(let w): writing = w }
            }
        }
        XCTAssertEqual(text, "Merhaba")
        XCTAssertTrue(r.finished)
        XCTAssertEqual(r.blocks[0]["signature"] as? String, "abc")
        XCTAssertEqual(writing?.items.count, 1, "The broken item is skipped and the good one kept")
        XCTAssertEqual(writing?.items.first?.text, "30^\\circ")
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
