import PencilKit
import UIKit

/// The paper. The whole page is one picture, so it never shows gaps. When you zoom in, sharp tiles
/// are laid over it, and until a tile is ready you simply see the picture underneath.
final class PaperView: UIView {
    private final class Tiles: UIView {
        final class Layer: CATiledLayer { override class func fadeDuration() -> CFTimeInterval { 0 } }
        override class var layerClass: AnyClass { Layer.self }
        let page: PageInfo
        init(_ page: PageInfo) {
            self.page = page
            super.init(frame: page.rect)
            let t = layer as! CATiledLayer
            t.levelsOfDetail = 1
            t.levelsOfDetailBias = 3
            t.tileSize = CGSize(width: 1024, height: 1024)
            backgroundColor = .clear
            isOpaque = false
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ rect: CGRect) {
            guard let cg = UIGraphicsGetCurrentContext() else { return }
            PageRenderer.drawPaper(page, in: cg)
        }
    }

    private static let queue = DispatchQueue(label: "nib.paper", qos: .userInitiated)
    private let page: PageInfo
    private let picture = UIImageView()
    private var tiles: Tiles?
    private var drawnWidth: CGFloat = 0

    init(page: PageInfo) {
        self.page = page
        super.init(frame: page.rect)
        backgroundColor = .white
        isUserInteractionEnabled = false
        picture.frame = bounds
        addSubview(picture)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Draws the page to match the screen exactly.
    func draw(pixelWidth: CGFloat) {
        let w = min(2800, pixelWidth.rounded())
        guard w > 0, w != drawnWidth else { return }
        drawnWidth = w
        let page = page
        Self.queue.async { [weak self] in
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1; f.opaque = true; f.preferredRange = .standard
            let k = w / page.size.width
            let image = UIGraphicsImageRenderer(size: CGSize(width: w, height: (page.size.height * k).rounded()), format: f).image { ctx in
                ctx.cgContext.scaleBy(x: k, y: k)
                PageRenderer.drawPaper(page, in: ctx.cgContext)
            }
            DispatchQueue.main.async { if let self, self.drawnWidth == w { self.picture.image = image } }
        }
    }

    func sharpen(_ on: Bool) {
        if on, tiles == nil { let t = Tiles(page); addSubview(t); tiles = t }
        if !on { tiles?.removeFromSuperview(); tiles = nil }
    }
}

/// One page. The PencilKit canvas is itself the scrolling and zooming view, which keeps ink sharp and
/// quick, and it only ever holds this page, so a long notebook writes as smoothly as a short one.
final class PageController: UIViewController, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    let page: PageInfo
    let canvas = PKCanvasView()
    private(set) lazy var marks = MarksOverlay(owner: self)
    private let paper: PaperView
    private weak var editor: Editor?
    private let history = UndoManager()
    private var loading = true
    private var inkDirty = false
    /// Goes up with every change, so sharing knows when to send a new picture.
    private(set) var version = 0
    private var unread = false
    private var saveTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var laidOutWidth: CGFloat = 0
    private let tap = UITapGestureRecognizer()
    private let tapePull = UIPanGestureRecognizer()
    private let turn = UILabel()
    /// Set while you're pulling past the edge of the page far enough to turn it.
    private var turning = 0
    var onTurn: ((Int) -> Void)?
    var isLast: () -> Bool = { false }
    // Watching the stroke in progress, for holding still and for scratching out.
    private var strokesBefore: [PKStroke]?
    private var holdTask: Task<Void, Never>?
    private var held = false
    private var holdPoint = CGPoint.zero
    var onChange: ((String) -> Void)?

    override var undoManager: UndoManager? { history }

