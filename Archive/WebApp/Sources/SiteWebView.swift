import SwiftUI
import WebKit

#if os(macOS)
typealias PlatformViewRepresentable = NSViewRepresentable
#else
typealias PlatformViewRepresentable = UIViewRepresentable
#endif

struct SiteWebView: PlatformViewRepresentable {
    let startURL: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func makeWebView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(SiteSchemeHandler(), forURLScheme: SiteSchemeHandler.scheme)
        config.websiteDataStore = .default() // persistent: keeps 5etools settings, homebrew, etc.
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        config.dataDetectorTypes = []
        #endif

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        #if DEBUG
        if #available(iOS 16.4, macOS 13.3, *) { webView.isInspectable = true }
        #endif
        webView.load(URLRequest(url: startURL))
        return webView
    }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    #else
    func makeUIView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    #endif

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        private func isInternal(_ url: URL) -> Bool {
            url.scheme == SiteSchemeHandler.scheme || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data"
        }

        private func openExternally(_ url: URL) {
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
        }

        // Keep site pages in the app; send real web links to the system browser.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if action.shouldPerformDownload { decisionHandler(.download); return }
            if isInternal(url) {
                decisionHandler(.allow)
            } else {
                if action.navigationType == .linkActivated || action.targetFrame?.isMainFrame == true {
                    openExternally(url)
                    decisionHandler(.cancel)
                } else {
                    decisionHandler(.allow) // sub-resources (they fail quietly when offline)
                }
            }
        }

        // target="_blank" / window.open: open internal links in the same view.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url {
                if isInternal(url) { webView.load(URLRequest(url: url)) } else { openExternally(url) }
            }
            return nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(response.canShowMIMEType ? .allow : .download)
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        // Exports (homebrew, settings, characters) are saved to Downloads (Mac) or the app's Documents folder,
        // which is visible in the Files app under "On My iPhone/iPad > 5etools".
        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            #if os(macOS)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.begin { completionHandler($0 == .OK ? panel.url : nil) }
            #else
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            var dest = docs.appendingPathComponent(suggestedFilename)
            var n = 1
            let base = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
            while FileManager.default.fileExists(atPath: dest.path) {
                dest = docs.appendingPathComponent("\(base) (\(n))").appendingPathExtension(ext); n += 1
            }
            completionHandler(dest)
            #endif
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

        #if os(macOS)
        // <input type="file"> support on macOS (iOS handles it natively).
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.begin { completionHandler($0 == .OK ? panel.urls : nil) }
        }
        #endif

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            present(message: message, confirm: false) { _ in completionHandler() }
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            present(message: message, confirm: true, completion: completionHandler)
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            #if os(macOS)
            let alert = NSAlert()
            alert.messageText = prompt
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.stringValue = defaultText ?? ""
            alert.accessoryView = field
            alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
            completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
            #else
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(alert.textFields?.first?.text) })
            Self.topController()?.present(alert, animated: true)
            #endif
        }

        private func present(message: String, confirm: Bool, completion: @escaping (Bool) -> Void) {
            #if os(macOS)
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            if confirm { alert.addButton(withTitle: "Cancel") }
            completion(alert.runModal() == .alertFirstButtonReturn)
            #else
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            if confirm { alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completion(false) }) }
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completion(true) })
            if let top = Self.topController() { top.present(alert, animated: true) } else { completion(false) }
            #endif
        }

        #if os(iOS)
        static func topController() -> UIViewController? {
            let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
            var top = scene?.keyWindow?.rootViewController
            while let presented = top?.presentedViewController { top = presented }
            return top
        }
        #endif
    }
}
