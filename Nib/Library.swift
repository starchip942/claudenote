import Foundation
import Observation
import PDFKit
import PencilKit

@MainActor @Observable
final class Library {
    private struct File: Codable { var notebooks: [Notebook]; var subjects: [Subject] }

    private(set) var notebooks: [Notebook] = []
    private(set) var subjects: [Subject] = []
    var problem: String?
    /// Bumped when a page's look changes, so previews redraw.
    private(set) var previewVersion: [String: Int] = [:]

    init() {
        guard let data = try? Data(contentsOf: Disk.libraryURL) else { return }
        do {
            let f = try JSONDecoder().decode(File.self, from: data)
            notebooks = f.notebooks
            subjects = f.subjects
            // Deleted notebooks are kept for 30 days.
            let limit = Date().addingTimeInterval(-30 * 86_400)
            for n in notebooks where n.deleted.map({ $0 < limit }) == true { erase(n.id) }
            Disk.tidyImages()
        } catch {
            // Never write over a list we couldn't read.
            let safe = Disk.root.appending(path: "library-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: Disk.libraryURL, to: safe)
            problem = "The notebook list couldn't be read. A copy was kept on this iPad."
        }
    }

    private func save() {
        let f = File(notebooks: notebooks, subjects: subjects)
        Disk.queue.async { try? JSONEncoder().encode(f).write(to: Disk.libraryURL, options: .atomic) }
    }

    func notebook(_ id: String) -> Notebook? { notebooks.first { $0.id == id } }

    func list(subject: String?) -> [Notebook] {
        notebooks.filter { $0.deleted == nil && (subject == nil || $0.subject == subject) }.sorted { $0.updated > $1.updated }
    }

    var trash: [Notebook] { notebooks.filter { $0.deleted != nil }.sorted { $0.deleted! > $1.deleted! } }
    func delete(_ id: String) { update(id, touch: false) { $0.deleted = Date() } }
    func restore(_ id: String) { update(id, touch: false) { $0.deleted = nil } }

    @discardableResult
    func add(_ n: Notebook) -> Notebook { notebooks.append(n); save(); return n }

    func update(_ id: String, touch: Bool = true, _ change: (inout Notebook) -> Void) {
        guard let i = notebooks.firstIndex(where: { $0.id == id }) else { return }
        change(&notebooks[i])
        if touch { notebooks[i].updated = Date() }
        save()
    }

    /// Gone for good.
    func erase(_ id: String) {
        guard let n = notebook(id) else { return }
        notebooks.removeAll { $0.id == id }
        save()
        Disk.remove(pages: n.pages.map(\.id))
        let used = Set(notebooks.flatMap(\.pages).compactMap(\.pdf))
        for pdf in Set(n.pages.compactMap(\.pdf)).subtracting(used) {
            Disk.queue.async { try? FileManager.default.removeItem(at: Disk.pdfURL(pdf)) }
        }
    }

    func addSubject(_ name: String) -> Subject {
        let s = Subject(name: name)
        subjects.append(s); save()
        return s
    }

    func rename(subject id: String, to name: String) {
        guard let i = subjects.firstIndex(where: { $0.id == id }) else { return }
        subjects[i].name = name; save()
    }

    /// Notebooks in the subject stay; they just lose the label.
    func delete(subject id: String) {
        subjects.removeAll { $0.id == id }
        for i in notebooks.indices where notebooks[i].subject == id { notebooks[i].subject = nil }
        save()
    }

    func pageChanged(_ id: String) { previewVersion[id, default: 0] += 1 }

    /// Copies the PDF in and makes one page for each of its pages.
    func pages(fromPDF url: URL) -> [PageInfo]? {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        let name = UUID().uuidString + ".pdf"
        do { try FileManager.default.copyItem(at: url, to: Disk.pdfURL(name)) } catch {
            problem = "That PDF couldn't be copied: \(error.localizedDescription)"
            return nil
        }
        guard let doc = CGPDFDocument(Disk.pdfURL(name) as CFURL), doc.numberOfPages > 0, doc.isUnlocked else {
            try? FileManager.default.removeItem(at: Disk.pdfURL(name))
            problem = "That PDF couldn't be opened. It may be damaged or need a password."
            return nil
        }
        let pages: [PageInfo] = (1...doc.numberOfPages).map { i in
            var p = PageInfo(paper: .blank, pdf: name, pdfPage: i)
            if let s = doc.page(at: i).map(PDFPages.size), s.width > 0 { p.height = Double(PageInfo.width * s.height / s.width) }
            return p
        }
        PageReader.readPDF(pages)
        return pages
    }

    func importPDFs(_ urls: [URL], subject: String?) -> Notebook? {
        var last: Notebook?
        for url in urls {
            guard let p = pages(fromPDF: url) else { continue }
            last = add(Notebook(title: url.deletingPathExtension().lastPathComponent, subject: subject, pages: p))
        }
        return last
    }
}

/// Open PDFs, shared and guarded, because pages are drawn from several threads.
enum PDFPages {
    private static let lock = NSLock()
    private static var open: [String: CGPDFDocument] = [:]

    /// Page size as you'd see it, with its rotation applied.
    static func size(_ page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        return page.rotationAngle % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    static func draw(_ info: PageInfo, in cg: CGContext) {
        guard let name = info.pdf, let n = info.pdfPage else { return }
        lock.lock(); defer { lock.unlock() }
        if open[name] == nil { open[name] = CGPDFDocument(Disk.pdfURL(name) as CFURL) }
        guard let page = open[name]?.page(at: n) else { return }
        let box = page.getBoxRect(.cropBox), shown = size(page)
        guard shown.width > 0 else { return }
        let s = info.size.width / shown.width
        cg.saveGState()
        // PDF pages are measured from the bottom left.
        cg.translateBy(x: 0, y: shown.height * s)
        cg.scaleBy(x: s, y: -s)
        switch ((page.rotationAngle % 360) + 360) % 360 {
        case 90: cg.translateBy(x: 0, y: shown.height); cg.rotate(by: -.pi / 2)
        case 180: cg.translateBy(x: shown.width, y: shown.height); cg.rotate(by: .pi)
        case 270: cg.translateBy(x: shown.width, y: 0); cg.rotate(by: .pi / 2)
        default: break
        }
        cg.translateBy(x: -box.minX, y: -box.minY)
        cg.clip(to: box)
        cg.drawPDFPage(page)
        cg.restoreGState()
    }
}
