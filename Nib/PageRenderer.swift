import PencilKit
import UIKit

enum PageRenderer {
    /// Ink is always drawn here, one picture at a time. PencilKit waits for other background work while it draws,
    /// so drawing from Swift's shared task threads can lock up the whole app.
    static let queue = DispatchQueue(label: "nib.draw", qos: .userInitiated)

    static func background<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: autoreleasepool { work() }) } }
    }

    static func drawPaper(_ page: PageInfo, in cg: CGContext, pattern: Bool = true) {
        cg.setFillColor(UIColor.white.cgColor)
        cg.fill(page.rect)
        if page.pdf != nil { PDFPages.draw(page, in: cg); return }
        guard pattern, page.paper != .blank else { return }
        if page.paper == .cornell { cornell(page, cg); return }
        let squares = page.paper == .grid || page.paper == .smallGrid
        let step: CGFloat = page.paper == .lines ? 40 : page.paper == .smallGrid ? 20 : 33.33, w = page.size.width, h = page.size.height
        let clip = cg.boundingBoxOfClipPath
        cg.setFillColor(UIColor(hex: page.paper == .dots ? "#B9C2CA" : "#DCE2E7").cgColor)
        var ys: [CGFloat] = [], y = step * 2
        while y < h - 4 { if y > clip.minY - 3, y < clip.maxY + 3 { ys.append(y) }; y += step }
        switch page.paper {
        case .lines: for y in ys { cg.fill(CGRect(x: 0, y: y, width: w, height: 1.2)) }
        case .grid, .smallGrid, .dots:
            var x = step
            while x < w - 4 {
                if x > clip.minX - 3, x < clip.maxX + 3 {
                    if squares { cg.fill(CGRect(x: x, y: 0, width: 1, height: h)) }
                    else { for y in ys { cg.fillEllipse(in: CGRect(x: x - 1.4, y: y - 1.4, width: 2.8, height: 2.8)) } }
                }
                x += step
            }
            if squares { for y in ys { cg.fill(CGRect(x: 0, y: y, width: w, height: 1)) } }
        case .blank, .cornell: break
        }
    }

    /// Cues on the left, notes on the right, a summary at the bottom.
    private static func cornell(_ page: PageInfo, _ cg: CGContext) {
        let w = page.size.width, h = page.size.height, foot = h - 240
        cg.setFillColor(UIColor(hex: "#DCE2E7").cgColor)
        var y: CGFloat = 160
        while y < foot - 10 { cg.fill(CGRect(x: 290, y: y, width: w - 330, height: 1.2)); y += 40 }
        cg.setFillColor(UIColor(hex: "#A9B5C0").cgColor)
        cg.fill(CGRect(x: 40, y: 110, width: w - 80, height: 2))
        cg.fill(CGRect(x: 270, y: 110, width: 2, height: foot - 110))
        cg.fill(CGRect(x: 40, y: foot, width: w - 80, height: 2))
    }

    /// Any part of a page as a picture. Safe to call from a background thread.
    static func image(_ page: PageInfo, ink: PKDrawing, marks: [Mark], rect: CGRect, pixelWidth: CGFloat, pattern: Bool = true) -> UIImage {
        let s = pixelWidth / rect.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var out = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            out = UIGraphicsImageRenderer(size: CGSize(width: pixelWidth, height: (rect.height * s).rounded()), format: format).image { ctx in
                let cg = ctx.cgContext
                cg.scaleBy(x: s, y: s)
                cg.translateBy(x: -rect.minX, y: -rect.minY)
                drawPaper(page, in: cg, pattern: pattern)
                for m in marks where m.kind == .highlight || m.isUnder { MarkRenderer.draw(m, in: cg) }
                if !ink.strokes.isEmpty { ink.image(from: rect, scale: s).draw(in: rect) }
                for m in marks where m.kind != .highlight && !m.isUnder { MarkRenderer.draw(m, in: cg) }
            }
        }
        return out
    }

    /// Where the page already has printing, handwriting or marks.
    static func space(_ page: PageInfo, ink: PKDrawing, marks: [Mark]) -> SpaceMap {
        let cell = 20.0, per = 5
        let cols = Int(PageInfo.width / cell), rows = Int(page.height / cell)
        let w = cols * per, h = rows * per
        let img = image(page, ink: ink, marks: marks, rect: CGRect(x: 0, y: 0, width: PageInfo.width, height: CGFloat(rows) * cell), pixelWidth: CGFloat(w), pattern: false)
        var px = [UInt8](repeating: 255, count: w * h)
        px.withUnsafeMutableBytes { buf in
            if let cg = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue), let i = img.cgImage {
                cg.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        var filled = [Bool](repeating: false, count: cols * rows)
        for y in 0..<h { for x in 0..<w where px[y * w + x] < 225 { filled[(y / per) * cols + x / per] = true } }
        return SpaceMap(cols: cols, rows: rows, cell: cell, filled: filled)
    }

    static func pdf(_ pages: [PageInfo], title: String) throws -> URL {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        let url = URL.temporaryDirectory.appending(path: (safe.isEmpty ? "Notebook" : safe) + ".pdf")
        let k: CGFloat = 595.0 / PageInfo.width
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).writePDF(to: url) { ctx in
            for p in pages {
                autoreleasepool {
                    ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: 595, height: p.size.height * k), pageInfo: [:])
                    let cg = ctx.cgContext
                    cg.scaleBy(x: k, y: k)
                    let ink = Disk.loadInk(p.id), marks = Disk.loadMarks(p.id)
                    drawPaper(p, in: cg)
                    for m in marks where m.kind == .highlight || m.isUnder { MarkRenderer.draw(m, in: cg) }
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        if !ink.strokes.isEmpty { ink.image(from: p.rect, scale: 2.5).draw(in: p.rect) }
                    }
                    for m in marks where m.kind != .highlight && !m.isUnder { MarkRenderer.draw(m, in: cg) }
                }
            }
        }
        return url
    }
}
