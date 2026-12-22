import PhotosUI
import SwiftUI
import VisionKit

/// Everything that belongs to one open notebook.
@MainActor
final class Session: Identifiable {
    let id: String
    let editor = Editor()
    let tutor = Tutor()
    let pager: PagerController
    init(_ n: Notebook, library: Library) {
        id = n.id
        pager = PagerController(notebook: n, library: library, editor: editor)
    }
}

struct EditorView: View {
    let session: Session
    let close: () -> Void
    @Environment(Library.self) private var library
    @State private var asking = false
    @State private var picking = false
    @State private var overview = false
    @State private var settings = false
    @State private var renaming = false
    @State private var title = ""
    @State private var export: SharedFile?
    @State private var searching = false
    @State private var photos = false
    @State private var photo: PhotosPickerItem?
    @State private var scanning = false
    @State private var addingPDF = false

    private var editor: Editor { session.editor }
    private var notebook: Notebook? { library.notebook(session.id) }

    var body: some View {
        @Bindable var editor = session.editor
        ZStack {
            Pager(controller: session.pager).ignoresSafeArea()
            if picking {
                AreaPicker { r in
                    if let r, let page = editor.page {
                        let area = page.pageRect(r)
                        if area.width > 20, area.height > 20 { session.tutor.area = area }
                    }
                    picking = false
                    asking = true
                }
                .ignoresSafeArea()
            } else {
                VStack(spacing: 0) {
                    topBar
                        .opacity(editor.writing ? 0.12 : 1)
                        .allowsHitTesting(!editor.writing)
                        .animation(.easeOut(duration: 0.25), value: editor.writing)
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        HStack(spacing: 0) { pageCounter; bookmarkButton }.opacity(editor.writing || editor.typing ? 0 : 1).allowsHitTesting(!editor.writing && !editor.typing).animation(.easeOut(duration: 0.25), value: editor.writing)
                        Spacer()
                        if asking {
                            ClaudePanel(tutor: session.tutor, editor: editor, pickArea: { asking = false; picking = true },
                                        openSettings: { settings = true }, newPage: { session.pager.insertPage(blank: .dots) },
                                        close: { asking = false; session.tutor.reset() })
                                .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
                        }
                    }
                    .padding(16)
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.86), value: asking)
            }
        }
        .background(Palette.desk.ignoresSafeArea())
        .statusBarHidden()
        .sheet(isPresented: $overview) { PageOverview(notebookId: session.id, current: editor.index) { session.pager.reload(showing: $0) } }
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(isPresented: $searching) {
            SearchView(title: "Find in this notebook", notebooks: notebook.map { [$0] } ?? []) { h, q in if let p = h.page { session.pager.open(p.id, find: q) } }
        }
        .photosPicker(isPresented: $photos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let i = UIImage(data: d) { editor.page?.addPicture(i) }
                else { library.problem = "That photo couldn't be loaded." }
            }
        }
        .fullScreenCover(isPresented: $scanning) { PaperScanner { images in for i in images { editor.page?.addPicture(i) } }.ignoresSafeArea() }
        .fileImporter(isPresented: $addingPDF, allowedContentTypes: [.pdf]) { r in
            if case .success(let url) = r, let p = library.pages(fromPDF: url) { session.pager.insert(p) }
        }
        .sheet(item: $editor.editing) { m in TextSheet(mark: m) { editor.page?.marks.put($0) } }
        .sheet(item: $export) { ShareSheet(items: [$0.url]) }
        .alert("Rename notebook", isPresented: $renaming) {
            TextField("Name", text: $title)
            Button("Rename") { let t = title.trimmingCharacters(in: .whitespaces); if !t.isEmpty { library.update(session.id) { $0.title = t } } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            BarButton("chevron.left", "Back to notebooks") { editor.page?.marks.endTyping(); session.pager.saveNow(); session.tutor.reset(); close() }
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                Toolbar(editor: editor) { insertMenu }
                ScrollView(.horizontal, showsIndicators: false) { Toolbar(editor: editor) { insertMenu } }.clipShape(Capsule())
            }
            Spacer(minLength: 0)
            claudeButton
            moreMenu
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var claudeButton: some View {
        Button { asking.toggle(); if !asking { session.tutor.reset() } } label: {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(asking ? .white : Palette.claude)
                .frame(width: 44, height: 44)
                .background(asking ? Palette.claudeFill : Palette.surface, in: Circle())
                .overlay(Circle().strokeBorder(asking ? .clear : Palette.line, lineWidth: 1))
        }
        .accessibilityLabel("Ask Claude")
        .accessibilityIdentifier("claude")
        .accessibilityHint("Asks Claude about what's on your screen")
    }

    private var insertMenu: some View {
        Menu {
            Button { photos = true } label: { Label("Photo", systemImage: "photo") }
            if VNDocumentCameraViewController.isSupported { Button { scanning = true } label: { Label("Scan with camera", systemImage: "doc.viewfinder") } }
            Button {
                if let i = UIPasteboard.general.image { editor.page?.addPicture(i) }
                else if let t = UIPasteboard.general.string, let page = editor.page {
                    let v = page.visibleRect
                    page.marks.put(Mark(kind: .note, origin: CGPoint(x: v.minX + 40, y: v.midY - 60), width: min(520, v.width - 80), steps: [Mark.Step(say: t)], byUser: true))
                } else { library.problem = "There's no text or picture to paste." }
            } label: { Label("Paste", systemImage: "doc.on.clipboard") }
            Divider()
            Button { session.pager.insertPage() } label: { Label("New page", systemImage: "plus.rectangle.portrait") }
            Button { addingPDF = true } label: { Label("PDF pages", systemImage: "doc.badge.plus") }
        } label: {
            Image(systemName: "plus").font(.system(size: 18)).foregroundStyle(Palette.ink).frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Add to page").accessibilityIdentifier("insert")
    }

    private var bookmarked: Bool { notebook.flatMap { $0.pages.indices.contains(editor.index) ? $0.pages[editor.index].isBookmarked : nil } ?? false }

    private var moreMenu: some View {
        Menu {
            Button { session.pager.saveNow(); searching = true } label: { Label("Find in this notebook", systemImage: "magnifyingglass") }
            Button { title = notebook?.title ?? ""; renaming = true } label: { Label("Rename", systemImage: "character.cursor.ibeam") }
            if editor.page?.page.pdf == nil {
                Menu {
                    ForEach(Paper.allCases) { p in Button(p.name) { session.pager.setPaper(p) } }
                } label: { Label("Paper", systemImage: "square.grid.3x3") }
            }
            Toggle(isOn: Binding(get: { editor.ruler }, set: { editor.ruler = $0 })) { Label("Ruler", systemImage: "ruler") }
            Menu {
                Button("Open all") { editor.page?.marks.setAllTape(open: true) }
                Button("Cover all") { editor.page?.marks.setAllTape(open: false) }
            } label: { Label("Tape on this page", systemImage: "rectangle.on.rectangle.slash") }
            Button {
                session.pager.saveNow()
                guard let n = notebook else { return }
                Task {
                    if let url = await PageRenderer.background({ try? PageRenderer.pdf(n.pages, title: n.title) }) { export = SharedFile(url: url) }
                    else { library.problem = "The PDF couldn't be made. Check that your iPad has free space." }
                }
            } label: { Label("Share as PDF", systemImage: "square.and.arrow.up") }
            Divider()
            Toggle(isOn: Binding(get: { editor.showClaude }, set: { editor.showClaude = $0 })) { Label("Show Claude's writing", systemImage: "eye") }
            Button(role: .destructive) {
                guard let m = editor.page?.marks else { return }
                m.set(m.items.filter(\.byUser), name: "Clear Claude's Writing")
            } label: { Label("Clear Claude's writing on this page", systemImage: "eraser") }
            Divider()
            Button { settings = true } label: { Label("Settings", systemImage: "gearshape") }
        } label: { BarIcon("ellipsis") }
        .accessibilityLabel("More")
        .accessibilityIdentifier("more")
    }

    private var pageCounter: some View {
        Button { session.pager.saveNow(); overview = true } label: {
            Text("\(editor.index + 1) of \(editor.count)")
                .font(.system(size: 14, weight: .medium)).monospacedDigit()
                .foregroundStyle(Palette.quiet)
                .padding(.horizontal, 14).frame(height: 36)
                .background(Palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
                .padding(4)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Page \(editor.index + 1) of \(editor.count). Show all pages")
        .accessibilityIdentifier("pages")
    }

    private var bookmarkButton: some View {
        Button { let i = editor.index; library.update(session.id, touch: false) { if $0.pages.indices.contains(i) { $0.pages[i].bookmarked = !$0.pages[i].isBookmarked } } } label: {
            Image(systemName: bookmarked ? "bookmark.fill" : "bookmark").font(.system(size: 15, weight: .medium))
                .foregroundStyle(bookmarked ? Palette.accent : Palette.quiet)
                .frame(width: 36, height: 36).background(Palette.surface, in: Circle()).overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
                .padding(4).contentShape(Rectangle())
        }
        .accessibilityLabel(bookmarked ? "Remove bookmark" : "Bookmark this page").accessibilityIdentifier("bookmark")
    }
}

struct SharedFile: Identifiable { let id = UUID(); let url: URL }

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

struct BarIcon: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: 44, height: 44)
            .background(Palette.surface, in: Circle())
            .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
    }
}

