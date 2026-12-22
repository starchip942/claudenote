import PencilKit
import UIKit

/// The paper: drawn in tiles, so it stays sharp when you zoom without redrawing the whole page.
final class PaperView: UIView {
    final class Tiles: CATiledLayer { override class func fadeDuration() -> CFTimeInterval { 0 } }
    override class var layerClass: AnyClass { Tiles.self }
    private let page: PageInfo

    init(page: PageInfo) {
        self.page = page
        super.init(frame: page.rect)
        let t = layer as! CATiledLayer
        t.levelsOfDetail = 1
        t.levelsOfDetailBias = 3
        t.tileSize = CGSize(width: 1024, height: 1024)
        backgroundColor = .white
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        PageRenderer.drawPaper(page, in: cg)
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
    private var saveTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var laidOutWidth: CGFloat = 0
    private let tap = UITapGestureRecognizer()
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
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(canvas)
        canvas.insertSubview(paper, at: 0)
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
        let typing = editor.tool == .text
        canvas.drawingGestureRecognizer.isEnabled = !typing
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
        marks.follow(canvas)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { marks.follow(canvas) }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { if !loading { layoutPage() } }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { marks.sharpen(zoom: scale) }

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

    // MARK: Saving

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !loading else { return }
        inkDirty = true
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

    func marksChanged() {
        Disk.save(marks: marks.items, page.id)
        onChange?(page.id)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        marks.select(nil)
        save()
    }

    // MARK: Taps

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: canvas), z = canvas.zoomScale, at = CGPoint(x: p.x / z, y: p.y / z)
        if let hit = marks.item(at: at) {
            if hit.kind == .hint, !hit.revealed { marks.reveal(hit.id) } else { marks.select(hit.id) }
        } else if marks.selected != nil {
            marks.select(nil)
        } else if editor?.tool == .text, page.rect.contains(at) {
            let w = min(420, PageInfo.width - at.x - 12)
            editor?.editing = Mark(kind: .note, origin: CGPoint(x: at.x - 12, y: at.y - 24), width: max(160, w), steps: [Mark.Step()], byUser: true)
        }
    }

    func edit(_ m: Mark) { editor?.editing = m }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { g === tap }
}
