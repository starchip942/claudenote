import SwiftUI
import UIKit

/// Swipe sideways between pages. Only nearby pages are kept in memory.
@MainActor
final class PagerController: UIPageViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    let notebookId: String
    private let library: Library
    private let editor: Editor
    private var pages: [PageInfo]
    private var cache: [String: PageController] = [:]
    /// The empty page waiting past the end. It joins the notebook only if you swipe onto it.
    private var draft: PageInfo?
    /// Swiping on from an empty last page would only pile up empty pages.
    private var stoppedAtEnd = false

    init(notebook: Notebook, library: Library, editor: Editor) {
        notebookId = notebook.id
        self.library = library
        self.editor = editor
        pages = notebook.pages
        super.init(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 16])
        dataSource = self
        delegate = self
        show(min(max(0, notebook.lastPage), pages.count - 1), animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.deskUI
        // Turning pages is for fingers, so a fast Pencil stroke never flips one.
        for case let s as UIScrollView in view.subviews { s.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)] }
        NotificationCenter.default.addObserver(self, selector: #selector(saveNow), name: UIApplication.willResignActiveNotification, object: nil)
    }

    @objc func saveNow() {
        current?.readForSearch()
        for c in cache.values { c.save() }
        Disk.finish()
    }

    private func controller(_ p: PageInfo) -> PageController {
        if let c = cache[p.id] { return c }
        let c = PageController(page: p, editor: editor)
        c.onChange = { [weak self] id in
            guard let self else { return }
            self.library.pageChanged(id)
            self.library.update(self.notebookId) { _ in }
            if self.stoppedAtEnd {
                // The page controller remembers the old answer until its data source is set again.
                self.stoppedAtEnd = false
                self.dataSource = nil
                self.dataSource = self
            }
        }
        c.isLast = { [weak self] in self?.pages.last?.id == p.id }
        c.onTurn = { [weak self] d in self?.turn(d) }
        cache[p.id] = c
        return c
    }

    private var current: PageController? { viewControllers?.first as? PageController }
    private func index(_ vc: UIViewController) -> Int? { (vc as? PageController).flatMap { c in pages.firstIndex { $0.id == c.page.id } } }

    func show(_ i: Int, animated: Bool) {
        guard pages.indices.contains(i) else { return }
        let from = current.flatMap { index($0) } ?? i
        setViewControllers([controller(pages[i])], direction: i >= from ? .forward : .reverse, animated: animated && i != from)
        landed()
    }

    /// Pulling past the bottom or top of a page.
    private func turn(_ d: Int) {
        guard let c = current, let i = index(c) else { return }
        if pages.indices.contains(i + d) {
            show(i + d, animated: true)
            current?.rest(atBottom: d < 0)
        } else if d > 0, !c.isBlank { insertPage() }
    }

    func has(_ id: String) -> Bool { pages.contains { $0.id == id } }

    func open(_ id: String, find query: String = "") {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        show(i, animated: false)
        guard query.count > 1 else { return }
        let p = pages[i]
        Task {
            let r = await Task.detached { Finder.place(query, on: p) }.value
            if let r, current?.page.id == p.id { current?.reveal(r) }
        }
    }

    private var left: PageController?

    private func landed() {
        guard let c = current else { return }
        if let l = left, l !== c { l.readForSearch() }
        left = c
        if let d = draft, d.id == c.page.id {
            draft = nil
            pages.append(d)
            library.update(notebookId) { $0.pages.append(d) }
        }
        let i = index(c) ?? 0
        editor.page = c
        editor.index = i
        editor.count = pages.count
        library.update(notebookId, touch: false) { $0.lastPage = i }
        // Keep a few pages around so undo still works when you flip back.
        for (id, vc) in cache where vc !== c && vc.parent == nil {
            if let j = pages.firstIndex(where: { $0.id == id }), abs(j - i) <= 2 { continue }
            if id == draft?.id { continue }
            vc.save()
            cache[id] = nil
        }
    }

    func pageViewController(_ p: UIPageViewController, viewControllerBefore vc: UIViewController) -> UIViewController? {
        guard let i = index(vc), i > 0 else { return nil }
        return controller(pages[i - 1])
    }

    func pageViewController(_ p: UIPageViewController, viewControllerAfter vc: UIViewController) -> UIViewController? {
        guard let i = index(vc) else { return nil }
        if i + 1 < pages.count { return controller(pages[i + 1]) }
        if (vc as? PageController)?.isBlank == true { stoppedAtEnd = true; return nil }
        let d = draft ?? blank(like: pages[i])
        draft = d
        return controller(d)
    }

    func pageViewController(_ p: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        if completed { landed() }
    }

    private func blank(like p: PageInfo) -> PageInfo { PageInfo(paper: p.pdf == nil ? p.paper : .dots) }

    // MARK: Changes from the page overview

    func reload(showing i: Int) {
        guard let n = library.notebook(notebookId) else { return }
        pages = n.pages
        draft = nil
        for (id, _) in cache where !pages.contains(where: { $0.id == id }) { cache[id] = nil }
        show(min(max(0, i), pages.count - 1), animated: false)
    }

    /// Adds a page after this one and turns to it.
    @discardableResult
    func insertPage(blank paper: Paper? = nil) -> PageController? {
        guard let c = current, let i = index(c) else { return nil }
        var p = blank(like: c.page)
        if let paper { p.paper = paper }
        library.update(notebookId) { $0.pages.insert(p, at: min(i + 1, $0.pages.count)) }
        pages.insert(p, at: i + 1)
        draft = nil
        show(i + 1, animated: true)
        return controller(p)
    }

    /// Puts PDF pages in after this one.
    func insert(_ new: [PageInfo]) {
        guard let c = current, let i = index(c), !new.isEmpty else { return }
        library.update(notebookId) { $0.pages.insert(contentsOf: new, at: min(i + 1, $0.pages.count)) }
        pages.insert(contentsOf: new, at: i + 1)
        draft = nil
        show(i + 1, animated: true)
    }

    /// Changes the lines under your writing. The writing stays.
    func setPaper(_ paper: Paper) {
        guard let c = current, let i = index(c), c.page.pdf == nil else { return }
        c.save()
        Disk.finish()
        pages[i].paper = paper
        library.update(notebookId) { n in if n.pages.indices.contains(i) { n.pages[i].paper = paper } }
        cache[c.page.id] = nil
        library.pageChanged(c.page.id)
        show(i, animated: false)
    }
}

struct Pager: UIViewControllerRepresentable {
    let controller: PagerController
    func makeUIViewController(context: Context) -> PagerController { controller }
    func updateUIViewController(_ c: PagerController, context: Context) {}
}
