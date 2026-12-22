import Foundation

// Pure logic with no UIKit, so it can be tested anywhere.

// MARK: Small maths language

/// Calculations arrive as short LaTeX-like text: \frac{a}{b}, \sqrt{x}, x^2, a_{25}, \cdot, \pi.
indirect enum MathNode: Equatable {
    case text(String)
    case row([MathNode])
    case frac(MathNode, MathNode)
    case root(MathNode)
    case sup(MathNode)
    case sub(MathNode)
}

struct MathParser {
    private let chars: [Character]
    private var i = 0

    static let symbols: [String: String] = [
        "cdot": "·", "times": "×", "div": "÷", "pm": "±", "mp": "∓", "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥",
        "ne": "≠", "neq": "≠", "approx": "≈", "equiv": "≡", "pi": "π", "theta": "θ", "alpha": "α", "beta": "β",
        "gamma": "γ", "lambda": "λ", "mu": "μ", "omega": "ω", "phi": "φ", "rho": "ρ", "sigma": "σ", "Delta": "Δ",
        "Omega": "Ω", "Sigma": "Σ", "sum": "Σ", "int": "∫", "infty": "∞", "to": "→", "rightarrow": "→",
        "Rightarrow": "⇒", "leftrightarrow": "↔", "rightleftharpoons": "⇌", "in": "∈", "notin": "∉", "cup": "∪",
        "cap": "∩", "subset": "⊂", "emptyset": "∅", "angle": "∠", "perp": "⊥", "parallel": "∥", "circ": "°",
        "degree": "°", "ldots": "…", "dots": "…", "sin": "sin", "cos": "cos", "tan": "tan", "cot": "cot",
        "log": "log", "ln": "ln", "lim": "lim", "quad": "  ", "therefore": "∴",
    ]

    init(_ s: String) { chars = Array(s.replacingOccurrences(of: "$", with: "")) }

    static func parse(_ s: String) -> MathNode {
        var p = MathParser(s)
        return p.row(untilBrace: false)
    }

    private mutating func row(untilBrace: Bool) -> MathNode {
        var out: [MathNode] = []
        var run = ""
        func flushed(_ out: inout [MathNode], _ run: inout String) {
            if !run.isEmpty { out.append(.text(run)); run = "" }
        }
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "}":
                i += 1
                if untilBrace { flushed(&out, &run); return out.count == 1 ? out[0] : .row(out) }
            case "{":
                i += 1
                flushed(&out, &run)
                out.append(row(untilBrace: true))
            case "^", "_":
                i += 1
                flushed(&out, &run)
                let body = argument()
                if c == "^", body == .text("°") { out.append(body) } else { out.append(c == "^" ? .sup(body) : .sub(body)) }
            case "\\":
                i += 1
                var name = ""
                while i < chars.count, chars[i].isASCII, chars[i].isLetter { name.append(chars[i]); i += 1 }
                switch name {
                case "frac", "dfrac", "tfrac":
                    flushed(&out, &run)
                    let a = argument(), b = argument()
                    out.append(.frac(a, b))
                case "sqrt":
                    flushed(&out, &run)
                    out.append(.root(argument()))
                case "text", "mathrm", "mathbf", "operatorname", "overline", "vec":
                    flushed(&out, &run)
                    out.append(argument())
                case "left", "right", "displaystyle":
                    break
                case "":
                    // An escaped symbol such as \% or a spacing command such as \,
                    if i < chars.count { run.append(",;:! ".contains(chars[i]) ? " " : chars[i]); i += 1 }
                default:
                    run += Self.symbols[name] ?? name
                }
            default:
                run.append(c == "*" ? "·" : c == "-" ? "−" : c)
                i += 1
            }
        }
        flushed(&out, &run)
        return out.count == 1 ? out[0] : .row(out)
    }

    /// One group in braces, one command, or a single character.
    private mutating func argument() -> MathNode {
        while i < chars.count, chars[i] == " " { i += 1 }
        guard i < chars.count else { return .text("") }
        if chars[i] == "{" { i += 1; return row(untilBrace: true) }
        if chars[i] == "\\" {
            var j = i + 1
            while j < chars.count, chars[j].isASCII, chars[j].isLetter { j += 1 }
            let name = String(chars[(i + 1)..<j])
            if let symbol = Self.symbols[name] { i = j; return .text(symbol) }
        }
        // x^-1 reads as a negative power.
        if chars[i] == "-", i + 1 < chars.count { i += 2; return .text("−" + String(chars[i - 1])) }
        i += 1
        return .text(String(chars[i - 1]))
    }
}

// MARK: Picture size for Claude

