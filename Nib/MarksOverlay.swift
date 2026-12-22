import UIKit

/// One note, picture, tape or shape.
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
        frame = MarkRenderer.bounds(mark).insetBy(dx: -2, dy: -2)
        switch mark.kind {
        case .hint where !mark.revealed: accessibilityLabel = "Hint"
        case .image: accessibilityLabel = "Picture"
        case .tape: accessibilityLabel = mark.revealed ? "Open tape" : "Tape"
        default: accessibilityLabel = mark.steps.map { $0.say + " " + $0.calc }.joined(separator: "\n")
        }
        accessibilityIdentifier = "mark.\(mark.kind.rawValue)"
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        cg.translateBy(x: -frame.minX, y: -frame.minY)
        MarkRenderer.draw(mark, in: cg, progress: progress)
    }
}

/// Everything on the page except ink. Pictures go under the ink, the rest goes over it.
/// Touches pass straight through to the page, except on the item you selected.
final class MarksOverlay: UIView, UIEditMenuInteractionDelegate, UITextViewDelegate {
    private weak var owner: PageController?
    /// Lives inside the canvas, below the ink. The page controller keeps it in place.
    let under = UIView()
    private let content = UIView()
    private let outline = CAShapeLayer()
    private let grip = UIView()
    /// An invisible handle over the selected item, so pictures under the ink can be dragged too.
    private let handle = UIView()
    private var views: [String: MarkView] = [:]
    private(set) var items: [Mark] = []
    private(set) var selected: String?
    private var before: [Mark] = []
    private var writing: (ids: [String], start: CFTimeInterval, link: CADisplayLink)?
    private lazy var menu = UIEditMenuInteraction(delegate: self)
    private var field: UITextView?
    private var fieldMark: Mark?
    private var zoom: CGFloat = 1

    var showClaude = true { didSet { for v in views.values { v.isHidden = !v.mark.byUser && !showClaude }; if !showClaude, let s = selected, items.first(where: { $0.id == s })?.byUser == false { select(nil) } } }
    var visibleItems: [Mark] { items.filter { $0.byUser || showClaude } }
    var isTyping: Bool { field != nil }
    var fieldFrame: CGRect { field?.frame ?? .zero }

