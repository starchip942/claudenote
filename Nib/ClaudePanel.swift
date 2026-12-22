import SwiftUI

/// Claude beside your page: chat here, and what Claude writes appears on the paper.
struct ClaudePanel: View {
    let session: Session
    let title: String
    let pickArea: () -> Void
    let hide: () -> Void
    @AppStorage("connected") private var connected = false
    @State private var copied = false
    /// During setup, once you've gone to Claude's connector page.
    @State private var adding = false

    private var tutor: Tutor { session.tutor }
    private var chat: ClaudeChat { .shared }
    private let ideas: [(String, String)] = [
        ("Explain", "Look at my page in Nib. Explain and solve this step by step, in the easiest way, and write it on the page."),
        ("Check", "Look at my page in Nib. Check my work and mark the first mistake on the page, if there is one."),
        ("Hint", "Look at my page in Nib. Put one hint on the page. Don't show the answer."),
        ("Rewrite", "Look at my page in Nib. Rewrite my notes neatly on a new page and improve the wording."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if connected {
                HStack(spacing: 6) {
                    ForEach(ideas, id: \.0) { idea in
                        Button(idea.0) { chat.newChat(idea.1) }
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(Palette.well, in: Capsule())
                            .accessibilityHint("Starts a new chat with this question")
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 10)
                if let p = tutor.problem {
                    Text(p).font(.system(size: 14)).foregroundStyle(Palette.ink).padding(.horizontal, 18).padding(.bottom, 10)
                }
                page
            } else if adding {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Sign in, choose Add custom connector, name it Nib and paste your link.").font(.system(size: 15)).foregroundStyle(Palette.ink)
                    HStack(spacing: 8) {
                        Button("It's added") { connected = true; adding = false; chat.newChat(); start() }.buttonStyle(PillStyle(filled: true)).accessibilityIdentifier("claude.added")
                        Button(copied ? "Copied" : "Copy link") { copyLink(); copied = true }.buttonStyle(PillStyle(filled: false))
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 12)
                page
            } else { setup }
        }
        .frame(width: 400)
        .frame(maxHeight: connected || adding ? 760 : nil)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 24, y: 10)
        .onAppear { if connected { start() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("claude.panel")
    }

    private func start() { tutor.start(session) { [title] in title } }

    private var page: some View {
        ClaudeChatView().overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(!connected ? "Connect Claude" : tutor.area == nil ? "Claude can see this page" : "Claude can see the part you picked")
                .font(.system(size: connected ? 14 : 17, weight: connected ? .regular : .semibold)).foregroundStyle(connected ? Palette.quiet : Palette.ink)
            Spacer()
            if connected {
                Button { if tutor.area == nil { pickArea() } else { tutor.area = nil } } label: { icon(tutor.area == nil ? "rectangle.dashed" : "arrow.up.left.and.arrow.down.right") }
                    .accessibilityLabel(tutor.area == nil ? "Pick part of the page" : "Use the whole screen")
                    .accessibilityIdentifier("claude.area")
                Menu {
                    Button { chat.newChat() } label: { Label("New chat", systemImage: "square.and.pencil") }
                    Button { Task { await tutor.openApp(session, title: title) } } label: { Label("Use the Claude app instead", systemImage: "arrow.up.forward.app") }
                    Button(role: .destructive) { tutor.stop(); hide() } label: { Label("Stop sharing", systemImage: "eye.slash") }
                } label: { icon("ellipsis") }
                .accessibilityLabel("Chat options").accessibilityIdentifier("claude.options")
            }
            Button(action: hide) { icon("chevron.down") }.accessibilityLabel("Hide")
        }
        .foregroundStyle(Palette.ink)
        .padding(.leading, 18).padding(.trailing, 6).padding(.top, 4)
    }

    private func icon(_ n: String) -> some View { Image(systemName: n).font(.system(size: 15, weight: .semibold)).frame(width: 42, height: 44).contentShape(Rectangle()) }

    // MARK: First time

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("You do this once. It uses your Claude plan, so there's nothing extra to pay.")
                .font(.system(size: 16)).lineSpacing(3).foregroundStyle(Palette.ink)
            step(1, "Copy your private link") {
                Button(copied ? "Copied" : "Copy link") { copyLink(); copied = true }.buttonStyle(PillStyle(filled: !copied)).accessibilityIdentifier("claude.copy")
            }
            step(2, "Sign in to Claude and add the link as a custom connector") {
                Button("Open Claude") { adding = true; chat.open(ClaudeChat.connectors) }.buttonStyle(PillStyle(filled: copied)).accessibilityIdentifier("claude.open")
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
