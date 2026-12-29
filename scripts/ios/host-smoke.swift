import AppKit
import WebKit

// Runs only against the synthetic Go bootstrap fixture supplied on stdin.
final class SmokeView: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let view: WKWebView
    init(config: Data) throws {
        var values = try JSONSerialization.jsonObject(with: config) as! [String: String]
        let assetKey = values.removeValue(forKey: "assetKey")
        let boot = try JSONSerialization.data(withJSONObject: values)
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        if #available(macOS 14.0, *) { settings.preferences.inactiveSchedulingPolicy = .none }
        let script = """
        globalThis.__coursiveBoot = \(String(decoding: boot, as: UTF8.self));
        const NativeWorker = Worker;
        globalThis.Worker = class extends NativeWorker {
            constructor(...args) {
                super(...args);
                this.addEventListener('message', event => {
                    if(event.data?.failed) webkit.messageHandlers.smoke.postMessage(event.data.diagnostic || 'worker initialization failed');
                });
                this.addEventListener('error',event => webkit.messageHandlers.smoke.postMessage(event.message || 'worker error'));
            }
        };
        """
        settings.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 32, height: 32), configuration: settings)
        super.init()
        settings.userContentController.add(self,name:"smoke")
        view.navigationDelegate = self
        var request = URLRequest(url: URL(string: values["origin"]!+"/_ipad/assets/host.html")!)
        request.setValue(assetKey, forHTTPHeaderField: "X-Coursive-Assets")
        view.load(request)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Execute and inspect a real QuickJS result from the packaged worker.
        let probe = """
        const wasm = await WebAssembly.compileStreaming(fetch('./quickjs.wasm'));
        const worker = new Worker('./codemode-worker.js', {type:'module'});
        try {
            return await new Promise((resolve,reject) => {
                worker.onmessage = ({data}) => {
                    if (data.type === 'done') resolve(data.ok && data.value === '42');
                    if (data.type === 'crash') reject(new Error(data.message));
                };
                worker.onerror = event => reject(new Error(event.message));
                worker.postMessage({init:{wasm,code:'return 6*7',tools:[],globals:[],pendingNamespaces:[],store:{},interrupt:new SharedArrayBuffer(4)}});
            });
        } finally { worker.terminate(); }
        """
        webView.callAsyncJavaScript(probe, arguments: [:], in: nil, in: .page) { result in
            switch result {
            case .success(let value) where value as? Bool == true:
                FileHandle.standardOutput.write(Data("wasm-ready\n".utf8))
            default:
                FileHandle.standardError.write(Data("QuickJS worker probe failed: \(result)\n".utf8))
                exit(1)
            }
        }
    }
    func userContentController(_ userContentController: WKUserContentController,didReceive message:WKScriptMessage){
        if let value = message.body as? String { FileHandle.standardError.write(Data((String(value.prefix(300))+"\n").utf8)) }
    }
}
let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
let host = try SmokeView(config: FileHandle.standardInput.readDataToEndOfFile())
application.run()
