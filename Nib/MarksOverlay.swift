import UIKit

/// One note, label or shape.
final class MarkView: UIView {
    var mark: Mark { didSet { refit() } }
    var progress: CGFloat = 1 { didSet { setNeedsDisplay() } }

    init(_ m: Mark) {
        mark = m
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        refit()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refit() {
        let b = MarkRenderer.bounds(mark)
        frame = b.insetBy(dx: -2, dy: -2)
        accessibilityLabel = mark.kind == .hint && !mark.revealed ? "Hint" : mark.steps.map { $0.say + " " + $0.calc }.joined(separator: "\n")
        accessibilityIdentifier = "mark.\(mark.kind.rawValue)"
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        cg.translateBy(x: -frame.minX, y: -frame.minY)
        MarkRenderer.draw(mark, in: cg, progress: progress)
    }
}

/// Sits above the ink. Touches pass straight through to the page, except on the item you selected.
final class MarksOverlay: UIView, UIEditMenuInteractionDelegate {
    private weak var owner: PageController?
    private let content = UIView()
    private let outline = CAShapeLayer()
    private let grip = UIView()
    private var views: [String: MarkView] = [:]
    private(set) var items: [Mark] = []
    private(set) var selected: String?
    private var before: [Mark] = []
    private var writing: (ids: [String], start: CFTimeInterval, link: CADisplayLink)?
    private lazy var menu = UIEditMenuInteraction(delegate: self)
    private lazy var drag = UIPanGestureRecognizer(target: self, action: #selector(moved(_:)))
    private lazy var resize = UIPanGestureRecognizer(target: self, action: #selector(resized(_:)))
    private lazy var press = UITapGestureRecognizer(target: self, action: #selector(pressed))

    var showClaude = true { didSet { for v in views.values { v.isHidden = !v.mark.byUser && !showClaude }; if !showClaude { select(nil) } } }
    var visibleItems: [Mark] { items.filter { $0.byUser || showClaude } }

    init(owner: PageController) {
        self.owner = owner
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light
        clipsToBounds = true
        content.layer.anchorPoint = .zero
        addSubview(content)
        outline.fillColor = nil
        outline.strokeColor = UIColor(hex: "#2747B0").cgColor
        layer.addSublayer(outline)
        grip.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        let dot = UIView(frame: CGRect(x: 17, y: 10, width: 10, height: 24))
        dot.backgroundColor = .white
        dot.layer.cornerRadius = 5
        dot.layer.borderWidth = 2
        dot.layer.borderColor = UIColor(hex: "#2747B0").cgColor
        dot.isUserInteractionEnabled = false
        grip.addSubview(dot)
        grip.isHidden = true
        grip.accessibilityLabel = "Change width"
        grip.accessibilityIdentifier = "mark.width"
        grip.addGestureRecognizer(resize)
        addSubview(grip)
        addInteraction(menu)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !grip.isHidden, grip.frame.contains(point) { return grip }
        if let id = selected, let v = views[id], v.convert(v.bounds, to: self).insetBy(dx: -10, dy: -10).contains(point) { return v }
        return nil
    }

    // MARK: Following the page

    func follow(_ canvas: UIScrollView) {
        content.transform = CGAffineTransform(scaleX: canvas.zoomScale, y: canvas.zoomScale)
        content.layer.position = CGPoint(x: -canvas.contentOffset.x, y: -canvas.contentOffset.y)
        placeOutline()
    }

    private var detail: CGFloat = 2
    func sharpen(zoom: CGFloat) {
        detail = min(7, max(2, zoom * traitCollection.displayScale))
        for v in views.values where v.contentScaleFactor != detail { v.contentScaleFactor = detail; v.setNeedsDisplay() }
    }

    private func placeOutline() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let id = selected, let v = views[id] else { outline.path = nil; grip.isHidden = true; return }
        let r = v.convert(v.bounds, to: self).insetBy(dx: -4, dy: -4)
        outline.lineWidth = 1.5
        outline.path = CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil)
        grip.isHidden = !(v.mark.kind == .note || (v.mark.kind == .hint && v.mark.revealed))
        grip.center = CGPoint(x: r.maxX, y: r.midY)
    }

    // MARK: Contents

    func load(_ m: [Mark]) { items = m; sync() }

    private func sync() {
        let ids = Set(items.map(\.id))
        for (id, v) in views where !ids.contains(id) { v.removeFromSuperview(); views[id] = nil }
        for m in items {
            if let v = views[m.id] { if v.mark != m { v.mark = m } } else {
                let v = MarkView(m)
                v.contentScaleFactor = detail
                v.isHidden = !m.byUser && !showClaude
                views[m.id] = v
                content.addSubview(v)
            }
        }
        if let s = selected, !ids.contains(s) { selected = nil }
        placeOutline()
    }

    /// Every change goes through here, so undo covers notes as well as ink.
    func set(_ new: [Mark], from old: [Mark]? = nil, name: String) {
        let previous = old ?? items
        guard previous != new else { return }
        items = new
        sync()
        owner?.undoManager?.registerUndo(withTarget: self) { t in t.set(previous, name: name) }
        owner?.undoManager?.setActionName(name)
        owner?.marksChanged()
    }

    func put(_ m: Mark) {
        var next = items
        if let i = next.firstIndex(where: { $0.id == m.id }) { next[i] = m } else { next.append(m) }
        set(next, name: "Text")
    }

    func remove(_ id: String) { set(items.filter { $0.id != id }, name: "Delete") }

    func reveal(_ id: String) {
        guard var m = items.first(where: { $0.id == id }) else { return }
        m.revealed = true
        m.origin.x = min(m.origin.x, PageInfo.width - m.width - 10)
        set(items.map { $0.id == id ? m : $0 }, name: "Show Hint")
        animate([id])
    }

    func item(at p: CGPoint) -> Mark? {
        visibleItems.reversed().first { m in
            let b = MarkRenderer.bounds(m)
            guard b.insetBy(dx: -6, dy: -6).contains(p) else { return false }
            if m.isText || m.kind == .highlight { return true }
            // Shapes are picked by their line, so a big circle doesn't cover what's inside it.
            return m.kind != .ellipse && m.kind != .rect || !b.insetBy(dx: 34, dy: 34).contains(p)
        }
    }

    // MARK: Claude's writing appears stroke by stroke

    func add(_ new: [Mark]) {
        guard !new.isEmpty else { return }
        set(items + new, name: "Claude's Writing")
        animate(new.map(\.id))
    }

    private func animate(_ ids: [String]) {
        finishAnimation()
        guard !UIAccessibility.isReduceMotionEnabled, window != nil else { return }
        for id in ids { views[id]?.progress = 0 }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        writing = (ids, CACurrentMediaTime(), link)
    }

    private func finishAnimation() {
        guard let w = writing else { return }
        w.link.invalidate()
        for id in w.ids { views[id]?.progress = 1 }
        writing = nil
    }

    @objc private func tick() {
        guard let w = writing else { return }
        var t = CACurrentMediaTime() - w.start
        for id in w.ids {
            guard let v = views[id] else { continue }
            let length = v.mark.kind == .note ? min(2.4, 0.5 + Double(v.mark.steps.count) * 0.35) : 0.45
            let p = min(1, max(0, t / length))
            if v.progress != p { v.progress = p }
            t -= length
            if t < 0 { return }
        }
        finishAnimation()
    }

    override func willMove(toWindow w: UIWindow?) { super.willMove(toWindow: w); if w == nil { finishAnimation() } }

    // MARK: Moving, resizing, editing

    func select(_ id: String?) {
        guard selected != id else { return }
        if let old = selected, let v = views[old] { v.removeGestureRecognizer(drag); v.removeGestureRecognizer(press) }
        menu.dismissMenu()
        selected = id
        if let id, let v = views[id] {
            finishAnimation()
            v.addGestureRecognizer(drag); v.addGestureRecognizer(press)
            content.bringSubviewToFront(v)
            UISelectionFeedbackGenerator().selectionChanged()
            DispatchQueue.main.async { [weak self] in self?.openMenu() }
        }
        placeOutline()
    }

    @objc private func pressed() { openMenu() }

    private func openMenu() {
        guard let id = selected, let v = views[id] else { return }
        let r = v.convert(v.bounds, to: self)
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: r.midX, y: max(80, r.minY - 6))))
    }

    private func change(_ id: String, _ f: (inout Mark) -> Void) -> [Mark] {
        items.map { m in guard m.id == id else { return m }; var m = m; f(&m); return m }
    }

    private func dragged(_ g: UIPanGestureRecognizer, _ f: @escaping (inout Mark, CGPoint) -> Void) {
        guard let id = selected else { return }
        switch g.state {
        case .began: menu.dismissMenu(); before = items
        case .changed:
            let t = g.translation(in: content)
            guard let start = before.first(where: { $0.id == id }) else { return }
            var m = start
            f(&m, t)
            items = items.map { $0.id == id ? m : $0 }
            views[id]?.mark = m
            placeOutline()
        case .ended, .cancelled, .failed:
            guard !before.isEmpty else { return }
            let old = before
            before = []
            set(items, from: old, name: "Move")
        default: break
        }
    }

    @objc private func moved(_ g: UIPanGestureRecognizer) {
        guard let page = owner?.page else { return }
        dragged(g) { m, t in
            // Keep part of it on the page, so nothing can be lost off the edge.
            let b = MarkRenderer.bounds(m)
            let dx = min(max(t.x, 40 - b.maxX), page.size.width - 40 - b.minX), dy = min(max(t.y, 30 - b.maxY), page.size.height - 30 - b.minY)
            m.origin.x += dx; m.origin.y += dy
            m.points = m.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
    }

    @objc private func resized(_ g: UIPanGestureRecognizer) {
        dragged(g) { m, t in m.width = min(PageInfo.width - 10, max(140 * m.scale, m.width + t.x)) }
    }

    func editMenuInteraction(_ i: UIEditMenuInteraction, menuFor c: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let id = selected, let m = items.first(where: { $0.id == id }) else { return nil }
        var a: [UIMenuElement] = []
        if m.isText {
            a.append(UIAction(title: "Edit") { [weak self] _ in self?.owner?.edit(m) })
            a.append(UIAction(title: "Smaller") { [weak self] _ in self?.rescale(id, 0.88) })
            a.append(UIAction(title: "Larger") { [weak self] _ in self?.rescale(id, 1.14) })
        }
        a.append(UIAction(title: "Duplicate") { [weak self] _ in self?.duplicate(m) })
        a.append(UIAction(title: "Delete", attributes: .destructive) { [weak self] _ in self?.remove(id) })
        return UIMenu(children: a)
    }

    private func rescale(_ id: String, _ k: CGFloat) {
        set(change(id) { $0.scale = min(3, max(0.35, $0.scale * k)); if $0.kind != .label { $0.width = min(PageInfo.width - 10, $0.width * k) } }, name: "Text Size")
        DispatchQueue.main.async { [weak self] in self?.openMenu() }
    }

    private func duplicate(_ m: Mark) {
        var c = m
        c.id = UUID().uuidString
        c.origin.x += 24; c.origin.y += 24
        c.points = c.points.map { CGPoint(x: $0.x + 24, y: $0.y + 24) }
        set(items + [c], name: "Duplicate")
        select(c.id)
    }
}
