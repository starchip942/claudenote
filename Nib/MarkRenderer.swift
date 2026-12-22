import UIKit

/// A laid-out piece of maths that knows its size and how to draw itself.
struct MathBox {
    var width: CGFloat, ascent: CGFloat, descent: CGFloat
    /// Draws with the baseline starting at the given point.
    var draw: (CGContext, CGPoint) -> Void
    var height: CGFloat { ascent + descent }

    static func make(_ node: MathNode, size: CGFloat, color: UIColor) -> MathBox {
        switch node {
        case .text(let s):
            let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
            let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
            return MathBox(width: s.isEmpty ? 0 : ceil(str.size().width), ascent: font.ascender, descent: -font.descender) { _, p in
                str.draw(at: CGPoint(x: p.x, y: p.y - font.ascender))
            }
        case .row(let nodes):
            // Powers and indexes hang on whatever came before them.
            var parts: [(MathBox, CGFloat, CGFloat)] = [], x: CGFloat = 0, up = size * 0.7, down = size * 0.2
            var last: MathBox?
            for n in nodes {
                var dy: CGFloat = 0
                let box: MathBox
                switch n {
                case .sup(let inner):
                    box = make(inner, size: size * 0.66, color: color)
                    dy = -max(size * 0.38, (last?.ascent ?? 0) - size * 0.55)
                case .sub(let inner):
                    box = make(inner, size: size * 0.66, color: color)
                    dy = max(size * 0.18, (last?.descent ?? 0) - size * 0.1)
                default:
                    box = make(n, size: size, color: color)
                    last = box
                }
                parts.append((box, x, dy))
                x += box.width + (dy == 0 ? 0 : 1)
                up = max(up, box.ascent - dy); down = max(down, box.descent + dy)
            }
            return MathBox(width: x, ascent: up, descent: down) { cg, p in
                for (b, dx, dy) in parts { b.draw(cg, CGPoint(x: p.x + dx, y: p.y + dy)) }
            }
        case .sup(let n), .sub(let n):
            _ = n
            return make(.row([node]), size: size, color: color)
        case .frac(let a, let b):
            let top = make(a, size: size * 0.86, color: color), bottom = make(b, size: size * 0.86, color: color)
            let w = max(top.width, bottom.width) + size * 0.3, axis = size * 0.32, gap = size * 0.08
            return MathBox(width: w + size * 0.12, ascent: axis + gap + top.height, descent: max(0, bottom.height + gap - axis)) { cg, p in
                top.draw(cg, CGPoint(x: p.x + (w - top.width) / 2, y: p.y - axis - gap - top.descent))
                bottom.draw(cg, CGPoint(x: p.x + (w - bottom.width) / 2, y: p.y - axis + gap + bottom.ascent))
                cg.setFillColor(color.cgColor)
                cg.fill(CGRect(x: p.x, y: p.y - axis - size * 0.03, width: w, height: size * 0.065))
            }
        case .root(let n):
            let inner = make(n, size: size, color: color), lead = size * 0.55
            return MathBox(width: inner.width + lead + size * 0.1, ascent: inner.ascent + size * 0.1, descent: inner.descent) { cg, p in
                inner.draw(cg, CGPoint(x: p.x + lead, y: p.y))
                let top = p.y - inner.ascent, low = p.y + inner.descent * 0.5
                cg.setStrokeColor(color.cgColor); cg.setLineWidth(size * 0.065); cg.setLineJoin(.round)
                cg.addLines(between: [CGPoint(x: p.x + size * 0.03, y: p.y - size * 0.28), CGPoint(x: p.x + size * 0.16, y: p.y - size * 0.35),
                                      CGPoint(x: p.x + size * 0.3, y: low), CGPoint(x: p.x + size * 0.5, y: top),
                                      CGPoint(x: p.x + lead + inner.width + size * 0.05, y: top)])
                cg.strokePath()
            }
        }
    }
}

/// Draws marks the same way on screen, in previews, in exports and in the picture Claude sees.
enum MarkRenderer {
    private static let pad: CGFloat = 12

    private enum Row {
        case say(NSAttributedString, CGFloat)
        case calc(MathBox, CGFloat)
        var height: CGFloat { switch self { case .say(_, let h), .calc(_, let h): h } }
    }

    static func color(_ m: Mark) -> UIColor { m.byUser ? UIColor(hex: m.color ?? "#18222D") : Palette.claudeUI }

    private static let pictures = NSCache<NSString, UIImage>()
    private static func picture(_ name: String) -> UIImage? {
        if let i = pictures.object(forKey: name as NSString) { return i }
        guard let i = UIImage(contentsOfFile: Disk.imageURL(name).path) else { return nil }
        pictures.setObject(i, forKey: name as NSString)
        return i
    }

