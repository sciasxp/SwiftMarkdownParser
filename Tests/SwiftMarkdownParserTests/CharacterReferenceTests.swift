import CryptoKit
import Foundation
import Testing
@testable import SwiftMarkdownParser

/// HTML character references (CommonMark 0.30 section 2.5, examples 25 to 41),
/// checked from Markdown Source to the Markdown Document and its HTML.
@Suite struct CharacterReferenceTests {

    private func document(_ markdown: String) throws -> AST.DocumentNode {
        try SwiftMarkdownParser().parse(markdown)
    }

    private func html(_ markdown: String) async throws -> String {
        try await HTMLRenderer().renderFragment(document(markdown))
    }

    private func nodes<Node>(_ type: Node.Type, in markdown: String) throws -> [Node] {
        try document(markdown).depthFirst().compactMap { $0.node as? Node }
    }

    /// The content of every text node, in order; a soft break is a line feed.
    private func text(_ markdown: String) throws -> String {
        try document(markdown).depthFirst().map { visit in
            if visit.node is AST.SoftBreakNode { return "\n" }
            return (visit.node as? AST.TextNode)?.content ?? ""
        }.joined()
    }

    // MARK: - Named and numeric references

    @Test(arguments: [
        ("&nbsp; &amp; &copy; &AElig; &Dcaron;", "\u{A0} & © Æ Ď"),
        ("&frac34; &HilbertSpace; &DifferentialD;", "¾ ℋ ⅆ"),
        ("&ClockwiseContourIntegral; &ngE;", "∲ \u{2267}\u{338}"),
        ("&fjlig; &CounterClockwiseContourIntegral;", "fj ∳"),
        ("&AMP; &lt; &gt; &quot;", "& < > \""),
        ("&#35; &#1234; &#992; &#0;", "# Ӓ Ϡ \u{FFFD}"),
        ("&#X22; &#XD06; &#xcab;", "\" ആ ಫ")
    ])
    func reference_valid_isDecoded(markdown: String, expected: String) throws {
        #expect(try text(markdown) == expected)
    }

    @Test(arguments: [
        ("&#0000065;", "A"),
        ("&#x000041;", "A"),
        ("&#1234567;", "\u{FFFD}"),
        ("&#x0;", "\u{FFFD}"),
        ("&#xD800;", "\u{FFFD}"),
        ("&#xDFFF;", "\u{FFFD}"),
        ("&#x10FFFF;", "\u{10FFFF}"),
        ("&#x110000;", "\u{FFFD}"),
        ("&#128;", "\u{80}")
    ])
    func numericReference_atItsLimits_isDecoded(markdown: String, expected: String) throws {
        #expect(try text(markdown) == expected)
    }

    @Test(arguments: [
        "&nbsp", "&x;", "&#;", "&#x;", "&#87654321;", "&#abcdef0;", "&ThisIsNotDefined;", "&hi?;", "&copy",
        "&MadeUpEntity;", "&Amp;", "&#00000065;", "&#x0000041;", "&#+65;", "&#-65;", "&#x+41;", "&#６５;",
        "&#x４1;", "&CounterClockwiseContourIntegrals;", "&;", "&"
    ])
    func reference_invalid_staysLiteral(markdown: String) throws {
        #expect(try text(markdown) == markdown)
    }

    /// The digest of `name:codepoints` lines, sorted by name, computed from the
    /// names ending in ";" of https://html.spec.whatwg.org/entities.json.
    @Test func namedReferences_decode_asTheHTML5List() throws {
        let names = CharacterReference.names.keys.sorted()
        #expect(names.count == 2_125)
        #expect(CharacterReference.names.values.filter { $0.unicodeScalars.count == 2 }.count == 93)

        var list = ""
        for name in names {
            let decoded = try text("&\(name);")
            let codePoints = decoded.unicodeScalars.map { String($0.value, radix: 16, uppercase: true) }
            list += "\(name):\(codePoints.joined(separator: ","))\n"
        }
        let digest = SHA256.hash(data: Data(list.utf8)).map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
        #expect(digest == "dcefdab20eb90958fe5c9d48d43560f3f187675720c9c7a51ab9701bad23c9e7")
    }

    // MARK: - An invalid "&" is one literal character