enum ClaudeImage {
    /// The size of picture to send. It stays inside the API's limits, so the pixel
    /// coordinates that come back need no correction.
    static func size(width: Double, height: Double, maxEdge: Int = 1568, maxTokens: Int = 2400) -> (w: Int, h: Int) {
        guard width > 0, height > 0 else { return (1, 1) }
        func fits(_ w: Int, _ h: Int) -> Bool {
            let cw = (w + 27) / 28, ch = (h + 27) / 28
            return cw * 28 <= maxEdge && ch * 28 <= maxEdge && cw * ch <= maxTokens
        }
        let ratio = height / width
        var lo = 1, hi = maxEdge + 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if fits(mid, max(1, Int((Double(mid) * ratio).rounded()))) { lo = mid } else { hi = mid }
        }
        return (lo, max(1, Int((Double(lo) * ratio).rounded())))
    }
}

// MARK: Finding empty space

/// A coarse map of which parts of a page already hold something.
struct SpaceMap {
    let cols: Int, rows: Int
    /// Page units per cell.
    let cell: Double
    private(set) var filled: [Bool]
    private var sums: [Int] = []

    init(cols: Int, rows: Int, cell: Double, filled: [Bool]) {
        self.cols = cols; self.rows = rows; self.cell = cell; self.filled = filled
        rebuild()
    }

    private mutating func rebuild() {
        sums = Array(repeating: 0, count: (cols + 1) * (rows + 1))
        for r in 0..<rows { for c in 0..<cols {
            sums[(r + 1) * (cols + 1) + c + 1] = (filled[r * cols + c] ? 1 : 0)
                + sums[r * (cols + 1) + c + 1] + sums[(r + 1) * (cols + 1) + c] - sums[r * (cols + 1) + c]
        } }
    }

    mutating func fill(x: Double, y: Double, w: Double, h: Double) {
        let c0 = max(0, Int(x / cell)), c1 = min(cols, Int((x + w) / cell) + 1)
        let r0 = max(0, Int(y / cell)), r1 = min(rows, Int((y + h) / cell) + 1)
        guard c0 < c1, r0 < r1 else { return }
        for r in r0..<r1 { for c in c0..<c1 { filled[r * cols + c] = true } }
        rebuild()
    }

    private func count(_ c0: Int, _ r0: Int, _ c1: Int, _ r1: Int) -> Int {
        let s = cols + 1
        return sums[r1 * s + c1] - sums[r0 * s + c1] - sums[r1 * s + c0] + sums[r0 * s + c0]
    }

    /// The empty spot closest to where the box was asked for, or nil when nothing fits.
    func spot(x: Double, y: Double, w: Double, h: Double) -> (x: Double, y: Double)? {
        let bw = Int((w / cell).rounded(.up)), bh = Int((h / cell).rounded(.up))
        guard bw > 0, bh > 0, bw <= cols, bh <= rows else { return nil }
        let wantC = min(max(0, Int((x / cell).rounded())), cols - bw)
        let wantR = min(max(0, Int((y / cell).rounded())), rows - bh)
        var best: (Int, Int)?, bestCost = Int.max
        for r in 0...(rows - bh) { for c in 0...(cols - bw) {
            let cost = (r - wantR) * (r - wantR) + (c - wantC) * (c - wantC)
            if cost < bestCost, count(c, r, c + bw, r + bh) == 0 { best = (c, r); bestCost = cost }
        } }
        return best.map { (Double($0.0) * cell, Double($0.1) * cell) }
    }
}

// MARK: Pen shapes

/// Turns a rough shape into the clean one it was meant to be.
enum ShapeGuess: Equatable {
    case line(CGPoint, CGPoint)
    case ellipse(CGRect)
    case polygon([CGPoint])