    static let textInset: CGFloat = 12
    static func textFont(_ m: Mark, zoom: CGFloat = 1) -> UIFont { .systemFont(ofSize: 21 * m.scale * zoom, weight: m.bold == true ? .bold : .regular) }

    private static func rows(_ m: Mark) -> [Row] {
        let inner = max(40, m.width - pad * 2 * m.scale)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2 * m.scale
        var out: [Row] = []
        for s in m.steps {
            if !s.say.isEmpty {
                let t = NSAttributedString(string: s.say, attributes: [.font: textFont(m), .foregroundColor: color(m), .paragraphStyle: para])
                let h = t.boundingRect(with: CGSize(width: inner, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
                out.append(.say(t, ceil(h) + 6 * m.scale))
            }
            for line in s.calc.split(separator: "\n") {
                let node = MathParser.parse(String(line)), ink = UIColor(hex: "#18222D")
                var box = MathBox.make(node, size: 23 * m.scale, color: ink)
                let room = inner - 20 * m.scale
                if box.width > room { box = MathBox.make(node, size: 23 * m.scale * max(0.45, room / box.width), color: ink) }
                out.append(.calc(box, box.height + 24 * m.scale))
            }
        }
        return out
    }

    private static func labelBox(_ m: Mark) -> MathBox {
        MathBox.make(MathParser.parse(m.steps.first?.say ?? ""), size: 24 * m.scale, color: color(m))
    }

    static func bounds(_ m: Mark) -> CGRect {
        switch m.kind {
        case .note: return noteBounds(m)
        case .image: return CGRect(x: m.origin.x, y: m.origin.y, width: m.width, height: m.width * (m.aspect ?? 1))
        case .tape:
            guard m.points.count > 1 else { return .zero }
            return CGRect(from: m.points[0], to: m.points[1])
        case .hint: return m.revealed ? noteBounds(m) : CGRect(origin: m.origin, size: CGSize(width: 92 * m.scale, height: 40 * m.scale))
        case .label:
            let b = labelBox(m)
            return CGRect(x: m.origin.x, y: m.origin.y, width: b.width + 8, height: b.height + 4)
        default:
            guard let f = m.points.first else { return CGRect(origin: m.origin, size: .zero) }
            var r = CGRect(origin: f, size: .zero)
            for p in m.points { r = r.union(CGRect(origin: p, size: .zero)) }
            return r.insetBy(dx: -14, dy: -14)
        }
    }

    private static func noteBounds(_ m: Mark) -> CGRect {
        CGRect(x: m.origin.x, y: m.origin.y, width: m.width, height: rows(m).reduce(0) { $0 + $1.height } + pad * 2 * m.scale)
    }

    /// progress runs 0 to 1 while Claude is writing.
    static func draw(_ m: Mark, in cg: CGContext, progress: CGFloat = 1) {
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }
        switch m.kind {
        case .note: drawNote(m, cg, progress)
        case .image:
            if let f = m.file { picture(f)?.draw(in: bounds(m)) }
        case .tape:
            let r = bounds(m), shape = UIBezierPath(roundedRect: r, cornerRadius: 3)
            let tint = UIColor(hex: m.color ?? "#F3C969")
            if m.revealed {
                tint.withAlphaComponent(0.14).setFill(); shape.fill()
                tint.setStroke(); shape.lineWidth = 1.5; shape.stroke()
            } else {
                tint.setFill(); shape.fill()
                cg.saveGState()
                shape.addClip()
                UIColor.white.withAlphaComponent(0.22).setStroke()
                cg.setLineWidth(7)
                var x = r.minX - r.height
                while x < r.maxX { cg.move(to: CGPoint(x: x, y: r.maxY)); cg.addLine(to: CGPoint(x: x + r.height, y: r.minY)); x += 22 }
                cg.strokePath()
                cg.restoreGState()
            }
        case .hint:
            if m.revealed { drawNote(m, cg, progress) } else {
                let r = bounds(m)
                Palette.claudeUI.withAlphaComponent(progress).setFill()
                UIBezierPath(roundedRect: r, cornerRadius: r.height / 2).fill()
                let t = NSAttributedString(string: "Hint", attributes: [.font: UIFont.systemFont(ofSize: 19 * m.scale, weight: .semibold), .foregroundColor: UIColor.white])
                let s = t.size()
                t.draw(at: CGPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
            }
        case .label:
            let b = labelBox(m)
            cg.saveGState(); cg.setAlpha(progress)
            b.draw(cg, CGPoint(x: m.origin.x + 4, y: m.origin.y + 2 + b.ascent))
            cg.restoreGState()
        case .highlight:
            guard m.points.count > 1 else { return }
            var r = CGRect(from: m.points[0], to: m.points[1])
            r.size.width *= progress
            cg.saveGState()
            cg.setFillColor(UIColor(hex: "#3CC796").withAlphaComponent(0.28).cgColor)
            cg.addPath(CGPath(roundedRect: r, cornerWidth: min(4, r.width / 2), cornerHeight: min(4, r.height / 2), transform: nil))
            cg.fillPath()
            cg.restoreGState()
        default:
            let lines = strokes(m), total = lines.reduce(0) { $0 + $1.count }
            var left = Int(CGFloat(total) * progress)
            cg.saveGState()
            cg.setStrokeColor(color(m).cgColor)
            cg.setLineWidth(3.2 * max(0.6, m.scale)); cg.setLineCap(.round); cg.setLineJoin(.round)
            for l in lines where left > 1 {
                cg.addLines(between: Array(l.prefix(left)))
                cg.strokePath()
                left -= l.count
            }
            cg.restoreGState()
        }
    }

    private static func drawNote(_ m: Mark, _ cg: CGContext, _ progress: CGFloat) {
        let r = noteBounds(m), all = rows(m)
        if !m.byUser {
            // Nearly solid, so a note stays readable if it lands on dotted paper.
            UIColor.white.withAlphaComponent(0.94).setFill()
            UIBezierPath(roundedRect: r, cornerRadius: 6 * m.scale).fill()
            Palette.claudeUI.setFill()
            UIRectFill(CGRect(x: r.minX, y: r.minY + 6 * m.scale, width: 3 * m.scale, height: (r.height - 12 * m.scale) * progress))
        }
        var y = r.minY + pad * m.scale
        for (i, row) in all.enumerated() {
            let a = min(1, max(0, progress * CGFloat(all.count) - CGFloat(i)))
            guard a > 0 else { break }
            let x = r.minX + pad * m.scale, w = r.width - pad * 2 * m.scale
            cg.saveGState()
            switch row {
            case .say(let t, let h):
                // Appears word by word, like writing.
                let shown = NSMutableAttributedString(attributedString: t), n = Int(CGFloat(t.length) * a)
                if n < t.length { shown.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: n, length: t.length - n)) }
                shown.draw(with: CGRect(x: x, y: y, width: w, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            case .calc(let b, let h):
                cg.setAlpha(a)
                UIColor(hex: "#ECEFF1").setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: y + 2 * m.scale, width: w, height: h - 10 * m.scale), cornerRadius: 5 * m.scale).fill()
                b.draw(cg, CGPoint(x: x + 10 * m.scale, y: y + 9 * m.scale + b.ascent))
            }
            cg.restoreGState()
            y += row.height
        }
    }

