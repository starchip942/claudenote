import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Library.self) private var library
    @State private var subject: String?
    @State private var importing = false
    @State private var settings = false
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: Notebook?
    @State private var searching = false
    @State private var inTrash = false
    let openPage: (Notebook, String, String) -> Void
    let open: (Notebook) -> Void

    enum Naming: Identifiable {
        case newSubject, subject(Subject), notebook(Notebook)
        var id: String { switch self { case .newSubject: "new"; case .subject(let s): s.id; case .notebook(let n): n.id } }
        var title: String { switch self { case .newSubject: "New subject"; case .subject: "Rename subject"; case .notebook: "Rename notebook" } }
    }

    private var shown: [Notebook] { inTrash ? library.trash : library.list(subject: subject) }

    var body: some View {
        VStack(spacing: 0) {
            header
            subjects
            if shown.isEmpty { empty } else { grid }
        }
        .background(Palette.desk.ignoresSafeArea())
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls):
                inTrash = false
                if let n = library.importPDFs(urls, subject: subject), urls.count == 1 { open(n) }
            case .failure(let e): library.problem = e.localizedDescription
            }
        }
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(isPresented: $searching) {
            SearchView(title: "Search", notebooks: library.list(subject: nil)) { h, q in
                if let p = h.page { openPage(h.notebook, p.id, q) } else { open(h.notebook) }
            }
        }
        .onChange(of: library.trash.isEmpty) { _, empty in if empty { inTrash = false } }
        .alert(naming?.title ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { n in
            TextField("Name", text: $name)
            Button("Save") {
                let t = name.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty else { return }
                switch n {
                case .newSubject: subject = library.addSubject(t).id
                case .subject(let s): library.rename(subject: s.id, to: t)
                case .notebook(let b): library.update(b.id, touch: false) { $0.title = t }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { n in
            Button("Delete for good", role: .destructive) { library.erase(n.id) }
        } message: { n in Text("Its \(n.pages.count == 1 ? "page" : "\(n.pages.count) pages") can't be brought back.") }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Notebooks").font(.system(size: 34, weight: .bold)).foregroundStyle(Palette.ink)
            Spacer()
            BarButton("magnifyingglass", "Search") { searching = true }
            BarButton("gearshape", "Settings") { settings = true }
            Menu {
                Button { create() } label: { Label("New notebook", systemImage: "square.and.pencil") }
                Button { importing = true } label: { Label("Import PDF", systemImage: "doc") }
            } label: {
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(Color(uiColor: UIColor(hex: "#2747B0")), in: Circle())
            } primaryAction: { create() }
            .accessibilityLabel("New notebook")
            .accessibilityIdentifier("new")
        }
        .padding(.horizontal, 32).padding(.top, 24)
    }

    private var subjects: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 24) {
                tab("All", on: subject == nil && !inTrash) { subject = nil; inTrash = false }
                ForEach(library.subjects) { s in
                    tab(s.name, on: subject == s.id && !inTrash) { subject = s.id; inTrash = false }
                        .contextMenu {
                            Button { name = s.name; naming = .subject(s) } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { if subject == s.id { subject = nil }; library.delete(subject: s.id) } label: { Label("Delete subject, keep notebooks", systemImage: "trash") }
                        }
                }
                Button { name = ""; naming = .newSubject } label: {
                    Label("Add subject", systemImage: "plus").font(.system(size: 16)).foregroundStyle(Palette.quiet).frame(height: 44)
                }
                if !library.trash.isEmpty { tab("Recently deleted", on: inTrash) { inTrash = true } }
            }
            .padding(.horizontal, 32)
        }
        .padding(.top, 4)
    }

    private func tab(_ t: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 17, weight: on ? .semibold : .regular)).foregroundStyle(on ? Palette.ink : Palette.quiet)
                .frame(height: 44)
                .overlay(alignment: .bottom) { Capsule().fill(on ? Palette.accent : .clear).frame(height: 3).padding(.bottom, 4) }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 230), spacing: 32, alignment: .top)], alignment: .leading, spacing: 34) {
                ForEach(shown) { n in
                    Button { if inTrash { library.restore(n.id) } else { open(n) } } label: { cover(n) }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("notebook")
                        .contextMenu {
                            if inTrash {
                                Button { library.restore(n.id) } label: { Label("Put back", systemImage: "arrow.uturn.backward") }
                                Button(role: .destructive) { deleting = n } label: { Label("Delete for good", systemImage: "trash") }
                            } else {
                            Button { name = n.title; naming = .notebook(n) } label: { Label("Rename", systemImage: "pencil") }
                            Menu {
                                Button("None") { library.update(n.id, touch: false) { $0.subject = nil } }
                                ForEach(library.subjects) { s in Button(s.name) { library.update(n.id, touch: false) { $0.subject = s.id } } }
                            } label: { Label("Subject", systemImage: "tag") }
                            Button(role: .destructive) { library.delete(n.id) } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                }
            }
            .padding(.horizontal, 32).padding(.top, 20).padding(.bottom, 40)
        }
    }

    private func cover(_ n: Notebook) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PageThumb(page: n.pages.indices.contains(n.lastPage) ? n.pages[n.lastPage] : n.pages.first ?? PageInfo())
            VStack(alignment: .leading, spacing: 2) {
                Text(n.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(inTrash ? "Tap to put back" : n.updated.formatted(.dateTime.day().month(.wide))).font(.system(size: 14)).foregroundStyle(Palette.quiet)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 18) {
            Text(subject == nil ? "Start your first notebook" : "Nothing in this subject yet").font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                Button("New notebook") { create() }.buttonStyle(PillStyle(filled: false))
                Button("Import PDF") { importing = true }.buttonStyle(PillStyle(filled: false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func create() { inTrash = false; open(library.add(Notebook(subject: subject))) }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1).animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// The real page, small.
struct PageThumb: View {
    let page: PageInfo
    var selected = false
    @Environment(Library.self) private var library
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.white
            if let image { Image(uiImage: image).resizable() }
        }
        .aspectRatio(PageInfo.width / page.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(selected ? Palette.accent : Palette.line, lineWidth: selected ? 3 : 1))
        .shadow(color: .black.opacity(0.08), radius: 5, y: 3)
        .task(id: "\(page.id)\(page.paper.rawValue)\(library.previewVersion[page.id] ?? 0)") {
            let p = page
            let picture = await PageRenderer.background { PageRenderer.image(p, ink: Disk.loadInk(p.id), marks: Disk.loadMarks(p.id), rect: p.rect, pixelWidth: 460) }
            if !Task.isCancelled { image = picture }
        }
        .accessibilityHidden(true)
    }
}

/// Every page of the open notebook, your bookmarks, and the PDF's own contents list.
struct PageOverview: View {
    let notebookId: String
    let current: Int
    let go: (Int) -> Void
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var contents: [Entry] = []
    @State private var picking = false
    @State private var picked = Set<String>()
    @State private var export: SharedFile?

    struct Entry: Identifiable { let id = UUID(); let title: String; let depth: Int; let page: Int }

    private var pages: [PageInfo] { library.notebook(notebookId)?.pages ?? [] }
    private var shown: [(Int, PageInfo)] { pages.enumerated().filter { tab != 1 || $1.isBookmarked }.map { ($0, $1) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !contents.isEmpty || pages.contains(where: \.isBookmarked) {
                    Picker("Show", selection: $tab) {
                        Text("Pages").tag(0)
                        Text("Bookmarks").tag(1)
                        if !contents.isEmpty { Text("Contents").tag(2) }
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 420).padding(.vertical, 12)
                }
                if tab == 2 { list } else { grid }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.desk)
            .navigationTitle(picking ? (picked.isEmpty ? "Choose pages" : "\(picked.count) chosen") : "Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if tab != 2 { Button(picking ? "Cancel" : "Select") { picking.toggle(); picked = [] } }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if picking {
                        Button { share() } label: { Image(systemName: "square.and.arrow.up") }.disabled(picked.isEmpty).accessibilityLabel("Share as PDF")
                        Button(role: .destructive) { remove(picked) } label: { Image(systemName: "trash") }.disabled(picked.isEmpty || picked.count >= pages.count).accessibilityLabel("Delete pages")
                    } else { Button("Done") { dismiss() } }
                }
            }
        }
        .presentationDetents([.large])
        .sheet(item: $export) { ShareSheet(items: [$0.url]) }
        .task {
            let p = pages
            contents = await Task.detached { Self.outline(p) }.value
        }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 22, alignment: .top)], spacing: 24) {
                    ForEach(shown, id: \.1.id) { i, p in cell(i, p) }
                }
                .padding(24)
                if shown.isEmpty { Text("Tap the bookmark next to the page number to keep a page here.").font(.system(size: 17)).foregroundStyle(Palette.quiet).padding(32) }
            }
            .onAppear { if pages.indices.contains(current) { proxy.scrollTo(pages[current].id, anchor: .center) } }
        }
    }

    private func cell(_ i: Int, _ p: PageInfo) -> some View {
        Button {
            if picking { if picked.remove(p.id) == nil { picked.insert(p.id) } } else { go(i); dismiss() }
        } label: {
            VStack(spacing: 8) {
                PageThumb(page: p, selected: picking ? picked.contains(p.id) : i == current)
                    .overlay(alignment: .topTrailing) {
                        if p.isBookmarked { Image(systemName: "bookmark.fill").font(.system(size: 16)).foregroundStyle(Palette.accent).padding(.trailing, 8) }
                    }
                Text("\(i + 1)").font(.system(size: 14, weight: i == current ? .semibold : .regular)).monospacedDigit().foregroundStyle(i == current ? Palette.accent : Palette.quiet)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Page \(i + 1)")
        .accessibilityAddTraits(picked.contains(p.id) ? .isSelected : [])
        .draggable(p.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, let from = pages.firstIndex(where: { $0.id == id }), from != i else { return false }
            library.update(notebookId) { n in let x = n.pages.remove(at: from); n.pages.insert(x, at: min(i, n.pages.count)) }
            go(i)
            return true
        }
        .contextMenu {
            Button { library.update(notebookId, touch: false) { $0.pages[i].bookmarked = !p.isBookmarked } } label: { Label(p.isBookmarked ? "Remove bookmark" : "Bookmark", systemImage: "bookmark") }
            Button { duplicate(p, at: i) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            if pages.count > 1 { Button(role: .destructive) { remove([p.id]) } label: { Label("Delete page", systemImage: "trash") } }
        }
    }

    private var list: some View {
        List(contents) { e in
            Button { go(e.page); dismiss() } label: {
                HStack {
                    Text(e.title).font(.system(size: 17, weight: e.depth == 0 ? .semibold : .regular)).foregroundStyle(Palette.ink)
                    Spacer()
                    Text("\(e.page + 1)").monospacedDigit().foregroundStyle(Palette.quiet)
                }
                .padding(.leading, CGFloat(e.depth) * 20)
            }
        }
        .listStyle(.plain)
    }

    /// The contents list that many textbooks carry inside the PDF.
    nonisolated static func outline(_ pages: [PageInfo]) -> [Entry] {
        var out: [Entry] = []
        var seen = Set<String>()
        for name in pages.compactMap(\.pdf) where seen.insert(name).inserted {
            guard let doc = PDFDocument(url: Disk.pdfURL(name)), let root = doc.outlineRoot else { continue }
            func walk(_ o: PDFOutline, _ depth: Int) {
                for i in 0..<o.numberOfChildren {
                    guard let c = o.child(at: i) else { continue }
                    if let t = c.label, let d = c.destination?.page {
                        let n = doc.index(for: d) + 1
                        if let at = pages.firstIndex(where: { $0.pdf == name && $0.pdfPage == n }) { out.append(Entry(title: t, depth: depth, page: at)) }
                    }
                    if depth < 3, out.count < 2000 { walk(c, depth + 1) }
                }
            }
            walk(root, 0)
        }
        return out
    }

    private func share() {
        let p = pages.filter { picked.contains($0.id) }, t = library.notebook(notebookId)?.title ?? "Pages"
        Task {
            if let url = await PageRenderer.background({ try? PageRenderer.pdf(p, title: t) }) { export = SharedFile(url: url) }
            else { library.problem = "The PDF couldn't be made. Check that your iPad has free space." }
        }
    }

    private func duplicate(_ p: PageInfo, at i: Int) {
        var c = p
        c.id = UUID().uuidString
        Disk.copyPage(from: p.id, to: c.id)
        library.update(notebookId) { $0.pages.insert(c, at: i + 1) }
        go(i + 1)
    }

    private func remove(_ ids: Set<String>) {
        guard ids.count < pages.count else { return }
        let here = pages.indices.contains(current) ? pages[current].id : ""
        library.update(notebookId) { $0.pages.removeAll { ids.contains($0.id) } }
        go(pages.firstIndex { $0.id == here } ?? min(current, pages.count - 1))
        Disk.remove(pages: Array(ids))
        picking = false; picked = []
    }
}