struct BarButton: View {
    let icon: String, label: String, action: () -> Void
    init(_ icon: String, _ label: String, action: @escaping () -> Void) { self.icon = icon; self.label = label; self.action = action }
    var body: some View { Button(action: action) { BarIcon(icon) }.accessibilityLabel(label) }
}

// MARK: - Toolbar

/// The system document scanner, which finds the paper's edges and flattens it.
struct PaperScanner: UIViewControllerRepresentable {
    let done: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let c = VNDocumentCameraViewController()
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let owner: PaperScanner
        init(_ o: PaperScanner) { owner = o }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            owner.done((0..<scan.pageCount).map(scan.imageOfPage))
            owner.dismiss()
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { owner.dismiss() }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { owner.dismiss() }
    }
}

struct Toolbar<Insert: View>: View {
    @Bindable var editor: Editor
    @ViewBuilder let insert: () -> Insert
    @State private var options: Tool?
    @State private var colorSlot: Int?

    var body: some View {
        HStack(spacing: 2) {
            tool(.pen, "pencil.tip", "Pen")
            tool(.highlighter, "highlighter", "Highlighter")
            tool(.eraser, "eraser", "Eraser")
            tool(.lasso, "lasso", "Select")
            tool(.text, "textformat", "Text")
            tool(.tape, "eye.slash", "Tape")
            insert()
            if editor.tool == .pen || editor.tool == .highlighter {
                rule
                ForEach(0..<3, id: \.self) { swatch($0) }
            }
            rule
            step("arrow.uturn.backward", "Undo", editor.canUndo) { editor.undo() }
            step("arrow.uturn.forward", "Redo", editor.canRedo) { editor.redo() }
        }
        .padding(.horizontal, 5)
        .frame(height: 50)
        .background(Palette.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .animation(.snappy(duration: 0.22), value: editor.tool)
    }

    private var rule: some View { Palette.line.frame(width: 1, height: 22).padding(.horizontal, 5) }

    private func tool(_ t: Tool, _ icon: String, _ name: String) -> some View {
        let on = editor.tool == t
        return Button {
            // A second tap on the same tool opens its settings.
            if on, t == .pen || t == .highlighter || t == .eraser { options = t } else { editor.select(t) }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 18, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : Palette.ink)
                .frame(width: 40, height: 40)
                .background(on ? Color(uiColor: UIColor(hex: "#2747B0")) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("tool.\(t.rawValue)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .popover(isPresented: Binding(get: { options == t }, set: { if !$0 { options = nil } })) {
            ToolOptions(tool: t, settings: $editor.settings).presentationCompactAdaptation(.popover)
        }
    }

    private func swatch(_ i: Int) -> some View {
        let pen = editor.tool == .pen
        let hex = pen ? editor.settings.penColors[i] : editor.settings.markerColors[i]
        let on = (pen ? editor.settings.penColor : editor.settings.markerColor) == i
        return Button {
            if on { colorSlot = i } else if pen { editor.settings.penColor = i } else { editor.settings.markerColor = i }
        } label: {
            Circle().fill(Color(uiColor: UIColor(hex: hex)))
                .overlay(Circle().strokeBorder(Palette.quiet.opacity(0.35), lineWidth: 0.5))
                .frame(width: 22, height: 22)
                .padding(4)
                .overlay(Circle().strokeBorder(on ? Palette.ink : .clear, lineWidth: 2))
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Color \(i + 1)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .popover(isPresented: Binding(get: { colorSlot == i }, set: { if !$0 { colorSlot = nil } })) {
            ColorOptions(marker: !pen, hex: Binding(
                get: { pen ? editor.settings.penColors[i] : editor.settings.markerColors[i] },
                set: { if pen { editor.settings.penColors[i] = $0 } else { editor.settings.markerColors[i] = $0 } }))
                .presentationCompactAdaptation(.popover)
        }
    }

    private func step(_ icon: String, _ name: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(Palette.ink.opacity(on ? 1 : 0.28))
                .frame(width: 38, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!on).accessibilityLabel(name).accessibilityIdentifier(name.lowercased())
    }
}

struct ToolOptions: View {
    let tool: Tool
    @Binding var settings: ToolSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch tool {
            case .pen:
                Picker("Pen", selection: $settings.pen) { ForEach(ToolSettings.Pen.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                sample(width: settings.penWidth, color: settings.penColors[settings.penColor], opacity: 1)
                Slider(value: $settings.penWidth, in: 1...12) { Text("Thickness") }
            case .highlighter:
                sample(width: settings.markerWidth, color: settings.markerColors[settings.markerColor], opacity: 0.6)
                Slider(value: $settings.markerWidth, in: 10...50) { Text("Thickness") }
                Toggle("Straighten along text", isOn: $settings.straightMarker).font(.system(size: 16))
            default:
                Picker("Eraser", selection: $settings.eraseWhole) { Text("Whole stroke").tag(true); Text("Only what I touch").tag(false) }.pickerStyle(.segmented)
                if !settings.eraseWhole { Slider(value: $settings.eraserWidth, in: 8...80) { Text("Size") } }
            }
        }
        .tint(Palette.accent)
        .padding(20)
        .frame(width: 320)
    }

    private func sample(width: Double, color: String, opacity: Double) -> some View {
        Canvas { ctx, size in
            var p = Path()
            p.move(to: CGPoint(x: 28, y: size.height * 0.62))
            p.addCurve(to: CGPoint(x: size.width - 28, y: size.height * 0.38), control1: CGPoint(x: size.width * 0.35, y: -size.height * 0.1), control2: CGPoint(x: size.width * 0.65, y: size.height * 1.1))
            ctx.stroke(p, with: .color(Color(uiColor: UIColor(hex: color)).opacity(opacity)), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        .frame(height: 76)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

struct ColorOptions: View {
    let marker: Bool
    @Binding var hex: String
    private var choices: [String] {
        marker ? ["#FFD84D", "#FFB26B", "#FF9EBB", "#D9A8FF", "#9CC7FF", "#8FE3A8", "#86E3DC", "#D5DADF"]
               : ["#18222D", "#6B7682", "#2747B0", "#1E88C9", "#7A3FB0", "#C62F3B", "#D9661F", "#8A5A2B"]
    }

    var body: some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 8), count: 4), spacing: 8) {
                ForEach(choices, id: \.self) { c in
                    Button { hex = c } label: {
                        Circle().fill(Color(uiColor: UIColor(hex: c))).frame(width: 32, height: 32).padding(4)
                            .overlay(Circle().strokeBorder(c == hex ? Palette.ink : .clear, lineWidth: 2))
                            .frame(width: 44, height: 44)
                    }.buttonStyle(.plain)
                }
            }
            ColorPicker("Any color", selection: Binding(get: { Color(uiColor: UIColor(hex: hex)) }, set: { hex = UIColor($0).hex }), supportsOpacity: false)
                .font(.system(size: 15))
        }
        .padding(18)
        .frame(width: 244)
    }
}

// MARK: - Choosing part of the page

struct AreaPicker: View {
    let done: (CGRect?) -> Void
    @State private var rect: CGRect?

    var body: some View {
        ZStack(alignment: .top) {
            Canvas { ctx, size in
                var p = Path(CGRect(origin: .zero, size: size))
                if let rect { p.addRoundedRect(in: rect, cornerSize: CGSize(width: 8, height: 8)) }
                ctx.fill(p, with: .color(Color(uiColor: UIColor(hex: "#18222D")).opacity(0.32)), style: FillStyle(eoFill: true))
                if let rect { ctx.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(.white), lineWidth: 2) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { rect = CGRect(from: $0.startLocation, to: $0.location) }
                .onEnded { done(CGRect(from: $0.startLocation, to: $0.location)) })
            .accessibilityIdentifier("areaPicker")
            HStack(spacing: 14) {
                Text("Drag around the part you want help with")
                Button("Cancel") { done(nil) }.fontWeight(.semibold).foregroundStyle(Palette.accent)
            }
            .font(.system(size: 16))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 20).frame(height: 48)
            .background(Palette.surface, in: Capsule())
            .padding(.top, 40)
        }
    }
}

// MARK: - Editing text

struct TextSheet: View {
    @State var mark: Mark
    let save: (Mark) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach($mark.steps) { $s in
                        VStack(alignment: .leading, spacing: 8) {
                            TextField(mark.byUser ? "Type here" : "Explanation", text: $s.say, axis: .vertical)
                                .font(.system(size: 18)).focused($focus, equals: s.id)
                                .accessibilityIdentifier("text.field")
                            if !mark.byUser, mark.kind != .label, !s.calc.isEmpty {
                                TextField("Calculation", text: $s.calc, axis: .vertical)
                                    .font(.system(size: 18).monospacedDigit())
                                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                                    .padding(10)
                                    .background(Palette.well, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
                .padding(24)
            }
            .background(Palette.surface)
            .navigationTitle(mark.byUser ? "Text" : "Edit Claude's note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        mark.steps.removeAll { $0.say.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.calc.isEmpty }
                        if !mark.steps.isEmpty { save(mark) }
                        dismiss()
                    }
                }
            }
        }
        .onAppear { if mark.byUser { focus = mark.steps.first?.id } }
        .presentationDetents([.medium, .large])
    }
}