    init(owner: PageController) {
        self.owner = owner
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light
        clipsToBounds = true
        under.isUserInteractionEnabled = false
        content.layer.anchorPoint = .zero
        addSubview(content)
        outline.fillColor = nil
        outline.strokeColor = UIColor(hex: "#2747B0").cgColor
        layer.addSublayer(outline)
        handle.isHidden = true
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(moved(_:))))
        handle.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(pressed)))
        addSubview(handle)
        grip.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        let dot = UIView(frame: CGRect(x: 17, y: 10, width: 10, height: 24))
        dot.backgroundColor = .white
        dot.layer.cornerRadius = 5
        dot.layer.borderWidth = 2
        dot.layer.borderColor = UIColor(hex: "#2747B0").cgColor
        dot.isUserInteractionEnabled = false
        grip.addSubview(dot)
        grip.isHidden = true
        grip.isAccessibilityElement = true
        grip.accessibilityLabel = "Change size"
        grip.accessibilityIdentifier = "mark.width"
        grip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resized(_:))))
        addSubview(grip)
        addInteraction(menu)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let field, field.frame.insetBy(dx: -12, dy: -12).contains(point) { return field.hitTest(convert(point, to: field), with: event) ?? field }
        if !grip.isHidden, grip.frame.contains(point) { return grip }
        if !handle.isHidden, handle.frame.contains(point) { return handle }
        return nil
    }

    // MARK: Following the page

    func follow(_ canvas: UIScrollView) {
        zoom = canvas.zoomScale
        content.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        content.layer.position = CGPoint(x: -canvas.contentOffset.x, y: -canvas.contentOffset.y)
        placeOutline()
        placeField()
    }

    private var detail: CGFloat = 2
    func sharpen(zoom: CGFloat) {
        detail = min(7, max(2, zoom * traitCollection.displayScale))
        for v in views.values where v.contentScaleFactor != detail { v.contentScaleFactor = detail; v.setNeedsDisplay() }
    }

    /// Page units to this view.
    private func onScreen(_ r: CGRect) -> CGRect { content.convert(r, to: self) }

    private func placeOutline() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let id = selected, let v = views[id] else { outline.path = nil; grip.isHidden = true; handle.isHidden = true; return }
        let r = onScreen(MarkRenderer.bounds(v.mark)).insetBy(dx: -5, dy: -5)
        outline.lineWidth = 1.5
        outline.path = CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil)
        handle.isHidden = false
        handle.frame = r.insetBy(dx: min(0, (r.width - 44) / 2), dy: min(0, (r.height - 44) / 2))
        grip.isHidden = !(v.mark.kind == .note || v.mark.kind == .image || (v.mark.kind == .hint && v.mark.revealed))
        grip.center = CGPoint(x: r.maxX, y: v.mark.kind == .image ? r.maxY : r.midY)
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
                (m.isUnder ? under : content).addSubview(v)
            }
        }
        if let s = selected, !ids.contains(s) { selected = nil }
        placeOutline()
    }

    /// Every change goes through here, so undo covers notes and pictures as well as ink.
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
        set(next, name: m.kind == .image ? "Picture" : m.kind == .tape ? "Tape" : "Text")
    }

    func remove(_ id: String) { set(items.filter { $0.id != id }, name: "Delete") }

    func reveal(_ id: String) {
        guard var m = items.first(where: { $0.id == id }) else { return }
        m.revealed = m.kind == .tape ? !m.revealed : true
        if m.kind == .hint { m.origin.x = min(m.origin.x, PageInfo.width - m.width - 10) }
        // Peeking under tape isn't an edit, so it stays out of undo.
        if m.kind == .tape { items = items.map { $0.id == id ? m : $0 }; sync(); owner?.marksChanged(); return }
        set(items.map { $0.id == id ? m : $0 }, name: "Show Hint")
        animate([id])
    }

    func setAllTape(open: Bool) {
        items = items.map { var m = $0; if m.kind == .tape { m.revealed = open }; return m }
        sync()
        owner?.marksChanged()
    }

    func item(at p: CGPoint) -> Mark? {
        // Topmost first; pictures lie under everything else.
        let top: [Mark] = Array(visibleItems.reversed())
        let order: [Mark] = top.filter { !$0.isUnder } + top.filter { $0.isUnder }
        return order.first { (m: Mark) -> Bool in
            let b = MarkRenderer.bounds(m)
            guard b.insetBy(dx: -6, dy: -6).contains(p) else { return false }
            // Shapes are picked by their line, so a big circle doesn't cover what's inside it.
            return m.kind != .ellipse && m.kind != .rect || !b.insetBy(dx: 34, dy: 34).contains(p)
        }
    }

    /// A tape being pulled out, before it's added.
    private var ghost: MarkView?
    func preview(_ m: Mark?) {
        guard let m else { ghost?.removeFromSuperview(); ghost = nil; return }
        if let ghost { ghost.mark = m } else { let g = MarkView(m); g.contentScaleFactor = detail; content.addSubview(g); ghost = g }
    }

    /// Points out a search result for a moment.
    func flash(_ r: CGRect) {
        let v = UIView(frame: r.insetBy(dx: -4, dy: -3))
        v.backgroundColor = UIColor(hex: "#FFC400").withAlphaComponent(0.4)
        v.layer.cornerRadius = 4
        content.addSubview(v)
        UIView.animate(withDuration: 0.6, delay: 1.6, options: []) { v.alpha = 0 } completion: { _ in v.removeFromSuperview() }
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
        menu.dismissMenu()
        selected = id
        if let id, let v = views[id] {
            finishAnimation()
            v.superview?.bringSubviewToFront(v)
            UISelectionFeedbackGenerator().selectionChanged()
            DispatchQueue.main.async { [weak self] in self?.openMenu() }
        }
        placeOutline()
    }

    @objc private func pressed() {
        // Tapping your own selected text again starts typing in it.
        if let id = selected, let m = items.first(where: { $0.id == id }), m.byUser, m.kind == .note { type(in: m) } else { openMenu() }
    }

    private func openMenu() {
        guard let id = selected, let v = views[id] else { return }
        let r = onScreen(MarkRenderer.bounds(v.mark))
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: min(max(r.midX, 60), bounds.width - 60), y: min(max(90, r.minY - 6), bounds.height - 60))))
    }

    private func change(_ id: String, _ f: (inout Mark) -> Void) -> [Mark] {
        items.map { m in guard m.id == id else { return m }; var m = m; f(&m); return m }
    }

    private func dragged(_ g: UIPanGestureRecognizer, _ f: (inout Mark, CGPoint) -> Void) {
        guard let id = selected else { return }
        switch g.state {
        case .began: menu.dismissMenu(); before = items
        case .changed:
            let t = g.translation(in: content)
            guard var m = before.first(where: { $0.id == id }) else { return }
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
        dragged(g) { m, t in m.width = min(PageInfo.width * 1.2, max(m.kind == .image ? 60 : 140 * m.scale, m.width + t.x)) }
    }

    func editMenuInteraction(_ i: UIEditMenuInteraction, menuFor c: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let id = selected, let m = items.first(where: { $0.id == id }) else { return nil }
        var a: [UIMenuElement] = []
        if m.isText {
            a.append(UIAction(title: "Edit") { [weak self] _ in if m.byUser { self?.type(in: m) } else { self?.owner?.edit(m) } })
            a.append(UIAction(title: "Smaller") { [weak self] _ in self?.rescale(id, 0.88) })
            a.append(UIAction(title: "Larger") { [weak self] _ in self?.rescale(id, 1.14) })
        }
        a.append(UIAction(title: "Copy") { _ in
            if let f = m.file { UIPasteboard.general.image = UIImage(contentsOfFile: Disk.imageURL(f).path) }
            else { UIPasteboard.general.string = m.steps.flatMap { [$0.say, $0.calc] }.filter { !$0.isEmpty }.joined(separator: "\n") }
        })
        a.append(UIAction(title: "Duplicate") { [weak self] _ in self?.duplicate(m) })
        a.append(UIAction(title: "Delete", attributes: .destructive) { [weak self] _ in self?.remove(id) })
        return UIMenu(children: a)
    }

    func editMenuInteraction(_ i: UIEditMenuInteraction, targetRectFor c: UIEditMenuConfiguration) -> CGRect {
        guard let id = selected, let v = views[id] else { return .null }
        return onScreen(MarkRenderer.bounds(v.mark)).insetBy(dx: 0, dy: -8)
    }

    private func rescale(_ id: String, _ k: CGFloat) {
        set(change(id) { $0.scale = min(4, max(0.35, $0.scale * k)); if $0.kind != .label { $0.width = min(PageInfo.width - 10, $0.width * k) } }, name: "Text Size")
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

    // MARK: Typing on the page

    func type(in m: Mark) {
        endTyping()
        select(nil)
        var m = m
        if m.steps.isEmpty { m.steps = [Mark.Step()] }
        fieldMark = m
        views[m.id]?.isHidden = true
        let f = UITextView()
        f.backgroundColor = .clear
        f.textContainerInset = .zero
        f.textContainer.lineFragmentPadding = 0
        f.isScrollEnabled = false
        f.delegate = self
        f.tintColor = UIColor(hex: "#2747B0")
        f.accessibilityIdentifier = "text.field"
        f.text = m.steps.map(\.say).joined(separator: "\n")
        f.layer.borderColor = UIColor(hex: "#2747B0").withAlphaComponent(0.35).cgColor
        f.inputAccessoryView = bar()
        field = f
        addSubview(f)
        styleField()
        owner?.typing(true)
        f.becomeFirstResponder()
    }

    func endTyping() {
        guard let f = field, var m = fieldMark else { return }
        field = nil; fieldMark = nil
        owner?.typing(false)
        let text = f.text.trimmingCharacters(in: .whitespacesAndNewlines)
        f.delegate = nil
        f.resignFirstResponder()
        f.removeFromSuperview()
        views[m.id]?.isHidden = false
        m.steps = [Mark.Step(id: m.steps.first?.id ?? UUID().uuidString, say: text)]
        if text.isEmpty { if items.contains(where: { $0.id == m.id }) { remove(m.id) } } else { put(m) }
    }

    func textViewDidEndEditing(_ t: UITextView) { endTyping() }

    private func styleField() {
        guard let f = field, let m = fieldMark else { return }
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2 * m.scale * zoom
        let look: [NSAttributedString.Key: Any] = [.font: MarkRenderer.textFont(m, zoom: zoom), .foregroundColor: MarkRenderer.color(m), .paragraphStyle: para]
        f.typingAttributes = look
        if f.markedTextRange == nil {
            let at = f.selectedRange
            f.textStorage.setAttributes(look, range: NSRange(location: 0, length: f.textStorage.length))
            f.selectedRange = at
        }
        fieldZoom = zoom
        placeField()
    }

    private var fieldZoom: CGFloat = 0
    private func placeField() {
        guard let f = field, let m = fieldMark else { return }
        if fieldZoom != zoom, fieldZoom != 0 { fieldZoom = zoom; styleField(); return }
        let pad = MarkRenderer.textInset * m.scale
        let at = onScreen(CGRect(x: m.origin.x + pad, y: m.origin.y + pad, width: m.width - pad * 2, height: 10))
        f.frame = CGRect(x: at.minX, y: at.minY, width: at.width, height: max(30, f.sizeThatFits(CGSize(width: at.width, height: .greatestFiniteMagnitude)).height))
    }

    func textViewDidChange(_ t: UITextView) { placeField(); owner?.keepVisible(t.frame) }

    func textView(_ t: UITextView, shouldChangeTextIn r: NSRange, replacementText s: String) -> Bool {
        guard s == "\n" else { return true }
        // Lists carry on by themselves, and an empty bullet ends the list.
        let all = t.text as NSString, line = all.lineRange(for: NSRange(location: r.location, length: 0)), body = all.substring(with: line)
        guard body.hasPrefix("• ") else { return true }
        if body.trimmingCharacters(in: .whitespacesAndNewlines) == "•" {
            t.textStorage.replaceCharacters(in: NSRange(location: line.location, length: min(2, line.length)), with: "")
            t.selectedRange = NSRange(location: line.location, length: 0)
        } else { t.insertText("\n• ") }
        textViewDidChange(t)
        return false
    }

    private func bar() -> UIToolbar {
        let b = UIToolbar(frame: CGRect(x: 0, y: 0, width: 600, height: 50))
        b.sizeToFit()
        func item(_ icon: String, _ label: String, _ f: @escaping () -> Void) -> UIBarButtonItem {
            let i = UIBarButtonItem(primaryAction: UIAction(image: UIImage(systemName: icon)) { _ in f() })
            i.accessibilityLabel = label
            i.tintColor = UIColor(hex: "#18222D").withAlphaComponent(0.9)
            return i
        }
        func edit(_ f: @escaping (inout Mark) -> Void) { if var m = fieldMark { f(&m); fieldMark = m; styleField() } }
        let colors = ["#18222D", "#2747B0", "#C62F3B", "#0F7F86", "#D9661F"].map { hex in
            let i = item("circle.fill", "Color") { edit { $0.color = hex } }
            i.tintColor = UIColor(hex: hex)
            return i
        }
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.endTyping() })
        b.items = [item("bold", "Bold") { edit { $0.bold = !($0.bold ?? false) } },
                   item("textformat.size.smaller", "Smaller") { edit { $0.scale = max(0.35, $0.scale * 0.88) } },
                   item("textformat.size.larger", "Larger") { edit { $0.scale = min(4, $0.scale * 1.14) } },
                   item("list.bullet", "Bullet") { [weak self] in
                       guard let t = self?.field else { return }
                       let line = (t.text as NSString).lineRange(for: NSRange(location: t.selectedRange.location, length: 0)), at = t.selectedRange.location
                       t.selectedRange = NSRange(location: line.location, length: 0)
                       t.insertText("• ")
                       t.selectedRange = NSRange(location: at + 2, length: 0)
                   }, .fixedSpace(12)] + colors + [.flexibleSpace(), done]
        b.overrideUserInterfaceStyle = .light
        return b
    }
}