    @Test(arguments: [
        ("**R&D**", "<p><strong>R&amp;D</strong></p>\n"),
        ("*a &x* b", "<p><em>a &amp;x</em> b</p>\n"),
        ("`a&b` c", "<p><code>a&amp;b</code> c</p>\n"),
        ("~~a&~~ b", "<p><del>a&amp;</del> b</p>\n"),
        ("[a](/u?x=1&y=2)", "<p><a href=\"/u?x=1&amp;y=2\">a</a></p>\n"),
        ("[R&](/u)", "<p><a href=\"/u\">R&amp;</a></p>\n"),
        ("&&copy;", "<p>&amp;©</p>\n"),
        ("&copy&amp;", "<p>&amp;copy&amp;</p>\n")
    ])
    func ampersand_startingNoReference_keepsWhatFollows(markdown: String, expected: String) async throws {
        #expect(try await html(markdown) == expected)
    }

    // MARK: - Where references are decoded

    @Test(arguments: [
        "a &copy; b",
        "# &copy;",
        "- &copy;",
        "- [x] &copy;",
        "> &copy;",
        "| &copy; |\n|---|\n| b |\n",
        "| a |\n|---|\n| &copy; |\n",
        "*&copy;*",
        "**&copy;**",
        "~~&copy;~~",
        "[&copy;](/u)"
    ])
    func reference_inInlineContext_isDecoded(markdown: String) throws {
        let text = try text(markdown)
        #expect(text.contains("©"))
        #expect(!text.contains("&copy;"))
    }

    @Test(arguments: [
        ("[a](/f&ouml;&ouml;)", "/föö", nil),
        ("[a](http://x.com/?a=1&amp;b=2)", "http://x.com/?a=1&b=2", nil),
        ("[a](/u \"&copy;\")", "/u", "©"),
        ("[foo]\n\n[foo]: /f&ouml;&ouml; \"f&ouml;&ouml;\"\n", "/föö", "föö"),
        ("[a]\n\n[a]: </f&ouml;> '&fjlig;'\n", "/fö", "fj"),
        ("[a]\n\n[a]: /u (&ngE;)\n", "/u", "\u{2267}\u{338}")
    ] as [(String, String, String?)])
    func reference_inLinkDestinationAndTitle_isDecoded(markdown: String, url: String, title: String?) throws {
        let link = try #require(try nodes(AST.LinkNode.self, in: markdown).first)
        #expect(link.url == url)
        #expect(link.title == title)
    }

    @Test(arguments: [
        "![&copy;](/f&ouml;.png \"&copy;\")",
        "![&copy;][a]\n\n[a]: /f&ouml;.png \"&copy;\"\n"
    ])
    func reference_inImage_isDecoded(markdown: String) throws {
        let image = try #require(try nodes(AST.ImageNode.self, in: markdown).first)
        #expect(image.altText == "©")
        #expect(image.url == "/fö.png")
        #expect(image.title == "©")
    }

    @Test(arguments: [
        ("http://x.com/?a=1&amp;b=2", "http://x.com/?a=1&b=2", "http://x.com/?a=1&b=2"),
        ("www.x.com/&ouml;", "https://www.x.com/ö", "www.x.com/ö"),
        ("a&amp;b@x.com", "mailto:a&b@x.com", "a&b@x.com"),
        ("www.x.com/a&commat;b", "https://www.x.com/a@b", "www.x.com/a@b")
    ])
    func reference_inBareAutolink_isDecoded(markdown: String, url: String, text: String) throws {
        let autolink = try #require(try nodes(AST.AutolinkNode.self, in: markdown).first)
        #expect(autolink.url == url)
        #expect(autolink.text == text)
    }

    @Test func reference_inBareAutolinkInsideStrikethrough_isDecoded() throws {
        // The space keeps the closing "~~" out of the autolink
        #expect(try text("~~http://x.com/?a=1&amp;b=2 ~~") == "http://x.com/?a=1&b=2 ")
    }

    @Test(arguments: ["``` f&ouml;&ouml;\nfoo\n```\n", "~~~f&ouml;&ouml; bar\nfoo\n~~~\n"])
    func reference_inInfoString_isDecoded(markdown: String) throws {
        let code = try #require(try nodes(AST.CodeBlockNode.self, in: markdown).first)
        #expect(code.language == "föö")
    }

    // MARK: - Where references stay literal

