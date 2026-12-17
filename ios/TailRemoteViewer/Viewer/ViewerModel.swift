import Combine
import Foundation
import UIKit
import WebKit

struct RemoteDisplay: Identifiable, Hashable {
    let id: String
    let name: String
    let width: Int
    let height: Int
    let primary: Bool
    let isVirtual: Bool

    var subtitle: String {
        var parts: [String] = []
        if width > 0 && height > 0 { parts.append("\(width) × \(height)") }
        if primary { parts.append("Main") }
        if isVirtual { parts.append("Virtual") }
        return parts.joined(separator: " · ")
    }
}

/// Owns the WKWebView that runs the host's own viewer page (video, touch, trackpad,
/// file transfer, display modes) and the native bridge into it.
@MainActor
final class ViewerModel: NSObject, ObservableObject {
    let startURL: URL
    let origin: URL
    let input = RemoteInput()
    let webView: WKWebView

    @Published private(set) var hostName = ""
    @Published private(set) var platform = ""
    @Published private(set) var displays: [RemoteDisplay] = []
    @Published private(set) var currentDisplayID = ""
    @Published private(set) var loadError: String?
    @Published private(set) var isLoading = true

    private var inputChanges: AnyCancellable?

    init(url: URL) {
        startURL = url
        origin = HostEntry.origin(of: url) ?? url

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = false
        config.websiteDataStore = .default() // keeps the host's auth cookie between launches
        config.defaultWebpagePreferences.preferredContentMode = .mobile

        let controller = WKUserContentController()
        if let url = Bundle.main.url(forResource: "bridge", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        config.userContentController = controller

        webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        #if DEBUG
        webView.isInspectable = true // Safari > Develop menu, debug builds only
        #endif

        super.init()
        controller.add(WeakScriptHandler(self), name: "trNative")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // Arguments are passed as real JS values (no string escaping needed).
        input.transport = { [weak webView] body, arguments in
            webView?.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { _ in }
        }
        // Re-render views that read input state (connection dot, modifier latches).
        inputChanges = input.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    func start() {
        guard webView.url == nil else { return }
        load(startURL)
    }

    func reload() {
        loadError = nil
        if webView.url == nil { load(startURL) } else { webView.reload() }
    }

    private func load(_ url: URL) {
        loadError = nil
        isLoading = true
        webView.load(URLRequest(url: url))
    }

    func disconnect() {
        input.releaseAll()
        // Let the page close its session on the host (it listens for pagehide).
        webView.loadHTMLString("", baseURL: nil)
    }

    // MARK: Displays

    func refreshStatus() {
        webView.callAsyncJavaScript(
            "return window.__trNative ? await window.__trNative.status() : null",
            arguments: [:], in: nil, in: .page
        ) { [weak self] result in
            guard let self, case .success(let value) = result, let dict = value as? [String: Any] else { return }
            Task { @MainActor in self.applyStatus(dict) }
        }
    }

    private func applyStatus(_ dict: [String: Any]) {
        hostName = dict["name"] as? String ?? hostName
        platform = dict["platform"] as? String ?? platform
        currentDisplayID = dict["current"] as? String ?? currentDisplayID
        let list = dict["displays"] as? [[String: Any]] ?? []
        displays = list.compactMap { d in
            guard let id = d["id"] as? String else { return nil }
            return RemoteDisplay(
                id: id,
                name: d["name"] as? String ?? id,
                width: (d["width"] as? NSNumber)?.intValue ?? 0,
                height: (d["height"] as? NSNumber)?.intValue ?? 0,
                primary: (d["primary"] as? NSNumber)?.boolValue ?? false,
                isVirtual: (d["isVirtual"] as? NSNumber)?.boolValue ?? false
            )
        }
        if currentDisplayID.isEmpty, let primary = displays.first(where: { $0.primary }) ?? displays.first {
            currentDisplayID = primary.id
        }
    }

    func select(_ display: RemoteDisplay) {
        guard display.id != currentDisplayID else { return }
        currentDisplayID = display.id
        webView.callAsyncJavaScript(
            "return window.__trNative ? window.__trNative.selectDisplay(id) : false",
            arguments: ["id": display.id], in: nil, in: .page
        ) { [weak self] result in
            guard let self else { return }
            if case .success(let value) = result, (value as? Bool) == true { return }
            // Fallback: load the display route directly (full page reload).
            Task { @MainActor in
                var components = URLComponents(url: self.origin, resolvingAgainstBaseURL: false)
                components?.path = "/display/" + display.id
                if let url = components?.url { self.load(url) }
            }
        }
    }

    // MARK: Bridge messages

    fileprivate func receive(_ body: Any) {
        guard let dict = body as? [String: Any], let type = dict["type"] as? String else { return }
        switch type {
        case "channel":
            let open = (dict["open"] as? Bool) ?? false
            input.channelChanged(open: open)
            if open { refreshStatus() }
        case "bridge":
            input.channelChanged(open: false)
        default:
            break
        }
    }
}

extension ViewerModel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" || isSameHost(url) {
            decisionHandler(.allow)
            return
        }
        // Anything outside the host (help links etc.) opens in Safari.
        if navigationAction.navigationType == .linkActivated, ["http", "https"].contains(url.scheme ?? "") {
            UIApplication.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    private func isSameHost(_ url: URL) -> Bool {
        url.host?.lowercased() == origin.host?.lowercased() && url.port == origin.port
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        refreshStatus()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    private func fail(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        isLoading = false
        loadError = error.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        input.channelChanged(open: false)
        webView.reload()
    }

    // window.open from the page (e.g. downloads): keep it in this web view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if isSameHost(url) { webView.load(navigationAction.request) } else { UIApplication.shared.open(url) }
        }
        return nil
    }

    // The page uses confirm()/alert() in a few places (e.g. switching direction).
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        present(message: message, cancellable: false) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        present(message: message, cancellable: true, completion: completionHandler)
    }

    private func present(message: String, cancellable: Bool, completion: @escaping (Bool) -> Void) {
        guard let presenter = webView.window?.rootViewController?.topMostPresented else {
            completion(false)
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        if cancellable {
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completion(false) })
        }
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completion(true) })
        presenter.present(alert, animated: true)
    }
}

private extension UIViewController {
    var topMostPresented: UIViewController {
        var top = self
        while let next = top.presentedViewController { top = next }
        return top
    }
}

/// WKUserContentController retains its handlers; this breaks the cycle.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: ViewerModel?
    init(_ target: ViewerModel) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        MainActor.assumeIsolated { target?.receive(body) }
    }
}