    /// Shapes as pen strokes, so they can be drawn on gradually.
    private static func strokes(_ m: Mark) -> [[CGPoint]] {
        let p = m.points
        guard p.count > 1 else { return [] }
        func line(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            (0...20).map { CGPoint(x: a.x + (b.x - a.x) * CGFloat($0) / 20, y: a.y + (b.y - a.y) * CGFloat($0) / 20) }
        }
        switch m.kind {
        case .ellipse:
            // A pen circle starts at the top, drifts a little and overshoots its start.
            let r = CGRect(from: p[0], to: p[1])
            return [(0...76).map { i in
                let t = CGFloat(i) / 76, a = -2.1 + t * 6.7, k = 0.97 + 0.06 * t
                return CGPoint(x: r.midX + r.width / 2 * k * cos(a), y: r.midY + r.height / 2 * k * sin(a))
            }]
        case .rect:
            let r = CGRect(from: p[0], to: p[1])
            let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            return [line(c[0], c[1]) + line(c[1], c[2]) + line(c[2], c[3]) + line(c[3], c[0])]
        case .arrow:
            let a = p[p.count - 2], b = p[p.count - 1], ang = atan2(b.y - a.y, b.x - a.x), len = min(18, hypot(b.x - a.x, b.y - a.y) * 0.4)
            let wing = { (d: CGFloat) in CGPoint(x: b.x - len * cos(ang + d), y: b.y - len * sin(ang + d)) }
            return [zip(p, p.dropFirst()).flatMap { line($0, $1) }, line(wing(0.5), b), line(b, wing(-0.5))]
        default:
            return [zip(p, p.dropFirst()).flatMap { line($0, $1) }]
        }
    }
}

extension CGRect {
    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}
