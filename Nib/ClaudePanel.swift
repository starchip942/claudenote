import SwiftUI

struct ClaudePanel: View {
    @Bindable var tutor: Tutor
    let editor: Editor
    let pickArea: () -> Void
    let openSettings: () -> Void
    let newPage: () -> PageController?
    let close: () -> Void
    @State private var question = ""
    @State private var hasKey = !Keychain.key.isEmpty
    @State private var share: SharedFile?

    private let ideas: [(String, String)] = [
        ("Explain and solve", "Explain and solve this, step by step, in the easiest way."),
        ("Check my work", "Check my work. Show me the first mistake, if there is one."),
        ("Give me a hint", "Give me a hint only. Don't show the answer."),
        ("Rewrite my notes neatly", "Rewrite my notes neatly on a new page and improve the wording."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !hasKey { needsKey } else {
                switch tutor.state {
                case .ready: list
                case .working:
                    if tutor.answer.isEmpty {
                        HStack(spacing: 10) { ProgressView(); Text("Looking at your page") }
                            .font(.system(size: 16)).foregroundStyle(Palette.quiet).padding(.horizontal, 18).padding(.vertical, 14)
                    } else { answer }
                case .done: answer
                case .failed(let why):
                    Text(why).font(.system(size: 16)).foregroundStyle(Palette.ink).padding(.horizontal, 18).padding(.vertical, 12)
                }
                field
            }
        }
        .frame(width: 340)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 24, y: 10)
        .onReceive(NotificationCenter.default.publisher(for: .claudeKeyChanged)) { _ in hasKey = !Keychain.key.isEmpty }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("claude.panel")
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(tutor.area == nil ? "Sees what's on your screen" : "Sees the part you picked")
                .font(.system(size: 14)).foregroundStyle(Palette.quiet)
            Spacer()
            if hasKey {
                Button { if tutor.area == nil { pickArea() } else { tutor.area = nil } } label: {
                    Image(systemName: tutor.area == nil ? "rectangle.dashed" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 16, weight: .medium)).frame(width: 40, height: 44)
                }
                .accessibilityLabel(tutor.area == nil ? "Pick part of the page" : "Use the whole screen")
                .accessibilityIdentifier("claude.area")
                .disabled(tutor.state == .working)
            }
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).frame(width: 40, height: 44) }
                .accessibilityLabel("Close")
        }
        .foregroundStyle(Palette.ink)
        .padding(.leading, 18).padding(.trailing, 6).padding(.top, 4)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(ideas, id: \.0) { idea in
                Button { send(idea.1) } label: {
                    Text(idea.0).font(.system(size: 17)).foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        .padding(.horizontal, 18).contentShape(Rectangle())
                }
                .buttonStyle(RowStyle())
            }
        }
        .padding(.bottom, 4)
    }

    private var answer: some View {
        ViewThatFits(in: .vertical) {
            answerText
            ScrollView { answerText }
        }
        .frame(maxHeight: 260)
    }

    private var answerText: some View {
        Text(tutor.answer.isEmpty ? "Done. It's on your page." : tutor.answer)
            .font(.system(size: 16)).lineSpacing(3).foregroundStyle(Palette.ink)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 10)
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(tutor.state == .done ? "Ask something else" : "Ask about this page", text: $question, axis: .vertical)
                .font(.system(size: 17)).lineLimit(1...4)
                .padding(.vertical, 11)
                .onSubmit { send(question) }
                .accessibilityIdentifier("claude.field")
            Button { if tutor.state == .working { tutor.stop() } else { send(question) } } label: {
                Image(systemName: tutor.state == .working ? "stop.fill" : "arrow.up")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Palette.claudeFill.opacity(canSend ? 1 : 0.35), in: Circle())
                    .frame(width: 44, height: 44)
            }
            .disabled(!canSend)
            .accessibilityLabel(tutor.state == .working ? "Stop" : "Ask")
        }
        .padding(.leading, 16).padding(.trailing, 2)
        .background(Palette.well, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(10)
    }

    private var canSend: Bool { tutor.state == .working || !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var needsKey: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add your Claude API key to get answers written on the page. You can also send this page to the Claude app.")
                .font(.system(size: 16)).lineSpacing(3).foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                Button("Add key", action: openSettings).buttonStyle(PillStyle(filled: true))
                Button("Send page") {
                    guard let page = editor.page, let png = page.picture(page.visibleRect, width: 1400).pngData() else { return }
                    let url = URL.temporaryDirectory.appending(path: "Page.png")
                    if (try? png.write(to: url)) != nil { share = SharedFile(url: url) }
                }
                .buttonStyle(PillStyle(filled: false))
            }
        }
        .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 18)
    }

    private func send(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        question = ""
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        tutor.ask(t, editor: editor, newPage: newPage)
    }
}

extension Notification.Name { static let claudeKeyChanged = Notification.Name("claudeKeyChanged") }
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
