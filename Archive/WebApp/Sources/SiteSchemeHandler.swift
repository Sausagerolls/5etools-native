import Foundation
import WebKit
import UniformTypeIdentifiers

/// Serves the bundled 5etools site from the app bundle under `fivetools://site/...`.
/// A custom scheme (rather than file://) lets XHR/fetch, localStorage and IndexedDB work normally.
final class SiteSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "fivetools"
    static let host = "site"
    static let homeURL = URL(string: "\(scheme)://\(host)/index.html")!

    static let bundledSite: URL = Bundle.main.resourceURL!.appendingPathComponent("site", isDirectory: true)

    /// Repo paths bundled into the app and kept updated (must match bundle-site.sh's excludes).
    static func isIncluded(_ path: String) -> Bool {
        let first = path.split(separator: "/").first.map(String.init) ?? ""
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        let excludedDirs: Set<String> = ["node", "node_modules", "test", "scss", "spellcheck"]
        let excludedFiles: Set<String> = ["Dockerfile", "eslint.config.mjs", "jest.config.json", "jsconfig.json", "cspell.json"]
        if excludedDirs.contains(first) || excludedFiles.contains(name) { return false }
        if name.hasSuffix(".zip") || name.hasSuffix(".md") || name.hasPrefix("package") && name.hasSuffix(".json") { return false }
        return !path.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL)); return
        }
        var path = url.path.removingPercentEncoding ?? url.path
        if path.isEmpty || path == "/" { path = "/index.html" }

        var relative = String(path.drop(while: { $0 == "/" }))
        // Never serve files from outside the site.
        if relative.split(separator: "/").contains("..") {
            respond(task, url: url, status: 403, data: Data(), mime: "text/plain"); return
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: Self.bundledSite.appendingPathComponent(relative).path, isDirectory: &isDir), isDir.boolValue {
            relative += "/index.html"
        }
        // Images live in a separate, optional download.
        if relative.hasPrefix("img/") {
            guard let local = ImageLibrary.localURL(relative), let data = try? Data(contentsOf: local, options: .mappedIfSafe) else {
                respond(task, url: url, status: 404, data: Data(), mime: "text/plain"); return
            }
            respond(task, url: url, status: 200, data: data, mime: Self.mimeType(for: local)); return
        }
        // Prefer content downloaded by the updater over the copy built into the app.
        let fileURL = ContentUpdater.resolve(relative)

        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
            respond(task, url: url, status: 404, data: Data("Not found".utf8), mime: "text/plain"); return
        }
        respond(task, url: url, status: 200, data: data, mime: Self.mimeType(for: fileURL))
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func respond(_ task: WKURLSchemeTask, url: URL, status: Int, data: Data, mime: String) {
        let headers = [
            "Content-Type": mime,
            "Content-Length": String(data.count),
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-cache",
        ]
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "webmanifest": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        default:
            return UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}
