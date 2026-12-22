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
