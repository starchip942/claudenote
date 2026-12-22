import Observation
import UIKit

/// One conversation about what's on screen. It starts when you tap Claude and ends when you close the panel.
@MainActor @Observable
final class Tutor {
    enum State: Equatable { case ready, working, done, failed(String) }
    var state = State.ready
    var answer = ""
    /// The part of the page you circled, in page units. Nil means everything on screen.
    var area: CGRect?
    @ObservationIgnored private var history: [[String: Any]] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pageId: String?

    func reset() {
        task?.cancel(); task = nil
        history = []; answer = ""; state = .ready; area = nil; pageId = nil
    }

    func stop() { task?.cancel(); task = nil; state = answer.isEmpty ? .ready : .done }

    func ask(_ question: String, editor: Editor, newPage: @escaping () -> PageController?) {
        guard state != .working, let page = editor.page else { return }
        let rect = (area ?? page.visibleRect).integral.intersection(page.page.rect)
        guard rect.width > 10, rect.height > 10 else { return }
        if pageId != page.page.id { history = []; pageId = page.page.id }
        let size = ClaudeImage.size(width: rect.width, height: rect.height)
        guard let jpeg = page.picture(rect, width: CGFloat(size.w)).jpegData(compressionQuality: 0.88) else { return }

        let line = Int(27 * Self.scale(rect) * CGFloat(size.w) / rect.width)
        var content: [[String: Any]] = pendingToolResults()
        content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]])
        content.append(["type": "text", "text": "The picture is \(size.w) x \(size.h) pixels. A line in a note is about \(line) px tall and a calc box about \(line * 2) px. Notes look best \(size.w * 2 / 5) to \(size.w * 7 / 10) px wide.\n\n\(question)"])
        let messages = history + [["role": "user", "content": content]]

        state = .working; answer = ""
        let model = ClaudeModel.current, key = Keychain.key, notes = UserDefaults.standard.string(forKey: "teachingNotes") ?? ""
        task = Task { [weak self] in
            do {
                let turn = try await ClaudeClient.ask(messages: messages, key: key, model: model, notes: notes) { [weak self, weak page] e in
                    guard let self, !Task.isCancelled else { return }
                    switch e {
                    case .text(let t): self.answer += t
                    case .writing(let w):
                        if w.newPage {
                            if let p = newPage() { Self.write(w, on: p, rect: CGRect(x: 0, y: 0, width: 1000, height: 1414), pixels: 1000) }
                        } else if let page { Self.write(w, on: page, rect: rect, pixels: CGFloat(size.w)) }
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.history = messages + [["role": "assistant", "content": turn]]
                self.answer = self.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                self.state = .done
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.state = .failed((error as? URLError).map { $0.code == .notConnectedToInternet ? "You're offline. Claude needs the internet, but everything else still works." : $0.localizedDescription } ?? error.localizedDescription)
            }
        }
    }

    /// The API wants an answer to each tool call before the next question.
    private func pendingToolResults() -> [[String: Any]] {
        guard let last = history.last, last["role"] as? String == "assistant", let blocks = last["content"] as? [[String: Any]] else { return [] }
        return blocks.filter { $0["type"] as? String == "tool_use" }.map {
            ["type": "tool_result", "tool_use_id": $0["id"] as? String ?? "", "content": "Written on the page. The student may have moved or changed it since."]
        }
    }

    /// Zoomed in, the student is working small, so Claude writes smaller too.
    static func scale(_ rect: CGRect) -> CGFloat { min(1, max(0.5, rect.width / PageInfo.width * 1.1)) }

    static func write(_ w: PageWriting, on page: PageController, rect: CGRect, pixels: CGFloat) {
        page.loadViewIfNeeded()
        let marks = convert(w, rect: rect, pixels: pixels, page: page.page)
        page.marks.add(place(marks, space: page.space(), page: page.page))
    }

    static func convert(_ w: PageWriting, rect: CGRect, pixels: CGFloat, page: PageInfo) -> [Mark] {
        let k = rect.width / pixels, batch = UUID().uuidString, s = scale(rect)
        func pt(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: min(max(0, rect.minX + CGFloat(x) * k), page.size.width), y: min(max(0, rect.minY + CGFloat(y) * k), page.size.height))
        }
        return w.items.compactMap { i in
            guard var m = Mark.Kind(rawValue: i.type).map({ Mark(kind: $0) }) else { return nil }
            m.batch = batch; m.scale = s
            switch m.kind {
            case .note, .label, .hint:
                guard let x = i.x, let y = i.y else { return nil }
                m.origin = pt(x, y)
                m.width = min(PageInfo.width - 20, max(240 * s, CGFloat(i.width ?? Double(420 * s / k)) * k))
                m.steps = (i.steps ?? []).map { Mark.Step(say: $0.say ?? "", calc: $0.calc ?? "") }
                if m.steps.isEmpty { m.steps = [Mark.Step(say: i.text ?? "")] }
                m.steps.removeAll { $0.say.isEmpty && $0.calc.isEmpty }
                guard !m.steps.isEmpty else { return nil }
            case .path:
                m.points = (i.points ?? []).filter { $0.count >= 2 }.map { pt($0[0], $0[1]) }
                guard m.points.count > 1 else { return nil }
            default:
                guard let x = i.x, let y = i.y, let x2 = i.x2, let y2 = i.y2 else { return nil }
                m.points = [pt(x, y), pt(x2, y2)]
            }
            return m
        }
    }

    /// Slides notes into the nearest empty space, so they never cover your writing or the question.
    static func place(_ marks: [Mark], space: SpaceMap, page: PageInfo) -> [Mark] {
        var space = space
        for m in marks where !m.isText && m.kind != .highlight {
            let b = MarkRenderer.bounds(m)
            if b.width * b.height < 60_000 { space.fill(x: b.minX, y: b.minY, w: b.width, h: b.height) }
        }
        return marks.map { m in
            guard m.kind == .note || m.kind == .hint else { return m }
            var best = m, box = MarkRenderer.bounds(m), found = false
            for k in [1, 0.8, 0.65] as [CGFloat] {
                var t = m
                t.width = m.width * k
                box = MarkRenderer.bounds(t)
                if let p = space.spot(x: box.minX, y: box.minY, w: box.width + 10, h: box.height + 10) {
                    t.origin = CGPoint(x: p.x + 5, y: p.y + 5); best = t; found = true
                    break
                }
            }
            if !found {
                box = MarkRenderer.bounds(m)
                best.origin.x = min(max(5, m.origin.x), max(5, page.size.width - box.width - 5))
                best.origin.y = min(max(5, m.origin.y), max(5, page.size.height - box.height - 5))
            }
            let b = MarkRenderer.bounds(best)
            space.fill(x: b.minX, y: b.minY, w: b.width, h: b.height)
            return best
        }
    }
}
