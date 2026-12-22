import Foundation
import CoreGraphics

enum Paper: String, Codable, CaseIterable, Identifiable {
    case blank, dots, lines, grid
    var id: String { rawValue }
    var name: String {
        switch self {
        case .blank: "Blank"
        case .dots: "Dots"
        case .lines: "Lines"
        case .grid: "Squares"
        }
    }
}

struct PageInfo: Codable, Identifiable, Hashable {
    static let width: CGFloat = 1000
    static let a4: Double = 1414

    var id = UUID().uuidString
    var height = PageInfo.a4
    var paper = Paper.dots
    var pdf: String?
    /// 1-based page in the PDF file.
    var pdfPage: Int?

    var size: CGSize { CGSize(width: Self.width, height: height) }
    var rect: CGRect { CGRect(origin: .zero, size: size) }
}

struct Notebook: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var title = "Untitled"
    var subject: String?
    var created = Date()
    var updated = Date()
    var lastPage = 0
    var pages: [PageInfo] = [PageInfo()]
}

struct Subject: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name: String
}

/// Anything on the page that isn't handwriting: Claude's notes and shapes, and text you type.
struct Mark: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case note, label, hint, ellipse, rect, line, arrow, path, highlight }
    struct Step: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var say = ""
        var calc = ""
    }

    var id = UUID().uuidString
    var kind: Kind
    /// Top left of notes, labels and hints. Shapes use points.
    var origin = CGPoint.zero
    var width: CGFloat = 420
    var points: [CGPoint] = []
    var steps: [Step] = []
    var scale: CGFloat = 1
    var byUser = false
    var revealed = false
    /// Everything Claude wrote in one answer shares a batch, so it can be undone together.
    var batch = ""

    var isText: Bool { kind == .note || kind == .label || kind == .hint }
}
