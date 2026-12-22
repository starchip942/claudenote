import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Library.self) private var library
    let open: (Notebook) -> Void
    @State private var subject: String?
    @State private var importing = false
    @State private var settings = false
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: Notebook?

    enum Naming: Identifiable {
        case newSubject, subject(Subject), notebook(Notebook)
        var id: String { switch self { case .newSubject: "new"; case .subject(let s): s.id; case .notebook(let n): n.id } }
        var title: String { switch self { case .newSubject: "New subject"; case .subject: "Rename subject"; case .notebook: "Rename notebook" } }
    }

    private var shown: [Notebook] { library.list(subject: subject) }

    var body: some View {
        VStack(spacing: 0) {
            header
            subjects
            if shown.isEmpty { empty } else { grid }
        }
        .background(Palette.desk.ignoresSafeArea())
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { r in
            switch r {
            case .success(let url): if let n = library.importPDF(url, subject: subject) { open(n) }
            case .failure(let e): library.problem = e.localizedDescription
            }
        }
        .sheet(isPresented: $settings) { SettingsView() }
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
            Button("Delete notebook", role: .destructive) { library.delete(n.id) }
        } message: { n in Text("Its \(n.pages.count == 1 ? "page" : "\(n.pages.count) pages") can't be brought back.") }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Notebooks").font(.system(size: 34, weight: .bold)).foregroundStyle(Palette.ink)
            Spacer()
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
                tab("All", on: subject == nil) { subject = nil }
                ForEach(library.subjects) { s in
                    tab(s.name, on: subject == s.id) { subject = s.id }
                        .contextMenu {
                            Button { name = s.name; naming = .subject(s) } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { if subject == s.id { subject = nil }; library.delete(subject: s.id) } label: { Label("Delete subject, keep notebooks", systemImage: "trash") }
                        }
                }
                Button { name = ""; naming = .newSubject } label: {
                    Label("Add subject", systemImage: "plus").font(.system(size: 16)).foregroundStyle(Palette.quiet).frame(height: 44)
                }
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
                    Button { open(n) } label: { cover(n) }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("notebook")
                        .contextMenu {
                            Button { name = n.title; naming = .notebook(n) } label: { Label("Rename", systemImage: "pencil") }
                            Menu {
                                Button("None") { library.update(n.id, touch: false) { $0.subject = nil } }
                                ForEach(library.subjects) { s in Button(s.name) { library.update(n.id, touch: false) { $0.subject = s.id } } }
                            } label: { Label("Subject", systemImage: "tag") }
                            Button(role: .destructive) { deleting = n } label: { Label("Delete", systemImage: "trash") }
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
                Text(n.updated, format: .dateTime.day().month(.wide)).font(.system(size: 14)).foregroundStyle(Palette.quiet)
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

    private func create() { open(library.add(Notebook(subject: subject))) }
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
            image = await Task.detached(priority: .utility) {
                PageRenderer.image(p, ink: Disk.loadInk(p.id), marks: Disk.loadMarks(p.id), rect: p.rect, pixelWidth: 460)
            }.value
        }
        .accessibilityHidden(true)
    }
}

/// Every page of the open notebook.
struct PageOverview: View {
    let notebookId: String
    let current: Int
    let go: (Int) -> Void
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    private var pages: [PageInfo] { library.notebook(notebookId)?.pages ?? [] }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 22, alignment: .top)], spacing: 24) {
                        ForEach(Array(pages.enumerated()), id: \.element.id) { i, p in
                            Button { go(i); dismiss() } label: {
                                VStack(spacing: 8) {
                                    PageThumb(page: p, selected: i == current)
                                    Text("\(i + 1)").font(.system(size: 14, weight: i == current ? .semibold : .regular)).monospacedDigit().foregroundStyle(i == current ? Palette.accent : Palette.quiet)
                                }
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityLabel("Page \(i + 1)")
                            .contextMenu {
                                Button { duplicate(p, at: i) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                                if i > 0 { Button { move(i, -1) } label: { Label("Move earlier", systemImage: "arrow.left") } }
                                if i < pages.count - 1 { Button { move(i, 1) } label: { Label("Move later", systemImage: "arrow.right") } }
                                if pages.count > 1 { Button(role: .destructive) { remove(p, at: i) } label: { Label("Delete page", systemImage: "trash") } }
                            }
                        }
                    }
                    .padding(24)
                }
                .onAppear { if pages.indices.contains(current) { proxy.scrollTo(pages[current].id, anchor: .center) } }
            }
            .background(Palette.desk)
            .navigationTitle("Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private func duplicate(_ p: PageInfo, at i: Int) {
        var c = p
        c.id = UUID().uuidString
        Disk.copyPage(from: p.id, to: c.id)
        library.update(notebookId) { $0.pages.insert(c, at: i + 1) }
        go(i + 1)
    }

    private func move(_ i: Int, _ d: Int) { library.update(notebookId) { $0.pages.swapAt(i, i + d) }; go(i + d) }

    private func remove(_ p: PageInfo, at i: Int) {
        library.update(notebookId) { $0.pages.removeAll { $0.id == p.id } }
        go(max(0, min(i, pages.count - 1)))
        Disk.remove(pages: [p.id])
    }
}
