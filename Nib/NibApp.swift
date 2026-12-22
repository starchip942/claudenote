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
            LibraryView { n in session = Session(n, library: library) }
            if let s = session {
                EditorView(session: s) { session = nil }.id(s.id).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: session?.id)
        .tint(Palette.accent)
        .alert("Something went wrong", isPresented: Binding(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
            Button("OK") {}
        } message: { Text(library.problem ?? "") }
        #if DEBUG
        .onAppear { if let n = Demo.prepare(library) { session = Session(n, library: library); Demo.run(session!) } }
        #endif
    }
}
