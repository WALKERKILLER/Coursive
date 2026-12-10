import Foundation
import WebKit

// This private view runs only the application's bundled host. Plugin pages use
// independent WebViews and never receive the host bootstrap script.
final class WebAssistant: NSObject, WKNavigationDelegate {
    private var view: WKWebView?
    private var bootstrap: Data?
    private var entry: URL?
    private var assetKey: String?
    private var retry: DispatchWorkItem?
    private var failures = 0

    func start(_ data: Data) {
        guard var config = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let key = config.removeValue(forKey: "assetKey"), let origin = config["origin"], let url = URL(string: origin + "/_ipad/assets/host.html"),
              url.scheme == "http", url.host == "127.0.0.1", url.port != nil else { return }
        guard let boot = try? JSONSerialization.data(withJSONObject: config, options: .sortedKeys) else { return }
        if bootstrap == boot, assetKey == key, view != nil { return }
        stop()
        bootstrap = boot
        entry = url
        assetKey = key
        load()
    }

    private func load() {
        guard let entry, let bootstrap else { return }
        retry?.cancel()
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.preferences.inactiveSchedulingPolicy = .none
        settings.preferences.javaScriptCanOpenWindowsAutomatically = false
        let source = "if (location.href === '" + entry.absoluteString + "') globalThis.__coursiveBoot = " + String(decoding: bootstrap, as: UTF8.self) + ";"
        settings.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let host = WKWebView(frame: .zero, configuration: settings)
        view?.navigationDelegate = nil
        view?.stopLoading()
        view = host
        host.navigationDelegate = self
        var request = URLRequest(url: entry)
        request.setValue(assetKey, forHTTPHeaderField: "X-Coursive-Assets")
        host.load(request)
    }

    func stop() {
        retry?.cancel()
        retry = nil
        view?.navigationDelegate = nil
        view?.stopLoading()
        view = nil
        bootstrap = nil
        entry = nil
        assetKey = nil
        failures = 0
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == entry ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { failures = 0 }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { recover(webView) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { recover(webView) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { recover(webView) }

    private func recover(_ webView: WKWebView) {
        guard view === webView else { return }
        failures = min(failures + 1, 5)
        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.load() }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + pow(2.0, Double(failures - 1)), execute: work)
    }
}
