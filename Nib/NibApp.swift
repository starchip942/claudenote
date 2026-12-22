import SwiftUI

@main
struct NibApp: App {
    @State private var library = Library()
    var body: some Scene { WindowGroup { RootView().environment(library) } }
}

struct RootView: View {
    @Environment(Library.self) private var library
    @State private var session: Session?

    var body: some View {
        @Bindable var library = library
        ZStack {
            LibraryView(openPage: { n, page, query in
                session = Session(n, library: library)
                session?.pager.open(page, find: query)
            }, open: { n in session = Session(n, library: library) })
            if let s = session {
                EditorView(session: s) { session = nil }.id(s.id).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: session?.id)
        // A PDF opened or shared from another app.
        .onOpenURL { url in
            guard url.isFileURL else { return }
            session?.pager.saveNow()
            session?.tutor.stop()
            if let n = library.importPDFs([url], subject: nil) { session = Session(n, library: library) }
        }
        .tint(Palette.accent)
        .alert("Something went wrong", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
            Button("OK") {}
        } message: { Text(library.problem ?? "") }
        .task {
            // Claude may have written while iPadOS had closed Nib. Go back to that page and show it.
            guard session == nil, let id = await Tutor.waitingNotebook(), session == nil, let n = library.notebook(id), n.deleted == nil else { return }
            let s = Session(n, library: library)
            session = s
            s.tutor.start(s) { n.title }
        }
        #if DEBUG
        .onAppear { if let n = Demo.prepare(library) { session = Session(n, library: library); Demo.run(session!) } }
        #endif
    }
}
