import Testing
@testable import SwiftMarkdownParser

/// Backslashes are literal inside code spans (CommonMark 0.30 section 6.1).
@Suite struct CodeSpanBackslashTests {

    private func document(_ markdown: String) throws -> AST.DocumentNode {
        try SwiftMarkdownParser().parse(markdown)
    }

    private func html(_ markdown: String) async throws -> String {
        try await HTMLRenderer().renderFragment(document(markdown))
    }

    @Test(arguments: [
        // Example 338: the backtick after the backslash closes the span
        ("`foo\\`bar`", "<p><code>foo\\</code>bar`</p>\n"),
        // The run after the backslash counts whole
        ("``a\\``", "<p><code>a\\</code></p>\n"),
        ("`a\\``b`", "<p><code>a\\``b</code></p>\n"),
        // A failed search does not hide a later closer after a backslash
        ("x `` a ` b \\` c", "<p>x `` a <code> b \\</code> c</p>\n")
    ])
    func backtickAfterBackslash_insideCodeSpan_isAnOrdinaryRun(markdown: String, expected: String) async throws {
        #expect(try await html(markdown) == expected)
    }

    /// Example 641, with each kind of line ending.
    @Test(arguments: ["\n", "\r", "\r\n"], ["", "   "])
    func backslashBeforeLineEnding_insideCodeSpan_staysInContent(ending: String, indentation: String) throws {
        let spans = try document("`code\\\(ending)\(indentation)span`").depthFirst()
            .compactMap { ($0.node as? AST.CodeSpanNode)?.content }
        #expect(spans == ["code\\ span"])
    }

    @Test func escapedBackticks_outsideCode_areLiteralText() async throws {
        #expect(try await html("\\`a\\`") == "<p>`a`</p>\n")
    }

    @Test func backslashBeforeLineEnding_afterUnclosedBacktick_isHardBreak() async throws {
        #expect(try await html("`a\\\nb") == "<p>`a<br />\nb</p>\n")
    }

    @Test func codeSpanClosedAfterBackslash_coversOpeningThroughClosingRun() throws {
        let paragraph = try #require(try document("`foo\\`bar`").children.first as? AST.ParagraphNode)
        let span = try #require(paragraph.children.first as? AST.CodeSpanNode)
        let range = try #require(span.sourceLocation)
        #expect(range.offset == 0)
        #expect(range.endOffset == 6)
        #expect(paragraph.children.dropFirst().first?.sourceLocation?.offset == 6)
    }
}
