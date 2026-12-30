#if os(macOS) && canImport(WebKit)
import AppKit
import Foundation
import Testing
import WebKit
@testable import SwiftMarkdownParser

/// Loads a document rendered with `.shellScriptsOnly` in WebKit: the runtimes still draw and report,
/// while the Markdown's own script and event handler never run.
@MainActor
@Suite("HTML script policy in WebKit", .serialized)
struct HTMLScriptPolicyWebKitTests {
    @Test("The runtimes draw and report ready, and the Markdown's script and handler do not run")
    func policy_inWebKit_runsOnlyShellScripts() async throws {
        let page = PolicyPage()
        defer { page.close() }

        try await page.load(HTMLScriptPolicyTests.render())
        let status = try await page.waitForStatus()

        #expect(status == "ready")
        #expect(try await page.bool("window.fromHost === true"))
        #expect(try await page.bool("document.querySelector('.pele-diagram svg') !== null"))
        #expect(try await page.bool("document.querySelector('.katex') !== null"))
        #expect(try await page.bool("window.fromDocument === undefined"))
        #expect(try await page.bool("window.fromHandler === undefined"))
    }
}

@MainActor
private final class PolicyPage: NSObject, WKScriptMessageHandler {
    private let webView: WKWebView
    private let window: NSWindow
    private var status: String?

    override init() {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let configuration = WKWebViewConfiguration()
        webView = WKWebView(frame: frame, configuration: configuration)
        window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        window.contentView = webView
        window.orderFrontRegardless()
        configuration.userContentController.add(self, name: "markdownRuntime")
    }

    func close() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "markdownRuntime")
        window.orderOut(nil)
    }

    func load(_ html: String) {
        webView.loadHTMLString(html, baseURL: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        status = (message.body as? [String: Any])?["status"] as? String
    }

    func waitForStatus(timeout: Duration = .seconds(20)) async throws -> String {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let status { return status }
            try await Task.sleep(for: .milliseconds(25))
        }
        return try #require(status, "No markdownRuntime report within \(timeout)")
    }

    func bool(_ expression: String) async throws -> Bool {
        try #require(try await webView.evaluateJavaScript(expression) as? Bool)
    }
}
#endif
