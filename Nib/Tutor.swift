import Observation
import UIKit

/// Shares what's on screen with Claude, and puts what Claude writes on the page.
/// It starts when you tap the orange button and stops when you say so, when you leave, or after half an hour without use.
@MainActor @Observable
final class Tutor {
    private(set) var sharing = false
    private(set) var problem: String?
    /// How many times Claude has written since you started sharing.
    private(set) var written = 0
    /// The part of the page you picked, in page units. Nil means everything on screen.
    var area: CGRect? { didSet { sent = "" } }
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var sent = ""
    @ObservationIgnored private var areaPage: String?
    @ObservationIgnored private var lastUse = Date()

    private static var lastSeq: Int {
        get { UserDefaults.standard.integer(forKey: "lastWriting") }
        set { UserDefaults.standard.set(newValue, forKey: "lastWriting") }
    }

    /// Set while sharing, so writing that arrived while iPadOS had closed the app is still collected.
    static var wasSharing: Date? {
        get { UserDefaults.standard.object(forKey: "sharingSince") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "sharingSince") }
    }

    /// The notebook Claude wrote in while Nib was closed, if any.
    static func waitingNotebook() async -> String? {
        guard let t = wasSharing, t.timeIntervalSinceNow > -7000 else { return nil }
        return (try? await Bridge.mine.writings(after: lastSeq))?.compactMap(\.meta?.notebook).last
    }

    func start(_ s: Session, title: @escaping () -> String) {
        guard !sharing else { return }
        sharing = true; problem = nil; written = 0; sent = ""; lastUse = Date()
        Self.wasSharing = Date()
        loop = Task { [weak self, weak s] in
            while !Task.isCancelled {
                guard let self, let s else { return }
                if UIApplication.shared.applicationState == .active {
                    await self.sync(s, title: title())
                    if self.lastUse.timeIntervalSinceNow < -1800 { self.stop(); return }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        guard sharing else { return }
        loop?.cancel(); loop = nil
        sharing = false; area = nil; problem = nil
        Self.wasSharing = nil
        Task { await Bridge.mine.stop() }
    }

    /// Sends the page if it changed, then picks up anything Claude wrote.
    func sync(_ s: Session, title: String) async {
        do {
            if !s.editor.writing { try await send(s, title: title) }
            for w in try await Bridge.mine.writings(after: Self.lastSeq) {
                guard !Task.isCancelled else { return }
                if let m = w.meta, m.notebook != s.id { continue }
                apply(w, s)
                Self.lastSeq = max(Self.lastSeq, w.seq)
            }
            problem = nil
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch let e as URLError where e.code == .notConnectedToInternet {
            problem = "You're offline. Claude needs the internet, but everything else still works."
        } catch {
            problem = "Nib can't reach Claude's connector right now. It keeps trying."
        }
    }

    private func send(_ s: Session, title: String) async throws {
        guard let page = s.editor.page else { return }
        if area != nil, let p = areaPage, p != page.page.id { area = nil }
        areaPage = page.page.id
        let rect = (area ?? page.visibleRect).integral.intersection(page.page.rect)
        guard rect.width > 10, rect.height > 10 else { return }
        let look = "\(page.page.id) \(page.version) \(rect)"
        guard look != sent else { return }
        var size = ClaudeImage.size(width: rect.width, height: rect.height)
        var jpeg = Bridge.jpeg(page.picture(rect, width: CGFloat(size.w)))
        if jpeg == nil {
            size = (size.w * 3 / 4, size.h * 3 / 4)
            jpeg = Bridge.jpeg(page.picture(rect, width: CGFloat(size.w)), limit: 110_000)
        }
        guard let jpeg else { return }
        let info = ScreenInfo(notebook: s.id, pageId: page.page.id, rect: rect, w: size.w, h: size.h,
                              line: Int(27 * Self.scale(rect) * CGFloat(size.w) / rect.width), title: title, page: s.editor.index + 1,
                              part: area != nil, notes: String((UserDefaults.standard.string(forKey: "teachingNotes") ?? "").prefix(1500)))
        try await Bridge.mine.share(info, jpeg: jpeg)
        sent = look
        lastUse = Date()
    }

    func apply(_ w: Bridge.Writing, _ s: Session) {
        guard let input = w.input, let m = w.meta, s.pager.has(m.pageId) else { return }
        if s.editor.page?.page.id != m.pageId { s.pager.open(m.pageId) }
        guard let page = s.editor.page else { return }
        let more = { s.pager.insertPage(blank: .dots) }
        if input.newPage {
            if let p = more() { Self.write(input, on: p, rect: CGRect(x: 0, y: 0, width: 1000, height: 1414), pixels: 1000, newPage: more) }
        } else {
            Self.write(input, on: page, rect: m.rect, pixels: CGFloat(m.w), newPage: more)
        }
        written += 1
        lastUse = Date()
    }

    /// Opens Claude with the question typed in. The page is sent first, so it's there when Claude looks.
    func ask(_ question: String, _ s: Session, title: String) async {
        lastUse = Date()
        await sync(s, title: title)
        guard problem == nil else { return }
        let q = "Look at my page in Nib. " + question
        var c = URLComponents(string: "claude://claude.ai/new")!
        c.queryItems = [URLQueryItem(name: "q", value: q)]
        if let u = c.url, await UIApplication.shared.open(u) { return }
        c.scheme = "https"
        if let u = c.url { await UIApplication.shared.open(u) }
    }

    /// Zoomed in, the student is working small, so Claude writes smaller too.
    static func scale(_ rect: CGRect) -> CGFloat { min(1, max(0.5, rect.width / PageInfo.width * 1.1)) }

    /// Shapes stay on the figure. A note with no empty space to go to moves to a fresh page, never over the question.
    @discardableResult
    static func write(_ w: PageWriting, on page: PageController, rect: CGRect, pixels: CGFloat, newPage: () -> PageController?) -> Bool {
        page.loadViewIfNeeded()
        let (here, homeless) = place(convert(w, rect: rect, pixels: pixels, page: page.page), space: page.space(), page: page.page)
        page.marks.add(here)
        guard !homeless.isEmpty, let next = newPage() else { return false }
        next.loadViewIfNeeded()
        var y: CGFloat = 90
        next.marks.add(homeless.map { m in
            var m = m
            m.width *= 1 / m.scale; m.scale = 1
            m.width = min(820, max(560, m.width))
            m.origin = CGPoint(x: 90, y: y)
            y += MarkRenderer.bounds(m).height + 30
            return m
        })
        return true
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

    /// Slides notes into the nearest empty space. Returns the ones that fit nowhere separately.
    static func place(_ marks: [Mark], space: SpaceMap, page: PageInfo) -> (placed: [Mark], homeless: [Mark]) {
        var space = space
        for m in marks where !m.isText && m.kind != .highlight {
            let b = MarkRenderer.bounds(m)
            if b.width * b.height < 60_000 { space.fill(x: b.minX, y: b.minY, w: b.width, h: b.height) }
        }
        var placed: [Mark] = [], homeless: [Mark] = []
        for m in marks {
            guard m.kind == .note || m.kind == .hint else { placed.append(m); continue }
            var fit: Mark?
            // Try it as asked, then wider and flatter, narrower, and a little smaller.
            for (width, text) in [(1, 1), (1.5, 1), (0.75, 1), (1.6, 0.85), (0.9, 0.85)] as [(CGFloat, CGFloat)] {
                var t = m
                t.scale = m.scale * text
                t.width = min(PageInfo.width - 40, m.width * width)
                let b = MarkRenderer.bounds(t)
                if let p = space.spot(x: b.minX, y: b.minY, w: b.width + 10, h: b.height + 10) {
                    t.origin = CGPoint(x: p.x + 5, y: p.y + 5)
                    fit = t
                    break
                }
                if m.kind == .hint { break }
            }
            guard let fit else { homeless.append(m); continue }
            let b = MarkRenderer.bounds(fit)
            space.fill(x: b.minX, y: b.minY, w: b.width, h: b.height)
            placed.append(fit)
        }
        return (placed, homeless)
    }
}
