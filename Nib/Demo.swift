#if DEBUG
import CoreText
import PDFKit
import PencilKit
import UIKit

/// Example pages for the simulator screenshots. Not part of the app you install.
@MainActor
enum Demo {
    static func prepare(_ library: Library) -> Notebook? {
        guard CommandLine.arguments.contains("-demo") else { return nil }
        if library.notebooks.isEmpty {
            let mat = library.addSubject("Matematik"), fiz = library.addSubject("Fizik"), kim = library.addSubject("Kimya")
            _ = library.addSubject("Biyoloji")
            let titles: [(String, String, [(String, CGFloat, CGFloat, CGFloat)])] = [
                ("Asitler ve bazlar", kim.id, [("Amfoter metaller", 90, 150, 50), ("Al, Zn, Cr, Pb, Sn", 90, 240, 42)]),
                ("Isı ve sıcaklık", fiz.id, [("Hal değişimi", 90, 150, 50), ("Q = m · c · Δt", 90, 250, 46)]),
                ("İkinci dereceden denklemler", mat.id, [("x² + 6x + m = 0", 90, 160, 48), ("denkleminin iki kökü eşit, m = ?", 90, 235, 36), ("Δ = 36 + 4m = 0", 90, 340, 44), ("m = −9", 90, 420, 44)]),
            ]
            for (t, s, lines) in titles {
                let n = library.add(Notebook(title: t, subject: s))
                Disk.save(ink: PKDrawing(strokes: lines.flatMap { write($0.0, at: CGPoint(x: $0.1, y: $0.2), size: $0.3) }), n.pages[0].id)
            }
            Disk.finish()
        }
        if CommandLine.arguments.contains("-pdf") { return library.importPDFs([samplePDF()], subject: nil) }
        return CommandLine.arguments.contains("-open") ? library.notebooks.last : nil
    }

    static func samplePDF() -> URL {
        let url = URL.temporaryDirectory.appending(path: "Fizik fasikül.pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { ctx in
            for (i, t) in ["Isı ve sıcaklık", "Hal değişimi", "Genleşme"].enumerated() {
                ctx.beginPage()
                (t as NSString).draw(at: CGPoint(x: 50, y: 60), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 24)])
                for q in 0..<5 {
                    ("\(i * 5 + q + 1). Kütlesi m olan bir cisme Q kadar ısı veriliyor. Cismin sıcaklığı Δt kadar arttığına göre öz ısısı kaçtır?" as NSString)
                        .draw(in: CGRect(x: 50, y: 120 + q * 130, width: 495, height: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
                }
            }
        }
        if let doc = PDFDocument(data: data) {
            let root = PDFOutline()
            for (i, t) in ["Isı ve sıcaklık", "Hal değişimi", "Genleşme"].enumerated() {
                let o = PDFOutline()
                o.label = t
                o.destination = doc.page(at: i).map { PDFDestination(page: $0, at: CGPoint(x: 0, y: 842)) }
                root.insertChild(o, at: i)
            }
            doc.outlineRoot = root
            doc.write(to: url)
        }
        return url
    }

    /// Feeds a sample answer through the same path as a real one.
    static func run(_ s: Session) {
        guard CommandLine.arguments.contains("-answer") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let page = s.editor.page, let w = try? JSONDecoder().decode(PageWriting.self, from: Data(sample.utf8)) else { return }
            Tutor.write(w, on: page, rect: page.page.rect, pixels: 1000) { s.pager.insertPage(blank: .dots) }
        }
    }

    static let sample = """
    {"place":"here","items":[
     {"type":"ellipse","x":80,"y":330,"x2":460,"y2":400},
     {"type":"note","x":90,"y":330,"width":560,"steps":[
       {"say":"İki kök eşitse diskriminant (Δ) sıfırdır. Bunu ezberle: Δ köklerin sayısını söyler, sıfırsa tek kök kalır.","calc":"\\\\Delta = b^2 - 4ac = 0"},
       {"say":"İlk hata burada: formülde 4ac'nin önünde eksi var, sen artı yazmışsın.","calc":"6^2 - 4 \\\\cdot 1 \\\\cdot m = 0"},
       {"say":"m'yi yalnız bırakmak için 36'yı 4'e böl.","calc":"m = \\\\frac{36}{4} = 9"}]},
     {"type":"hint","x":700,"y":170,"text":"x² + 6x + 9 tam kare mi?"},
     {"type":"bogus"}]}
    """

    private static func write(_ text: String, at p: CGPoint, size: CGFloat) -> [PKStroke] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: UIFont(name: "Noteworthy-Light", size: size) ?? .systemFont(ofSize: size)]))
        var out: [PKStroke] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont, n = CTRunGetGlyphCount(run)
            var g = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &g); CTRunGetPositions(run, CFRange(), &at)
            for i in 0..<n {
                guard let path = CTFontCreatePathForGlyph(font, g[i], nil) else { continue }
                var pts: [CGPoint] = [], last = CGPoint.zero
                func add(_ q: CGPoint) { pts.append(CGPoint(x: p.x + at[i].x + q.x, y: p.y + size - q.y)); last = q }
                func flush() { if pts.count > 1 { out.append(stroke(pts)) }; pts = [] }
                func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
                    CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                }
                func quad(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { mix(mix(a, c, t), mix(c, b, t), t) }
                path.applyWithBlock { (e: UnsafePointer<CGPathElement>) -> Void in
                    let q = e.pointee.points
                    switch e.pointee.type {
                    case .moveToPoint: flush(); add(q[0])
                    case .addLineToPoint: add(q[0])
                    case .addQuadCurveToPoint:
                        let a = last
                        for k in 1...5 { add(quad(a, q[0], q[1], CGFloat(k) / 5)) }
                    case .addCurveToPoint:
                        let a = last
                        for k in 1...6 {
                            let t = CGFloat(k) / 6
                            add(mix(quad(a, q[0], q[1], t), quad(q[0], q[1], q[2], t), t))
                        }
                    default: flush()
                    }
                }
                flush()
            }
        }
        return out
    }

    private static func stroke(_ pts: [CGPoint]) -> PKStroke {
        PKStroke(ink: PKInk(.monoline, color: UIColor(hex: "#18222D")), path: PKStrokePath(controlPoints: pts.enumerated().map { i, p in
            PKStrokePoint(location: p, timeOffset: Double(i) * 0.01, size: CGSize(width: 2.4, height: 2.4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }, creationDate: Date()))
    }
}
#endif
