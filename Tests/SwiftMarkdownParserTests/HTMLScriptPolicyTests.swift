import CryptoKit
import Foundation
import Testing
@testable import SwiftMarkdownParser

/// With `.shellScriptsOnly`, a complete document runs only the scripts its shell writes: the runtimes,
/// the bootstrap and the host's scripts. A script or an event handler in the Markdown's raw HTML does not run.
@Suite("HTML script policy")
struct HTMLScriptPolicyTests {
    static let documentScript = "window.fromDocument = true;"
    static let hostScript = "window.fromHost = true;"
    static let markdown = """
    # Guide

    $$
    E = mc^2
    $$

    ```mermaid
    graph TD
    A --> B
    ```

    <script>\(documentScript)</script>

    <img src="missing.png" onerror="window.fromHandler = true">
    """

    static let options = HTMLRenderOptions(
        sanitizeHTML: false,
        mermaidConfiguration: MermaidConfiguration(assetSource: .bundled),
        katexConfiguration: KaTeXConfiguration(assetSource: .bundled),
        scriptPolicy: .shellScriptsOnly
    )

    static func render(
        _ markdown: String = markdown,
        options: HTMLRenderOptions = options
    ) async throws -> String {
        let document = try SwiftMarkdownParser().parse(markdown)
        return try await HTMLRenderer(options: options)
            .renderDocument(document, assembly: HTMLDocumentAssembly(scripts: [hostScript]))
    }

    @Test("Allows by hash every script the shell writes and none from the Markdown")
    func policy_shellScriptsOnly_hashesShellScriptsOnly() async throws {
        let html = try await Self.render()
        let policy = try #require(Self.policy(in: html))
        let allowed = Set(policy.hashes)
        let scripts = Self.inlineScripts(in: html)

        let fromDocument = scripts.filter { $0.trimmingCharacters(in: .whitespacesAndNewlines) == Self.documentScript }
        let fromShell = scripts.filter { $0.trimmingCharacters(in: .whitespacesAndNewlines) != Self.documentScript }

        #expect(fromDocument.count == 1)
        #expect(fromShell.count >= 5, "prelude, Pele, KaTeX, bootstrap and the host script")
        #expect(Set(fromShell.map(Self.hash)) == allowed)
        #expect(allowed.contains(Self.hash(fromDocument[0])) == false)
    }

    @Test("Writes the policy before the first script, without unsafe sources or a remote origin")
    func policy_shellScriptsOnly_isFirstAndStrict() async throws {
        let html = try await Self.render()
        let policy = try #require(Self.policy(in: html))
        let meta = try #require(html.range(of: "http-equiv=\"Content-Security-Policy\""))
        let firstScript = try #require(html.range(of: "<script"))

        #expect(meta.lowerBound < firstScript.lowerBound)
        #expect(policy.content.contains("object-src 'none'"))
        #expect(policy.content.contains("base-uri 'none'"))
        for forbidden in ["'unsafe-inline'", "'unsafe-eval'", "'unsafe-hashes'", "http", "*", "data:"] {
            #expect(policy.scriptSources.contains(forbidden) == false, "script-src allows \(forbidden)")
        }
    }

    @Test("Leaves documents without a policy by default")
    func policy_default_writesNone() async throws {
        let html = try await Self.render(options: HTMLRenderOptions(sanitizeHTML: false))

        #expect(html.contains("Content-Security-Policy") == false)
    }

    @Test("Refuses a remote runtime, which the policy would not allow", arguments: [
        HTMLRenderOptions(
            mermaidConfiguration: MermaidConfiguration(assetSource: .bundled),
            katexConfiguration: KaTeXConfiguration(assetSource: .cdn(version: "0.16.21")),
            scriptPolicy: .shellScriptsOnly
        ),
        HTMLRenderOptions(
            mermaidConfiguration: MermaidConfiguration(assetSource: .cdn(version: "1.13.0")),
            katexConfiguration: KaTeXConfiguration(assetSource: .bundled),
            scriptPolicy: .shellScriptsOnly
        )
    ])
    func policy_shellScriptsOnly_refusesRemoteRuntimes(options: HTMLRenderOptions) async throws {
        await #expect(throws: HTMLRenderingError.self) {
            try await Self.render("# Plain text", options: options)
        }
    }

    @Test("Refuses a fragment, which has no head to carry the policy")
    func policy_shellScriptsOnly_refusesFragments() async throws {
        let document = try SwiftMarkdownParser().parse("# Plain text")

        await #expect(throws: HTMLRenderingError.self) {
            try await HTMLRenderer(options: Self.options).renderFragment(document)
        }
    }

    // MARK: - Reading the document

    struct Policy {
        let content: String

        var scriptSources: [String] {
            let directive = content.split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix("script-src ") } ?? ""
            return directive.split(separator: " ").dropFirst().map(String.init)
        }

        var hashes: [String] {
            scriptSources.filter { $0.hasPrefix("'sha256-") }.map { String($0.dropFirst(8).dropLast()) }
        }
    }

    static func policy(in html: String) -> Policy? {
        let pattern = #/<meta http-equiv="Content-Security-Policy" content="([^"]*)">/#
        return html.firstMatch(of: pattern).map { Policy(content: String($0.output.1)) }
    }

    static func inlineScripts(in html: String) -> [String] {
        html.matches(of: #/<script>([\s\S]*?)</script>/#).map { String($0.output.1) }
    }

    /// What a browser hashes: the script's text after the HTML parser normalizes its line endings.
    static func hash(_ script: String) -> String {
        let text = script.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }
}