    @Test(arguments: [
        "`&copy;`",
        "```\n&copy;\n```\n",
        "    &copy;\n",
        "```mermaid\n&copy;\n```\n",
        "$&copy;$",
        "$$\n&copy;\n$$\n",
        "<div>\n&copy;\n</div>\n",
        "a <span title=\"&copy;\">b",
        "~~`&copy;`~~",
        "~~$&copy;$~~",
        "*`&copy;`*"
    ])
    func reference_inCodeMathOrHTML_staysLiteral(markdown: String) throws {
        let contents = try document(markdown).depthFirst().map { visit -> String in
            switch visit.node {
            case let node as AST.TextNode: return node.content
            case let node as AST.CodeSpanNode: return node.content
            case let node as AST.CodeBlockNode: return node.content
            case let node as AST.MermaidDiagramNode: return node.content
            case let node as AST.InlineMathNode: return node.content
            case let node as AST.MathBlockNode: return node.content
            case let node as AST.HTMLBlockNode: return node.content
            default: return ""
            }
        }.joined()
        #expect(contents.contains("&copy;"))
        #expect(!contents.contains("©"))
    }

    @Test func reference_afterCodeSpanInsideStrikethrough_isDecoded() throws {
        #expect(try text("~~`a` &copy; ` &amp;~~") == "`a` © ` &")
    }

    // MARK: - A decoded character is only text

    @Test(arguments: [
        ("&#42;foo&#42;", "<p>*foo*</p>\n"),
        ("&#42; foo", "<p>* foo</p>\n"),
        ("&#35; foo", "<p># foo</p>\n"),
        ("foo&#10;&#10;bar", "<p>foo\n\nbar</p>\n"),
        ("&#9;foo", "<p>\tfoo</p>\n"),
        ("&#96;a&#96;", "<p>`a`</p>\n"),
        ("&#91;a](u)", "<p>[a](u)</p>\n"),
        ("[a](url &quot;tit&quot;)", "<p>[a](url &quot;tit&quot;)</p>\n")
    ])
    func decodedCharacter_hasNoStructuralRole(markdown: String, expected: String) async throws {
        #expect(try await html(markdown) == expected)
    }

    @Test func decodedPipe_doesNotSeparateTableCells() throws {
        let cells = try nodes(AST.GFMTableCellNode.self, in: "| a&#124;b |\n|---|\n")
        #expect(cells.count == 1)
        #expect(try text("| a&#124;b |\n|---|\n") == "a|b")
    }

    // MARK: - Backslash escapes

    @Test(arguments: [("\\&copy;", "&copy;"), ("\\\\&copy;", "\\©"), ("~~\\&copy;~~", "\\&copy;")])
    func escapedAmpersand_startsNoReference(markdown: String, expected: String) throws {
        #expect(try text(markdown) == expected)
    }

    @Test(arguments: [
        ("[a](/u\\&copy;)", "/u\\&copy;", nil),
        ("[a]\n\n[a]: /u\\&copy; \"\\&copy;\"\n", "/u&copy;", "&copy;"),
        ("[a]\n\n[a]: </u\\&copy;>\n", "/u&copy;", nil)
    ] as [(String, String, String?)])
    func escapedAmpersand_inDestination_startsNoReference(markdown: String, url: String, title: String?) throws {
        let link = try #require(try nodes(AST.LinkNode.self, in: markdown).first)
        #expect(link.url == url)
        #expect(link.title == title)
    }

    @Test func escapedAmpersand_inInfoString_startsNoReference() throws {
        let code = try #require(try nodes(AST.CodeBlockNode.self, in: "``` a\\&copy;\n```\n").first)
        #expect(code.language == "a\\&copy;")
    }

    // MARK: - Reference link labels

    @Test(arguments: [
        "[f&ouml;o][f&ouml;o]\n\n[f&ouml;o]: /url\n",
        "[f&ouml;o][]\n\n[f&ouml;o]: /url\n",
        "[f&ouml;o]\n\n[f&ouml;o]: /url\n"
    ])
    func label_withReference_matchesTheSameSourceText(markdown: String) async throws {
        #expect(try await html(markdown) == "<p><a href=\"/url\">föo</a></p>\n")
    }

    @Test(arguments: [
        "[f&ouml;o][f&ouml;o]\n\n[föo]: /url\n",
        "[f&ouml;o][]\n\n[föo]: /url\n",
        "[f&ouml;o]\n\n[föo]: /url\n"
    ])
    func label_withReference_doesNotMatchTheDecodedText(markdown: String) throws {
        #expect(try nodes(AST.LinkNode.self, in: markdown).isEmpty)
    }

    @Test(arguments: ["[*foo*]\n\n[*foo*]: /url\n", "[*foo*][]\n\n[*foo*]: /url\n"])
    func label_withInlineMarkup_matchesTheSameSourceText(markdown: String) async throws {
        #expect(try await html(markdown) == "<p><a href=\"/url\"><em>foo</em></a></p>\n")
    }

