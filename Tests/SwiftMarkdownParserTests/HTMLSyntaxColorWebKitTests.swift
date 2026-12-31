#if os(macOS) && canImport(WebKit)
import AppKit
import Testing
import WebKit
@testable import SwiftMarkdownParser

/// Default syntax colors as WebKit computes them for a rendered document, in light and dark appearance.
@MainActor
@Suite("HTML default syntax colors in WebKit", .serialized)
struct HTMLSyntaxColorWebKitTests {
    private static let swift = "let count = 42 // note\nlet name = \"text\""
    private static let samples: [(identifiers: [String], code: String)] = [
        (["swift"], swift),
        (["kotlin", "kt"], "val count = 42 // note\nval name = \"text\""),
        (["javascript", "js", "jsx"], "const count = 42; // note\nconst name = \"text\";"),
        (["typescript", "ts", "tsx"], "const count: number = 42; // note\nconst name = \"text\";"),
        (["python", "py"], "def run():\n    return 42, \"text\"  # note"),
        (["bash", "sh", "shell", "zsh"], "if true; then\n  echo \"text\" 42 # note\nfi"),
    ]

    private static let light = palette([
        "#D11A42": ["keyword", "modifier", "operator", "interpolation"],
        "#08851C": ["string", "template"],
        "#666666": ["comment"],
        "#004FB0": ["number", "constant", "builtin", "attribute"],
        "#632EA3": ["type", "generic", "function", "method"],
        "#262626": ["variable", "parameter"],
    ])

    private static let dark = palette([
        "#4F96D6": ["keyword", "modifier", "constant", "builtin"],
        "#DBDBDB": ["operator"],
        "#DBDB70": ["interpolation", "function", "method"],
        "#CF8F73": ["string", "template"],
        "#61AB61": ["comment"],
        "#B5D1A6": ["number"],
        "#EBC98C": ["attribute"],
        "#4AC7A3": ["type", "generic"],
        "#99BAD9": ["variable", "parameter"],
    ])

    @Test("Every language and alias gets the palette in light and dark")
    func defaultColors_allLanguagesAndAliases_matchPalette() async throws {
        let markdown = Self.samples
            .flatMap { sample in sample.identifiers.map { "```\($0)\n\(sample.code)\n```" } }
            .joined(separator: "\n\n")
        let page = try await ColorPage(html: Self.render(markdown))
        defer { page.close() }

        for (dark, palette) in [(false, Self.light), (true, Self.dark)] {
            try await page.setDark(dark)
            let spans = try await page.spans(prefix: "language-")

            Self.expect(spans, matches: palette, context: "dark: \(dark)")
            for identifier in Self.samples.flatMap(\.identifiers) {
                let found = Set(spans.filter { $0.language == "language-" + identifier }.map(\.type))
                #expect(found.isSuperset(of: ["keyword", "string", "number", "comment"]), "\(identifier)")
            }
        }
    }

