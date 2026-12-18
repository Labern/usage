#if PERSONAL_BUILD
import WebKit

/// Personal build only, reached only from this Mac (`/api/debug-sniff`).
/// Loads claude.ai/settings/usage in a hidden web view with Usage's own
/// sign-in, and records which claude.ai API calls the page makes and what they
/// return, so we can find where "Limit resets · N available" comes from
/// instead of guessing. Nothing leaves the Mac.
final class ResetSniffer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private var webView: WKWebView?
    private var calls: [[String: Any]] = []
    private var completion: (([String: Any]) -> Void)?
    private static var current: ResetSniffer?

    static func run(seconds: Double = 18, completion: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async {
            let s = ResetSniffer()
            current = s
            s.start(seconds: seconds, completion: completion)
        }
    }

    private func start(seconds: Double, completion: @escaping ([String: Any]) -> Void) {
        self.completion = completion
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let hook = """
        (function(){
          const post = (o) => { try { window.webkit.messageHandlers.sniff.postMessage(o); } catch(e){} };
          const of = window.fetch;
          window.fetch = async function(input, init){
            const url = (typeof input === 'string') ? input : (input && input.url) || '';
            const r = await of.apply(this, arguments);
            if (url.includes('/api/')) {
              r.clone().text().then(t => post({url: url, status: r.status, body: t.slice(0, 4000)})).catch(()=>{});
            }
            return r;
          };
        })();
        """
        config.userContentController.addUserScript(WKUserScript(source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController.add(self, name: "sniff")
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: config)
        wv.navigationDelegate = self
        webView = wv
        wv.load(URLRequest(url: URL(string: "https://claude.ai/settings/usage")!))
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.finish() }
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        if let o = message.body as? [String: Any] { calls.append(o) }
    }

    private func finish() {
        let js = "Array.from(document.body.innerText.split('\\n')).filter(l => /reset|credit|available/i.test(l)).slice(0,60)"
        webView?.evaluateJavaScript(js) { [weak self] lines, _ in
            guard let self else { return }
            let out: [String: Any] = ["page": self.webView?.url?.absoluteString ?? "",
                                      "lines": lines ?? [], "calls": self.calls]
            self.webView?.configuration.userContentController.removeScriptMessageHandler(forName: "sniff")
            self.webView = nil
            self.completion?(out)
            ResetSniffer.current = nil
        }
    }
}
#endif
