import PDFKit
import PencilKit
import SwiftUI
import Vision

/// Reads pages so they can be searched. Everything happens on this iPad.
enum PageReader {
    private static let queue = DispatchQueue(label: "nib.reader", qos: .utility)

    /// Text printed in an imported PDF, one small file for each page.
    static func readPDF(_ pages: [PageInfo]) {
        queue.async {
            var docs: [String: PDFDocument] = [:]
            for p in pages {
                guard let name = p.pdf, let n = p.pdfPage else { continue }
                autoreleasepool {
                    if docs[name] == nil { docs[name] = PDFDocument(url: Disk.pdfURL(name)) }
                    let text = docs[name]?.page(at: n - 1)?.string ?? ""
                    try? text.write(to: Disk.indexURL(p.id, "pdf"), atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// Your handwriting. Runs when you leave a page, never while you write.
    static func readInk(_ page: PageInfo, _ ink: PKDrawing) {
        queue.async {
            let out = Disk.indexURL(page.id, "ink")
            guard !ink.strokes.isEmpty else { try? FileManager.default.removeItem(at: out); return }
            let img = PageRenderer.queue.sync { PageRenderer.image(PageInfo(height: page.height, paper: .blank), ink: ink, marks: [], rect: page.rect, pixelWidth: 2000) }
            guard let cg = img.cgImage else { return }
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate
            let can = Set((try? r.supportedRecognitionLanguages()) ?? [])
            let want = ["tr-TR", "en-US"].filter(can.contains)
            if !want.isEmpty { r.recognitionLanguages = want }
            guard (try? VNImageRequestHandler(cgImage: cg).perform([r])) != nil else { return }
            let text = (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            try? text.write(to: out, atomically: true, encoding: .utf8)
        }
    }
}

struct SearchHit: Identifiable {
    var id: String { page?.id ?? notebook.id }
    let notebook: Notebook
    let page: PageInfo?
    let number: Int
    let snippet: String
}

enum Finder {
    static func find(_ query: String, in notebooks: [Notebook]) -> [SearchHit] {
        let q = searchKey(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard q.count > 1 else { return [] }
        var out: [SearchHit] = []
        for n in notebooks {
            if Task.isCancelled { return [] }
            if searchKey(n.title).contains(q) { out.append(SearchHit(notebook: n, page: nil, number: 0, snippet: "")) }
            for (i, p) in n.pages.enumerated() {
                let typed = ((try? Data(contentsOf: Disk.marksURL(p.id))).flatMap { try? JSONDecoder().decode([Mark].self, from: $0) } ?? [])
                    .flatMap(\.steps).map(\.say).joined(separator: "\n")
                for text in [typed, read(p.id, "pdf"), read(p.id, "ink")] where !text.isEmpty {
                    if let line = text.components(separatedBy: .newlines).first(where: { searchKey($0).contains(q) }) {
                        out.append(SearchHit(notebook: n, page: p, number: i + 1, snippet: String(line.trimmingCharacters(in: .whitespaces).prefix(140))))
                        break
                    }
                }
                if out.count >= 200 { return out }
            }
        }
        return out
    }

    private static func read(_ id: String, _ kind: String) -> String { (try? String(contentsOf: Disk.indexURL(id, kind), encoding: .utf8)) ?? "" }

    /// Where the words are on a PDF page, in page units.
    static func place(_ query: String, on page: PageInfo) -> CGRect? {
        guard let name = page.pdf, let n = page.pdfPage, let doc = PDFDocument(url: Disk.pdfURL(name)), let p = doc.page(at: n - 1), p.rotation == 0,
              let text = p.string, let r = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]),
              let s = p.selection(for: NSRange(r, in: text)) else { return nil }
        let box = p.bounds(for: .cropBox), b = s.bounds(for: p)
        guard box.width > 0, !b.isEmpty else { return nil }
        let k = PageInfo.width / box.width
        return CGRect(x: (b.minX - box.minX) * k, y: (box.maxY - b.maxY) * k, width: b.width * k, height: b.height * k)
    }
}

struct SearchView: View {
    let title: String
    let notebooks: [Notebook]
    let open: (SearchHit, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var searched = ""

    var body: some View {
        NavigationStack {
            Group {
                if hits.isEmpty {
                    Text(searched.count > 1 ? "Nothing found for “\(searched)”" : "Finds handwriting, typed text and text inside PDFs")
                        .font(.system(size: 17)).foregroundStyle(Palette.quiet).multilineTextAlignment(.center).padding(32)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(hits) { h in
                        Button { open(h, searched); dismiss() } label: {
                            HStack(alignment: .top, spacing: 16) {
                                PageThumb(page: h.page ?? h.notebook.pages.first ?? PageInfo()).frame(width: 60)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(h.page == nil ? h.notebook.title : "\(h.notebook.title), page \(h.number)").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                                    if !h.snippet.isEmpty { Text(h.snippet).font(.system(size: 15)).foregroundStyle(Palette.quiet).lineLimit(3) }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(Palette.surface)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationSizing(.page)
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let q = query, all = notebooks
            let work = Task.detached { Finder.find(q, in: all) }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            hits = found; searched = q.trimmingCharacters(in: .whitespaces)
        }
    }
}