    @Test("Any cssPrefix gets the palette and never breaks out of the style element", arguments: [
        "language-", "tok-", "hljs-", "", "hl tok-", "tok:", "1-", "</style><script>",
        "a\"]{}*{color:red}/*\\", "a\r\nb\rc\n\t-", "é🎨-",
    ])
    func defaultColors_anyPrefix_matchPalette(prefix: String) async throws {
        let html = try await Self.render("```swift\n\(Self.swift)\n```", prefix: prefix)
        let page = try await ColorPage(html: html)
        defer { page.close() }
        // The shell writes scripts of its own, so the count is compared with the default prefix's document.
        let baseline = try await ColorPage(html: Self.render("```swift\n\(Self.swift)\n```"))
        defer { baseline.close() }
        let elements = "String([...document.querySelectorAll('style, script')].map(element => element.tagName))"
        let expectedElements = try await baseline.string(elements)
        // The HTML parser turns every CR and CRLF of an attribute value into LF.
        let domPrefix = prefix.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")

        for (dark, palette) in [(false, Self.light), (true, Self.dark)] {
            try await page.setDark(dark)

            Self.expect(try await page.spans(prefix: domPrefix), matches: palette, context: "dark: \(dark)")
            #expect(try await page.string(elements) == expectedElements)
            #expect(try await page.string("getComputedStyle(document.body).color")
                == Self.rgb(dark ? "#C9D1D9" : "#333333"))
        }
    }

    @Test("A single-class host rule wins over the default color in light and dark", arguments: [
        ("tok-", ".tok-keyword"), ("hl tok-", ".tok-keyword"), ("", ".keyword"),
    ])
    func hostRule_singleClass_winsOverDefault(prefix: String, selector: String) async throws {
        let html = try await Self.render(
            "```swift\n\(Self.swift)\n```",
            prefix: prefix,
            styles: ["\(selector) { color: #010203; }"]
        )
        let page = try await ColorPage(html: html)
        defer { page.close() }

        for dark in [false, true] {
            try await page.setDark(dark)
            let keywords = try await page.spans(prefix: prefix).filter { $0.type == "keyword" }

            #expect(!keywords.isEmpty)
            #expect(keywords.allSatisfy { $0.color == Self.rgb("#010203") }, "dark: \(dark)")
        }
    }

    @Test("A fence named after a token type does not color its code element", arguments: ["type", "comment"])
    func fenceNamedAfterTokenType_codeElement_keepsTextColor(language: String) async throws {
        let page = try await ColorPage(html: Self.render("```\(language)\nplain\n```"))
        defer { page.close() }

        for dark in [false, true] {
            try await page.setDark(dark)

            #expect(try await page.string("document.querySelector('code').className") == "language-" + language)
            #expect(try await page.string("getComputedStyle(document.querySelector('code')).color")
                == Self.rgb(dark ? "#C9D1D9" : "#333333"))
        }
    }

    @Test("Without default styles the tokens keep the block's text color")
    func defaultStylesOff_tokens_haveNoColor() async throws {
        let html = try await Self.render("```swift\n\(Self.swift)\n```", includeDefaultStyles: false)
        let page = try await ColorPage(html: html)
        defer { page.close() }

        for dark in [false, true] {
            try await page.setDark(dark)
            let spans = try await page.spans(prefix: "language-")

            #expect(!spans.isEmpty)
            #expect(spans.allSatisfy { $0.color == $0.codeColor })
        }
    }

    @Test("Disabled or unsupported highlighting leaves escaped text without token color", arguments: [
        ("swift", false), ("cobol", true),
    ])
    func highlightingUnavailable_code_isPlainText(language: String, enabled: Bool) async throws {
        let html = try await Self.render("```\(language)\nlet a = \"<b>\"\n```", enabled: enabled)
        let page = try await ColorPage(html: html)
        defer { page.close() }

        for dark in [false, true] {
            try await page.setDark(dark)

            #expect(try await page.string("String(document.querySelector('code').childElementCount)") == "0")
            #expect(try await page.string("getComputedStyle(document.querySelector('code')).color")
                == Self.rgb(dark ? "#C9D1D9" : "#333333"))
        }
    }

    @Test("A fragment carries no default CSS")
    func fragment_highlighted_hasNoStyleElement() async throws {
        let renderer = HTMLRenderer(options: Self.options())
        let document = try SwiftMarkdownParser().parse("```swift\n\(Self.swift)\n```")

        let fragment = try await renderer.renderFragment(document)

        #expect(fragment.contains("language-keyword"))
        #expect(!fragment.contains("<style"))
    }

    private static func expect(_ spans: [ColorSpan], matches palette: [String: String], context: String) {
        #expect(Set(spans.map(\.type)).isSuperset(of: SyntaxTokenType.allCases.map(\.rawValue)))
        for span in spans {
            #expect(span.color == palette[span.type] ?? span.codeColor, "\(span.type) \(span.language) \(context)")
            #expect(span.fontStyle == "normal", "\(span.type) \(context)")
        }
    }

    private static func options(
        prefix: String = "language-",
        enabled: Bool = true,
        includeDefaultStyles: Bool = true
    ) -> HTMLRenderOptions {
        HTMLRenderOptions(
            includeDefaultStyles: includeDefaultStyles,
            styleConfiguration: HTMLStyleConfiguration(
                syntaxHighlighting: .init(enabled: enabled, cssPrefix: prefix)
            )
        )
    }

    private static func render(
        _ markdown: String,
        prefix: String = "language-",
        enabled: Bool = true,
        includeDefaultStyles: Bool = true,
        styles: [String] = []
    ) async throws -> String {
        let renderer = HTMLRenderer(options: options(
            prefix: prefix,
            enabled: enabled,
            includeDefaultStyles: includeDefaultStyles
        ))
        return try await renderer.renderDocument(
            SwiftMarkdownParser().parse(markdown),
            assembly: HTMLDocumentAssembly(styles: styles)
        )
    }

    private static func palette(_ colors: [String: [String]]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: colors.flatMap { hex, types in types.map { ($0, rgb(hex)) } })
    }

    /// `#RRGGBB` in the form `getComputedStyle` reports.
    private static func rgb(_ hex: String) -> String {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return "rgb(\(value >> 16), \(value >> 8 & 0xFF), \(value & 0xFF))"
    }
}

private struct ColorSpan {
    let type: String
    let color: String
    let codeColor: String
    let language: String
    let fontStyle: String
}

@MainActor
private final class ColorPage {
    private let webView: WKWebView
    private let window: NSWindow

    init(html: String) async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        webView = WKWebView(frame: frame)
        window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFrontRegardless()
        webView.loadHTMLString(html, baseURL: nil)
        try await wait("document.readyState === 'complete' && document.querySelector('.markdown-content') !== null")
    }

    func close() {
        window.orderOut(nil)
    }

    func setDark(_ dark: Bool) async throws {
        webView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        try await wait("matchMedia('(prefers-color-scheme: dark)').matches === \(dark)")
    }

    func string(_ expression: String) async throws -> String {
        try #require(try await webView.evaluateJavaScript(expression) as? String)
    }

    /// Every token span of the code blocks, after adding one probe per token type to the first block.
    func spans(prefix: String) async throws -> [ColorSpan] {
        let script = """
            const code = document.querySelector('pre code');
            code.querySelectorAll('[data-probe]').forEach(probe => probe.remove());
            for (const type of types) {
                const probe = document.createElement('span');
                probe.setAttribute('class', prefix + type);
                probe.dataset.probe = '';
                code.appendChild(probe);
            }
            return [...document.querySelectorAll('pre code span')].map(span => {
                const block = span.closest('code');
                const style = getComputedStyle(span);
                return [span.getAttribute('class').slice(prefix.length), style.color,
                        getComputedStyle(block).color, block.className, style.fontStyle];
            });
            """
        let result = try await webView.callAsyncJavaScript(
            script,
            arguments: ["prefix": prefix, "types": SyntaxTokenType.allCases.map(\.rawValue)],
            contentWorld: .page
        )
        return try #require(result as? [[String]]).map {
            ColorSpan(type: $0[0], color: $0[1], codeColor: $0[2], language: $0[3], fontStyle: $0[4])
        }
    }

    private func wait(_ condition: String, timeout: Duration = .seconds(20)) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if try await webView.evaluateJavaScript(condition) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Timed out waiting for \(condition)")
        throw CancellationError()
    }
}
#endif
