import Observation
import PencilKit
import SwiftUI

enum Tool: String, Codable { case pen, highlighter, eraser, lasso, text }

struct ToolSettings: Codable, Equatable {
    enum Pen: String, Codable, CaseIterable, Identifiable {
        case ball, fountain, pencil
        var id: String { rawValue }
        var name: String { switch self { case .ball: "Ballpoint"; case .fountain: "Fountain"; case .pencil: "Pencil" } }
        var ink: PKInkingTool.InkType { switch self { case .ball: .monoline; case .fountain: .fountainPen; case .pencil: .pencil } }
    }
    var pen = Pen.ball
    var penWidth = 3.2
    var penColors = ["#18222D", "#2747B0", "#C62F3B"]
    var penColor = 0
    var markerWidth = 26.0
    var markerColors = ["#FFD84D", "#8FE3A8", "#FF9EBB"]
    var markerColor = 0
    var eraseWhole = true
    var eraserWidth = 24.0

    static func load() -> ToolSettings {
        UserDefaults.standard.data(forKey: "tools").flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "tools") }

    func pkTool(_ t: Tool) -> PKTool {
        switch t {
        case .pen, .text: PKInkingTool(pen.ink, color: UIColor(hex: penColors[penColor]), width: penWidth)
        case .highlighter: PKInkingTool(.marker, color: UIColor(hex: markerColors[markerColor]).withAlphaComponent(0.6), width: markerWidth)
        case .eraser: eraseWhole ? PKEraserTool(.vector) : PKEraserTool(.bitmap, width: eraserWidth)
        case .lasso: PKLassoTool()
        }
    }
}

/// What the writing screen is doing right now. The toolbar reads it; the page follows it.
@MainActor @Observable
final class Editor {
    private(set) var tool = Tool.pen
    @ObservationIgnored private var beforeEraser = Tool.pen
    var settings = ToolSettings.load() { didSet { if settings != oldValue { settings.save(); page?.applyTool() } } }
    var writing = false
    var canUndo = false
    var canRedo = false
    var index = 0
    var count = 1
    var showClaude = true { didSet { page?.applyVisibility() } }
    /// The text box open for editing.
    var editing: Mark?
    @ObservationIgnored weak var page: PageController? { didSet { page?.applyTool(); page?.applyVisibility(); refreshUndo() } }

    func select(_ t: Tool) {
        if t == .eraser, tool != .eraser { beforeEraser = tool }
        tool = t
        page?.applyTool()
    }

    /// Squeeze: eraser, then squeeze again for exactly the tool you had.
    func toggleEraser() { select(tool == .eraser ? beforeEraser : .eraser) }

    func refreshUndo() {
        canUndo = page?.undoManager?.canUndo ?? false
        canRedo = page?.undoManager?.canRedo ?? false
    }

    func undo() { page?.undoManager?.undo(); refreshUndo() }
    func redo() { page?.undoManager?.redo(); refreshUndo() }
}
