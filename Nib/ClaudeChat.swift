import Observation
import SwiftUI
import WebKit

/// Claude's own website, shown beside your page. You sign in and send messages yourself, on your normal plan.
/// Nib never reads, fills in or presses anything on it; it only opens addresses.
@MainActor @Observable
final class ClaudeChat: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = ClaudeChat()
    static let home = URL(string: "https://claude.ai/new")!
    static let connectors = URL(string: "https://claude.ai/customize/connectors")!

    private(set) var loading = false
    private(set) var failure: String?
    /// A sign-in window that Claude's site opened.
    private(set) var popup: WKWebView?
    @ObservationIgnored private var wanted = ClaudeChat.home

    @ObservationIgnored private(set) lazy var web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        return make(c)
    }()

    private func make(_ c: WKWebViewConfiguration) -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: c)
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.accessibilityIdentifier = "claude.web"
        return w
    }

    func openIfNeeded() { if web.url == nil { open(Self.home) } }

    func open(_ url: URL) {
        failure = nil
        wanted = url
        web.load(URLRequest(url: url))
    }

    func newChat(_ question: String? = nil) {
        var c = URLComponents(url: Self.home, resolvingAgainstBaseURL: false)!
        if let question { c.queryItems = [URLQueryItem(name: "q", value: question)] }
        open(c.url ?? Self.home)
    }

    func retry() { open(web.url ?? wanted) }
    func closePopup() { popup?.stopLoading(); popup = nil }

    // MARK: Loading

    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { if w === web { loading = true } }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { if w === web { loading = false; failure = nil } }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(w, e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(w, e) }

    private func failed(_ w: WKWebView, _ e: Error) {
        guard w === web else { return }
        loading = false
        let e = e as NSError
        // A page that was replaced by another isn't a failure.
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        failure = e.code == NSURLErrorNotConnectedToInternet ? "You're offline. Claude needs the internet, but everything else still works." : "Claude didn't load."
    }

    /// iPadOS sometimes closes web pages to free memory.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { if w === web { w.reload() } }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = a.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if ["about", "blob", "data"].contains(scheme) { return .allow }
        guard scheme == "https" else { return .cancel }
        // Links in an answer open in Safari, so the chat stays put.
        if a.navigationType == .linkActivated, a.targetFrame?.isMainFrame != false, !Self.belongs(url) {
            await UIApplication.shared.open(url)
            return .cancel
        }
        return .allow
    }

    private static func belongs(_ url: URL) -> Bool {
        let h = url.host()?.lowercased() ?? ""
        return ["claude.ai", "claude.com", "anthropic.com", "accounts.google.com", "appleid.apple.com"].contains { h == $0 || h.hasSuffix("." + $0) }
    }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = a.request.url, url.scheme == "https", !Self.belongs(url) { UIApplication.shared.open(url); return nil }
        let p = make(c)
        popup = p
        return p
    }

    func webViewDidClose(_ w: WKWebView) { if w === popup { popup = nil } }
}

private struct WebHolder: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        attach(v)
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { attach(v) }
    private func attach(_ v: UIView) {
        guard web.superview !== v else { return }
        v.subviews.forEach { $0.removeFromSuperview() }
        web.frame = v.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.addSubview(web)
    }
}

struct ClaudeChatView: View {
    private var chat: ClaudeChat { .shared }

    var body: some View {
        ZStack(alignment: .top) {
            WebHolder(web: chat.popup ?? chat.web)
            if chat.loading { ProgressView().controlSize(.small).padding(10).background(Palette.surface, in: Circle()).padding(.top, 8) }
            if let f = chat.failure {
                VStack(spacing: 14) {
                    Text(f).font(.system(size: 16)).foregroundStyle(Palette.ink).multilineTextAlignment(.center)
                    Button("Try again") { chat.retry() }.buttonStyle(PillStyle(filled: false))
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.surface)
            }
            if chat.popup != nil {
                Button("Close sign-in") { chat.closePopup() }.buttonStyle(PillStyle(filled: false)).padding(8)
            }
        }
        .onAppear { chat.openIfNeeded() }
    }
}
