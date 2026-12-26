import WebKit
import AppKit

/// Visible window where the user logs into claude.ai once. We don't need
/// them to navigate anywhere specific or click anything on the page — once
/// login cookies exist in this persistent WKWebsiteDataStore, UsageAPI can
/// call the real usage endpoint directly. No element picking required.
final class ConnectWindowController: NSObject, WKNavigationDelegate, WKUIDelegate {
    private var window: NSWindow?
    private var webView: WKWebView?
    /// "Continue with Google" opens its own window; without one the button does nothing.
    private var popupWindow: NSWindow?
    private var popupView: WKWebView?
    private var statusLabel: NSTextField?
    var onDone: (() -> Void)?
    private let startURL: URL
    private let title: String
    private let prompt: String

    init(startURL: URL = URL(string: "https://claude.ai/login")!, title: String = "Connect Claude Account",
         prompt: String = "Log into your Claude account, then click Done. No need to navigate anywhere else.") {
        self.startURL = startURL; self.title = title; self.prompt = prompt
        super.init()
    }

    func show() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()

        let totalHeight: CGFloat = 700
        let totalWidth: CGFloat = 900
        let barHeight: CGFloat = 44

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight - barHeight), configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.autoresizingMask = [.width, .height]
        self.webView = webView

        let bar = NSView(frame: NSRect(x: 0, y: totalHeight - barHeight, width: totalWidth, height: barHeight))
        bar.autoresizingMask = [.width, .minYMargin]
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.05, blue: 0.16, alpha: 1).cgColor

        let doneButton = NSButton(title: "Done — I'm logged in", target: self, action: #selector(doneTapped))
        doneButton.bezelStyle = .rounded
        doneButton.frame = NSRect(x: 12, y: 8, width: 160, height: 28)

        let label = NSTextField(labelWithString: prompt)
        label.frame = NSRect(x: 182, y: 0, width: totalWidth - 194, height: barHeight)
        label.textColor = .white
        label.font = .systemFont(ofSize: 11)
        label.autoresizingMask = [.width]
        self.statusLabel = label

        bar.addSubview(doneButton)
        bar.addSubview(label)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight))
        container.addSubview(webView)
        container.addSubview(bar)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = container
        window.center()
        window.level = .floating   // Settings floats: an ordinary window opened underneath it
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        webView.load(URLRequest(url: startURL))
    }

    @objc private func doneTapped() {
        closePopup()
        window?.close()
        onDone?()
    }

    // MARK: Pop-ups

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        closePopup()
        // The page that asked must be given a view made with this configuration.
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 660), configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        let popup = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
        popup.title = navigationAction.request.url?.host ?? "Sign in"
        popup.isReleasedWhenClosed = false
        popup.contentView = view
        popup.center()
        popup.level = .floating
        popup.makeKeyAndOrderFront(nil)
        popupView = view
        popupWindow = popup
        return view
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === popupView { closePopup() }
    }

    /// The pop-up has no address bar: its title says whose page this is.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === popupView, let host = webView.url?.host { popupWindow?.title = host }
    }

    private func closePopup() {
        popupWindow?.close()
        popupWindow = nil
        popupView = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        statusLabel?.stringValue = prompt
    }
}