    init(page: PageInfo, editor: Editor) {
        self.page = page
        self.editor = editor
        paper = PaperView(page: page)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    var isBlank: Bool { page.pdf == nil && canvas.drawing.strokes.isEmpty && marks.items.isEmpty }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.deskUI
        // Pages are white in dark mode too, so ink keeps the colour you picked.
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .pencilOnly
        #if DEBUG
        if CommandLine.arguments.contains("-fingerDraw") { canvas.drawingPolicy = .anyInput }
        #endif
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.showsHorizontalScrollIndicator = false
        canvas.showsVerticalScrollIndicator = false
        canvas.alwaysBounceVertical = true
        canvas.alwaysBounceHorizontal = false
        canvas.isDirectionalLockEnabled = true
        canvas.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(canvas)
        canvas.insertSubview(paper, at: 0)
        marks.under.frame = page.rect
        canvas.insertSubview(marks.under, aboveSubview: paper)
        turn.font = .systemFont(ofSize: 14, weight: .medium)
        turn.textColor = Palette.quietUI
        turn.textAlignment = .center
        canvas.addSubview(turn)
        marks.frame = view.bounds
        marks.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(marks)

        canvas.drawing = Disk.loadInk(page.id)
        marks.load(Disk.loadMarks(page.id))
        canvas.delegate = self
        loading = false

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        view.addInteraction(pencil)

        tap.addTarget(self, action: #selector(tapped(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        canvas.addGestureRecognizer(tap)
        tapePull.addTarget(self, action: #selector(pulledTape(_:)))
        tapePull.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        #if DEBUG
        if CommandLine.arguments.contains("-fingerDraw") { tapePull.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)] }
        #endif
        canvas.addGestureRecognizer(tapePull)
        canvas.drawingGestureRecognizer.addTarget(self, action: #selector(penMoved(_:)))
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)

        for n in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: n, object: history)
        }
        applyTool()
        applyVisibility()
    }

    @objc private func historyChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.editor?.page === self else { return }
            self.editor?.refreshUndo()
        }
    }

    func applyTool() {
        guard isViewLoaded, let editor else { return }
        canvas.tool = editor.settings.pkTool(editor.tool)
        let typing = editor.tool == .text || editor.tool == .tape
        canvas.drawingGestureRecognizer.isEnabled = !typing
        tapePull.isEnabled = editor.tool == .tape
        canvas.isRulerActive = editor.ruler
        if editor.tool != .text { marks.endTyping() }
        // Fingers select notes at any time. The Pencil only does so with the text tool, so it never misses a stroke.
        tap.allowedTouchTypes = typing ? [UITouch.TouchType.direct, .pencil].map { NSNumber(value: $0.rawValue) } : [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    func applyVisibility() {
        guard isViewLoaded else { return }
        marks.showClaude = editor?.showClaude ?? true
    }

    // MARK: Layout and zoom

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = canvas.bounds
        guard b.width > 0, b.width != laidOutWidth else { return }
        let fit = b.width / PageInfo.width
        let zoomed = laidOutWidth > 0 ? canvas.zoomScale / (laidOutWidth / PageInfo.width) : 1
        let top = laidOutWidth > 0 ? (canvas.contentOffset.y + canvas.contentInset.top) / canvas.zoomScale : 0
        laidOutWidth = b.width
        paper.draw(pixelWidth: b.width * traitCollection.displayScale)
        canvas.minimumZoomScale = min(fit, (b.height - topRoom - 24) / page.size.height)
        canvas.maximumZoomScale = fit * 5
        canvas.zoomScale = fit * zoomed
        layoutPage()
        canvas.contentOffset = CGPoint(x: -canvas.contentInset.left, y: top * canvas.zoomScale - canvas.contentInset.top)
        marks.follow(canvas)
        marks.sharpen(zoom: canvas.zoomScale)
    }

    private var topRoom: CGFloat { view.safeAreaInsets.top + 64 }

    private func layoutPage() {
        let z = canvas.zoomScale, w = page.size.width * z, h = page.size.height * z, b = canvas.bounds
        canvas.contentSize = CGSize(width: w, height: h)
        let side = max(0, (b.width - w) / 2)
        let spare = max(0, (b.height - topRoom - h - 24) / 2)
        canvas.contentInset = UIEdgeInsets(top: topRoom + spare, left: side, bottom: 24 + spare, right: side)
        paper.transform = CGAffineTransform(scaleX: z, y: z)
        paper.center = CGPoint(x: w / 2, y: h / 2)
        marks.under.transform = paper.transform
        marks.under.center = paper.center
        turn.frame = CGRect(x: 0, y: h + 22, width: w, height: 24)
        marks.follow(canvas)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        marks.follow(canvas)
        guard scrollView.isDragging, !scrollView.isZooming, onTurn != nil else { return }
        let inset = canvas.contentInset, low = max(-inset.top, canvas.contentSize.height + inset.bottom - canvas.bounds.height)
        let past = canvas.contentOffset.y - low, short = -inset.top - canvas.contentOffset.y
        let now = past > 80 ? 1 : short > 90 ? -1 : 0
        turn.text = isLast() ? (now == 1 ? "Let go to add a page" : "Pull up to add a page") : (now == 1 ? "Let go for the next page" : "Pull up for the next page")
        if now != turning { turning = now; if now != 0 { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        let t = turning
        turning = 0
        if t != 0 { onTurn?(t) }
    }

    /// Arriving from below means starting at the bottom of the page.
    func rest(atBottom: Bool) {
        view.layoutIfNeeded()
        let i = canvas.contentInset
        let low = max(-i.top, canvas.contentSize.height + i.bottom - canvas.bounds.height)
        canvas.contentOffset.y = atBottom ? low : -i.top
    }

    func reveal(_ r: CGRect) {
        view.layoutIfNeeded()
        let z = canvas.zoomScale, i = canvas.contentInset
        let low = max(-i.top, canvas.contentSize.height + i.bottom - canvas.bounds.height)
        canvas.contentOffset.y = min(max(-i.top, r.midY * z - canvas.bounds.height / 2), low)
        marks.flash(r)
    }

    private var keyboardTop = CGFloat.greatestFiniteMagnitude
    @objc private func keyboardChanged(_ n: Notification) {
        guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, view.window != nil else { return }
        keyboardTop = view.convert(f, from: nil).minY
        if keyboardTop >= view.bounds.height { keyboardTop = .greatestFiniteMagnitude }
        if marks.isTyping { DispatchQueue.main.async { [weak self] in self.map { $0.keepVisible($0.marks.fieldFrame) } } }
    }

    /// Scrolls typed text out from under the keyboard.
    func keepVisible(_ r: CGRect) {
        let over = r.maxY + 24 - keyboardTop
        if over > 0 { canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: canvas.contentOffset.y + over), animated: true) }
    }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { if !loading { layoutPage() } }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        marks.sharpen(zoom: scale)
        paper.sharpen(scale > canvas.bounds.width / PageInfo.width * 1.15)
    }

    /// The part of the page on screen, in page units.
    var visibleRect: CGRect {
        let z = canvas.zoomScale, top = view.safeAreaInsets.top
        return CGRect(x: canvas.contentOffset.x / z, y: (canvas.contentOffset.y + top) / z, width: canvas.bounds.width / z, height: (canvas.bounds.height - top) / z)
            .intersection(page.rect)
    }

    /// A rectangle drawn on the screen, in page units.
    func pageRect(_ r: CGRect) -> CGRect {
        let z = canvas.zoomScale
        return CGRect(x: (r.minX + canvas.contentOffset.x) / z, y: (r.minY + canvas.contentOffset.y) / z, width: r.width / z, height: r.height / z).intersection(page.rect)
    }

    func picture(_ rect: CGRect, width: CGFloat) -> UIImage {
        PageRenderer.image(page, ink: canvas.drawing, marks: marks.visibleItems, rect: rect, pixelWidth: width)
    }

    func space() -> SpaceMap { PageRenderer.space(page, ink: canvas.drawing, marks: marks.items) }

    // MARK: Pencil

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .began, editor?.page === self else { return }
        editor?.toggleEraser()
        let feedback = UICanvasFeedbackGenerator(view: view)
        feedback.alignmentOccurred(at: squeeze.hoverPose?.location ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY))
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard editor?.page === self else { return }
        editor?.undo()
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        idleTask?.cancel()
        marks.select(nil)
        marks.endTyping()
        strokesBefore = canvas.tool is PKInkingTool ? canvas.drawing.strokes : nil
        held = false
        if editor?.writing != true { editor?.writing = true }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.editor?.writing = false
        }
    }

    // MARK: Clean shapes, straight highlights and scratching out

    @objc private func penMoved(_ g: UIGestureRecognizer) {
        let p = g.location(in: view)
        switch g.state {
        case .began: held = false; holdPoint = p; waitForHold()
        case .changed:
            guard hypot(p.x - holdPoint.x, p.y - holdPoint.y) > 5 else { return }
            holdPoint = p
            held = false
            waitForHold()
        default: holdTask?.cancel()
        }
    }

    private func waitForHold() {
        holdTask?.cancel()
        guard (canvas.tool as? PKInkingTool)?.inkType != .marker else { return }
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(480))
            guard !Task.isCancelled, let self else { return }
            self.held = true
            UICanvasFeedbackGenerator(view: self.view).pathCompleted(at: self.holdPoint)
        }
    }

    private func finish(strokeAfter old: [PKStroke]) {
        let now = canvas.drawing
        guard now.strokes.count == old.count + 1, let last = now.strokes.last, let editor else { held = false; return }
        let points = last.path.interpolatedPoints(by: .distance(4)).map { $0.location.applying(last.transform) }
        let wasHeld = held
        held = false
        if editor.tool == .highlighter {
            guard editor.settings.straightMarker, let a = points.first, let b = points.last, abs(b.x - a.x) > 50 else { return }
            let ys = points.map(\.y), spread = ys.max()! - ys.min()!
            guard spread < abs(b.x - a.x) * 0.16 else { return }
            let y = ys.reduce(0, +) / CGFloat(ys.count)
            replace(now, with: old + [clean(last, along: ShapeGuess.line(CGPoint(x: a.x, y: y), CGPoint(x: b.x, y: y)).path)], name: "Highlight")
        } else if wasHeld {
            guard let shape = ShapeGuess.from(points) else { return }
            replace(now, with: old + [clean(last, along: shape.path)], name: "Shape")
        } else if UserDefaults.standard.object(forKey: "scratchOut") as? Bool ?? true, Scribble.looksLikeErasing(points) {
            // Only what is mostly under the scratch goes.
            let zone = last.renderBounds.insetBy(dx: -4, dy: -4)
            let keep = old.filter { s in
                guard s.renderBounds.intersects(zone) else { return true }
                let p = s.path.map { $0.location.applying(s.transform) }
                return p.filter(zone.contains).count * 10 < p.count * 6
            }
            guard keep.count < old.count else { return }
            replace(now, with: keep, name: "Scratch Out")
            UICanvasFeedbackGenerator(view: view).alignmentOccurred(at: holdPoint)
        }
    }

    private func clean(_ s: PKStroke, along path: [CGPoint]) -> PKStroke {
        let p = Array(s.path)
        func mid(_ f: (PKStrokePoint) -> CGFloat) -> CGFloat { let v = p.map(f).sorted(); return v[v.count / 2] }
        let size = CGSize(width: mid { $0.size.width }, height: mid { $0.size.height }), force = mid { $0.force }, opacity = mid { $0.opacity }
        let points = path.enumerated().map { i, q in
            PKStrokePoint(location: q, timeOffset: Double(i) * 0.005, size: size, opacity: opacity, force: force, azimuth: p[0].azimuth, altitude: p[0].altitude)
        }
        return PKStroke(ink: s.ink, path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    private func replace(_ before: PKDrawing, with strokes: [PKStroke], name: String) { setInk(PKDrawing(strokes: strokes), from: before, name: name) }

    private func setInk(_ new: PKDrawing, from old: PKDrawing, name: String) {
        strokesBefore = nil
        canvas.drawing = new
        history.registerUndo(withTarget: self) { t in t.setInk(old, from: new, name: name) }
        history.setActionName(name)
    }

    // MARK: Tape

    @objc private func pulledTape(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: canvas), t = g.translation(in: canvas), z = canvas.zoomScale
        let end = CGPoint(x: p.x / z, y: p.y / z), start = CGPoint(x: (p.x - t.x) / z, y: (p.y - t.y) / z)
        // A flat pull lays one line of tape. A diagonal one covers the whole box.
        let flat = abs(end.y - start.y) < 34
        let box = flat ? CGRect(x: min(start.x, end.x), y: start.y - 19, width: abs(end.x - start.x), height: 38) : CGRect(from: start, to: end)
        let m = Mark(kind: .tape, points: [box.origin, CGPoint(x: box.maxX, y: box.maxY)], byUser: true)
        switch g.state {
        case .began, .changed: marks.preview(m)
        case .ended: marks.preview(nil); if box.width > 14 { marks.put(m) }
        default: marks.preview(nil)
        }
    }

    // MARK: Pictures

    func addPicture(_ image: UIImage) {
        let longest = max(image.size.width, image.size.height) * image.scale, k = min(1, 2400 / max(1, longest))
        let size = CGSize(width: image.size.width * image.scale * k, height: image.size.height * image.scale * k)
        guard size.width > 1, size.height > 1 else { return }
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: f).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        // Screenshots and cut-outs keep their transparency; photos stay small.
        let alpha = image.cgImage.map { ![.none, .noneSkipFirst, .noneSkipLast].contains($0.alphaInfo) } ?? false
        let name = UUID().uuidString + (alpha ? ".png" : ".jpg")
        guard let data = alpha ? small.pngData() : small.jpegData(compressionQuality: 0.86), (try? data.write(to: Disk.imageURL(name), options: .atomic)) != nil else { return }
        let see = visibleRect, aspect = size.height / size.width
        let w = min(see.width * 0.6, see.height * 0.6 / aspect, size.width)
        let m = Mark(kind: .image, origin: CGPoint(x: see.midX - w / 2, y: max(10, see.midY - w * aspect / 2)), width: w, byUser: true, file: name, aspect: aspect)
        marks.put(m)
        marks.select(m.id)
    }

    // MARK: Saving

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !loading else { return }
        inkDirty = true
        version += 1
        unread = true
        if let old = strokesBefore, !history.isUndoing, !history.isRedoing {
            strokesBefore = nil
            DispatchQueue.main.async { [weak self] in self?.finish(strokeAfter: old) }
        }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func save() {
        saveTask?.cancel()
        guard isViewLoaded, inkDirty else { return }
        inkDirty = false
        Disk.save(ink: canvas.drawing, page.id)
        onChange?(page.id)
    }

    func readForSearch() {
        guard isViewLoaded, unread else { return }
        unread = false
        PageReader.readInk(page, canvas.drawing)
    }

    func marksChanged() {
        version += 1
        Disk.save(marks: marks.items, page.id)
        onChange?(page.id)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        marks.select(nil)
        marks.endTyping()
        save()
    }

    // MARK: Taps

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: canvas), z = canvas.zoomScale, at = CGPoint(x: p.x / z, y: p.y / z)
        if marks.isTyping {
            marks.endTyping()
        } else if let hit = marks.item(at: at) {
            // Tape opens with a tap. With the tape tool in hand, a tap selects it instead.
            if hit.kind == .hint && !hit.revealed || hit.kind == .tape && editor?.tool != .tape { marks.reveal(hit.id) } else { marks.select(hit.id) }
        } else if marks.selected != nil {
            marks.select(nil)
        } else if editor?.tool == .text, page.rect.contains(at) {
            let w = min(420, PageInfo.width - at.x - 12)
            marks.type(in: Mark(kind: .note, origin: CGPoint(x: at.x - 12, y: at.y - 24), width: max(160, w), steps: [Mark.Step()], byUser: true))
        }
    }

    func edit(_ m: Mark) { editor?.editing = m }
    func typing(_ on: Bool) { editor?.typing = on }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { g === tap }
}