    @Test func shortcutImage_withReferenceInLabel_hasDecodedAltText() throws {
        let image = try #require(try nodes(AST.ImageNode.self, in: "![f&ouml;o]\n\n[f&ouml;o]: /url\n").first)
        #expect(image.altText == "föo")
    }

    // MARK: - Safety of the decoded text

    @Test(arguments: [
        "[a](javascript&colon;alert)",
        "[a](&#x6A;avascript:alert)",
        "[a]\n\n[a]: javascript&colon;alert\n",
        "![a](javascript&colon;alert)"
    ])
    func decodedDestination_isStillJudgedByTheDestinationPolicy(markdown: String) async throws {
        let output = try await html(markdown)
        #expect(!output.contains("javascript"))
        #expect(!output.contains("href="))
        #expect(!output.contains("src="))
    }

    @Test(arguments: [
        ("&lt;script&gt;", "<p>&lt;script&gt;</p>\n"),
        ("[a]\n\n[a]: /u \"&quot; x=&quot;\"\n", "<p><a href=\"/u\" title=\"&quot; x=&quot;\">a</a></p>\n"),
        ("![&quot;&gt;](/x.png)", "<p><img alt=\"&quot;>\" src=\"/x.png\" /></p>\n")
    ])
    func decodedText_isEscapedInHTML(markdown: String, expected: String) async throws {
        #expect(try await html(markdown) == expected)
    }

    // MARK: - Source positions and cost

    @Test func reference_textNode_coversItsSourceCharacters() throws {
        let ranges = try nodes(AST.TextNode.self, in: "&copy; &ngE;&x").map { node in
            [node.sourceLocation?.offset, node.sourceLocation?.endOffset]
        }
        #expect(ranges == [[0, 6], [6, 7], [7, 12], [12, 13], [13, 14]])
    }

    @Test(.timeLimit(.minutes(1)))
    func repeatedUnterminatedReferences_parseInBoundedTime() throws {
        let markdown = String(repeating: "&amp ", count: 20_000)
        #expect(try text(markdown) == String(markdown.dropLast()))
    }

    /// Each "&" ends a token, and each token once looked for an email address
    /// up to the end of the run (about 110 s for this one in debug).
    @Test(.timeLimit(.minutes(1)))
    func ampersandsInOneLongWord_parseInLinearTime() throws {
        let markdown = String(repeating: "a&", count: 20_000)
        #expect(try text(markdown) == markdown)
    }

    /// Each unterminated "<" once looked for ">" up to the end of the text. That
    /// scan charges no work, so only time shows it: about 30 s in debug for this
    /// one, under 1 s when linear.
    @Test func unterminatedTagsAfterAmpersands_parseInLinearTime() throws {
        let markdown = String(repeating: "&<a", count: 20_000)
        var content = ""
        let elapsed = try ContinuousClock().measure { content = try text(markdown) }
        #expect(content == markdown)
        #expect(elapsed < .seconds(10))
    }

    /// Each "[" once looked for its "]" up to the end of the line, more work
    /// than the default limit allows.
    @Test func unclosedBracketsAfterAmpersands_parseWithDefaultLimits() throws {
        let markdown = String(repeating: "[&", count: 4_000)
        #expect(try text(markdown) == markdown)
    }

    /// Each "](" once looked for the end of its destination up to the end of
    /// the run, more work than the default limit allows.
    @Test(arguments: ["[](&", "[x](&", "[&](", "![](&", "![x](&"])
    func unclosedDestinationsAfterAmpersands_parseWithDefaultLimits(unit: String) throws {
        let markdown = String(repeating: unit, count: 16_000)
        #expect(try text(markdown) == markdown)
    }

    /// Without "&", a link beside a definition costs what it did before
    /// references were decoded.
    @Test(arguments: [
        ("[a](/b)\n\n[d]: /u", 192),
        ("[" + String(repeating: "a ", count: 100) + "a](/b)\n\n[d]: /u", 3_692),
        ("[d]\n\n[d]: /u", 143),
        ("[d][]\n\n[d]: /u", 169)
    ] as [(String, Int)])
    func linkBesideADefinition_withoutAmpersand_costsNoMoreThanBefore(markdown: String, work: Int) throws {
        _ = try SwiftMarkdownParser(resourceLimits: .init(maximumWork: work)).parse(markdown)
    }
}
