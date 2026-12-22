import SwiftUI

struct ClaudePanel: View {
    let session: Session
    let title: String
    let pickArea: () -> Void
    let hide: () -> Void
    @AppStorage("connected") private var connected = false
    @State private var question = ""
    @State private var copied = false
    @State private var opening = false

    private var tutor: Tutor { session.tutor }
    private let ideas: [(String, String)] = [
        ("Explain and solve", "Explain and solve this step by step, in the easiest way, and write it on the page."),
        ("Check my work", "Check my work. Mark the first mistake on the page, if there is one."),
        ("Give me a hint", "Put one hint on the page. Don't show the answer."),
        ("Rewrite my notes neatly", "Rewrite my notes neatly on a new page and improve the wording."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if connected { ask } else { setup }
        }
        .frame(width: 340)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 24, y: 10)
        .onAppear { if connected { start() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("claude.panel")
    }

    private func start() { tutor.start(session) { [title] in title } }

    private var header: some View {
        HStack(spacing: 4) {
            Text(!connected ? "Connect Claude" : tutor.area == nil ? "Claude can see this page" : "Claude can see the part you picked")
                .font(.system(size: connected ? 14 : 17, weight: connected ? .regular : .semibold)).foregroundStyle(connected ? Palette.quiet : Palette.ink)
            Spacer()
            if connected {
                Button { if tutor.area == nil { pickArea() } else { tutor.area = nil } } label: {
                    Image(systemName: tutor.area == nil ? "rectangle.dashed" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 16, weight: .medium)).frame(width: 40, height: 44)
                }
                .accessibilityLabel(tutor.area == nil ? "Pick part of the page" : "Use the whole screen")
                .accessibilityIdentifier("claude.area")
            }
            Button(action: hide) { Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).frame(width: 40, height: 44) }
                .accessibilityLabel("Hide")
        }
        .foregroundStyle(Palette.ink)
        .padding(.leading, 18).padding(.trailing, 6).padding(.top, 4)
    }

    // MARK: Asking

    private var ask: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ideas, id: \.0) { idea in
                Button { send(idea.1) } label: {
                    HStack {
                        Text(idea.0).font(.system(size: 17)).foregroundStyle(Palette.ink)
                        Spacer()
                        Image(systemName: "arrow.up.forward").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.quiet)
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .padding(.horizontal, 18).contentShape(Rectangle())
                }
                .buttonStyle(RowStyle())
                .disabled(opening)
            }
            HStack(alignment: .bottom, spacing: 6) {
                TextField("Ask something else", text: $question, axis: .vertical)
                    .font(.system(size: 17)).lineLimit(1...4).padding(.vertical, 11)
                    .onSubmit { send(question) }
                    .accessibilityIdentifier("claude.field")
                Button { send(question) } label: {
                    Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Palette.claudeFill.opacity(blank ? 0.35 : 1), in: Circle())
                        .frame(width: 44, height: 44)
                }
                .disabled(blank || opening).accessibilityLabel("Ask")
            }
            .padding(.leading, 16).padding(.trailing, 2)
            .background(Palette.well, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 10).padding(.top, 8)
            HStack(alignment: .firstTextBaseline) {
                Text(tutor.problem ?? (tutor.written > 0 ? "Claude wrote on your page." : "Opens Claude with your question. Press send there."))
                    .font(.system(size: 14)).foregroundStyle(tutor.problem == nil ? Palette.quiet : Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                Button("Stop") { tutor.stop(); hide() }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.claude).frame(minHeight: 44)
                    .accessibilityLabel("Stop sharing").accessibilityIdentifier("claude.stop")
            }
            .padding(.horizontal, 18).padding(.bottom, 6)
        }
    }

    private var blank: Bool { question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !opening else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        opening = true
        start()
        Task {
            await tutor.ask(t, session, title: title)
            opening = false
            if tutor.problem == nil { question = "" }
        }
    }

    // MARK: First time

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("You do this once. It uses your Claude plan, so there's nothing extra to pay.")
                .font(.system(size: 16)).lineSpacing(3).foregroundStyle(Palette.ink)
            step(1, "Copy your private link") {
                Button(copied ? "Copied" : "Copy link") { copyLink(); copied = true }.buttonStyle(PillStyle(filled: !copied)).accessibilityIdentifier("claude.copy")
            }
            step(2, "In Claude, choose Add custom connector. Name it Nib and paste the link.") {
                Link(destination: URL(string: "https://claude.ai/customize/connectors")!) { Text("Open Claude") }.buttonStyle(PillStyle(filled: copied))
            }
            step(3, "Come back here") {
                Button("It's added") { connected = true; start() }.buttonStyle(PillStyle(filled: false)).accessibilityIdentifier("claude.added")
            }
            Text("Don't share the link. Anyone who has it can see the page while you're sharing.")
                .font(.system(size: 14)).lineSpacing(2).foregroundStyle(Palette.quiet)
        }
        .padding(.horizontal, 18).padding(.top, 2).padding(.bottom, 18)
    }

    private func step(_ n: Int, _ text: String, @ViewBuilder _ action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.system(size: 16, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.claude)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.system(size: 16)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                action()
            }
        }
    }
}

/// The link stays off your other devices and leaves the clipboard by itself.
@MainActor func copyLink() {
    UIPasteboard.general.setItems([["public.utf8-plain-text": Bridge.mine.connectorLink]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(900)])
}

extension Palette { static let claudeFill = Color(uiColor: UIColor(hex: "#D25A10")) }

struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.background(configuration.isPressed ? Palette.well : .clear) }
}

struct PillStyle: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 16, weight: .semibold))
            .foregroundStyle(filled ? .white : Palette.ink)
            .padding(.horizontal, 18).frame(height: 44)
            .background(filled ? Palette.claudeFill : Palette.well, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