    static func from(_ p: [CGPoint]) -> ShapeGuess? {
        guard p.count > 3, let a = p.first, let b = p.last else { return nil }
        let xs = p.map(\.x), ys = p.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let diag = hypot(box.width, box.height)
        guard diag > 24 else { return nil }
        let length = zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        let chord = hypot(b.x - a.x, b.y - a.y)

        if chord > diag * 0.85, p.allSatisfy({ off($0, a, b) < chord * 0.07 + 2 }) { return straight(a, b) }

        guard chord < length * 0.18 else {
            // An open figure with corners, such as axes or an angle.
            let c = simplify(p, diag * 0.07)
            guard c.count >= 3, c.count <= 6 else { return nil }
            // A smooth curve keeps gaining corners as you look closer. Real corners don't.
            return simplify(p, diag * 0.03).count == c.count ? .polygon(c) : nil
        }

        // Closed: how evenly does it follow an oval?
        if box.width > 12, box.height > 12 {
            let r = p.map { hypot(($0.x - box.midX) / (box.width / 2), ($0.y - box.midY) / (box.height / 2)) }
            let mean = r.reduce(0, +) / CGFloat(r.count)
            let spread = (r.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / CGFloat(r.count)).squareRoot()
            if spread < 0.075 {
                if abs(box.width - box.height) < max(box.width, box.height) * 0.15 {
                    let d = (box.width + box.height) / 2
                    return .ellipse(CGRect(x: box.midX - d / 2, y: box.midY - d / 2, width: d, height: d))
                }
                return .ellipse(box)
            }
        }

        // Start from the point farthest from the middle, which is a corner.
        let far = p.indices.max { hypot(p[$0].x - box.midX, p[$0].y - box.midY) < hypot(p[$1].x - box.midX, p[$1].y - box.midY) }!
        let loop = Array(p[far...]) + Array(p[..<far]) + [p[far]]
        var c = simplify(loop, diag * 0.075)
        c.removeLast()
        c = c.enumerated().filter { i, q in
            let n = c[(i + 1) % c.count]
            return hypot(q.x - n.x, q.y - n.y) > diag * 0.12
        }.map(\.element)
        guard (3...6).contains(c.count) else { return nil }
        if c.count == 4 {
            let square = (0..<4).allSatisfy { i in
                let q = c[i], u = c[(i + 3) % 4], v = c[(i + 1) % 4]
                let d1 = CGPoint(x: u.x - q.x, y: u.y - q.y), d2 = CGPoint(x: v.x - q.x, y: v.y - q.y)
                return abs(d1.x * d2.x + d1.y * d2.y) / max(1, hypot(d1.x, d1.y) * hypot(d2.x, d2.y)) < 0.3
            }
            let tilt = abs(atan2(c[1].y - c[0].y, c[1].x - c[0].x)).truncatingRemainder(dividingBy: .pi / 2)
            if square, min(tilt, .pi / 2 - tilt) < 0.2 {
                return .polygon([CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.minX, y: box.minY)])
            }
        }
        return .polygon(c + [c[0]])
    }

    /// Nearly level or upright lines become exactly that.
    static func straight(_ a: CGPoint, _ b: CGPoint) -> ShapeGuess {
        let dx = abs(b.x - a.x), dy = abs(b.y - a.y)
        if dy < dx * 0.07 { let y = (a.y + b.y) / 2; return .line(CGPoint(x: a.x, y: y), CGPoint(x: b.x, y: y)) }
        if dx < dy * 0.07 { let x = (a.x + b.x) / 2; return .line(CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y)) }
        return .line(a, b)
    }

    private static func off(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, l = hypot(dx, dy)
        return l < 0.001 ? hypot(p.x - a.x, p.y - a.y) : abs(dx * (a.y - p.y) - (a.x - p.x) * dy) / l
    }

    static func simplify(_ p: [CGPoint], _ limit: CGFloat) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var worst: CGFloat = 0, at = 0
        for i in 1..<(p.count - 1) { let d = off(p[i], p[0], p[p.count - 1]); if d > worst { worst = d; at = i } }
        guard worst > limit else { return [p[0], p[p.count - 1]] }
        return simplify(Array(p[...at]), limit).dropLast() + simplify(Array(p[at...]), limit)
    }

    /// Points along the clean shape, close enough together for the pen to follow.
    var path: [CGPoint] {
        func along(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            let n = max(2, Int(hypot(b.x - a.x, b.y - a.y) / 6))
            return (0...n).map { CGPoint(x: a.x + (b.x - a.x) * CGFloat($0) / CGFloat(n), y: a.y + (b.y - a.y) * CGFloat($0) / CGFloat(n)) }
        }
        switch self {
        case .line(let a, let b): return along(a, b)
        case .ellipse(let r): return (0...96).map { let t = CGFloat($0) / 96 * 2 * .pi; return CGPoint(x: r.midX + r.width / 2 * cos(t), y: r.midY + r.height / 2 * sin(t)) }
        // Corners are doubled so the smoothing doesn't round them off.
        case .polygon(let c): return zip(c, c.dropFirst()).flatMap { a, b in [a, a] + along(a, b) + [b, b] }
        }
    }
}

enum Scribble {
    /// A quick back-and-forth scratch, as opposed to writing such as "www" or a spring.
    static func looksLikeErasing(_ p: [CGPoint]) -> Bool {
        guard p.count > 12 else { return false }
        let xs = p.map(\.x), ys = p.map(\.y)
        let w = xs.max()! - xs.min()!, h = ys.max()! - ys.min()!
        guard max(w, h) > 26 else { return false }
        // Scratching travels along its long side again and again. A wave travels along it once.
        let v = w >= h ? xs : ys, span = max(w, h)
        var turns = 0, edge = v[0], dir: CGFloat = 0
        for x in v {
            if dir == 0 { if abs(x - edge) > span * 0.3 { dir = x > edge ? 1 : -1; edge = x } }
            else if (x - edge) * dir > 0 { edge = x }
            else if (edge - x) * dir > span * 0.4 { turns += 1; dir = -dir; edge = x }
        }
        return turns >= 4
    }
}

/// Search that ignores case and accents, so "isi" finds "ISI" and "ısı".
func searchKey(_ s: String) -> String {
    s.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i")
        .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
}
