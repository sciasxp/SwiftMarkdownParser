import Testing
@testable import SwiftMarkdownParser

/// A parse reads each stretch of its source a bounded number of times, however
/// many markers send it back there. Each input is tried with an "&" starting no
/// reference, which is literal text, and with "x" in its place.
@Suite struct RepeatedReadingTests {

    private func document(_ markdown: String) throws -> AST.DocumentNode {
        try SwiftMarkdownParser().parse(markdown)
    }

    /// The content of every text node, in order.
    private func text(_ markdown: String) throws -> String {
        try document(markdown).depthFirst().compactMap { ($0.node as? AST.TextNode)?.content }.joined()
    }

    /// Each delimiter of a run once counted the rest of the run.
    @Test(arguments: ["&", "x"], ["*", "_"])
    func delimiterRun_parsesWithDefaultLimits(prefix: String, delimiter: String) throws {
        let markdown = prefix + String(repeating: delimiter, count: 100_000)
        #expect(try text(markdown) == markdown)
    }

    /// Each delimiter of a run once walked the text after it for its closer,
    /// also when the "]" around it discards what that walk found.
    @Test(arguments: ["&", "x"], [false, true])
    func delimiterRunBeforeLongText_parsesWithDefaultLimits(prefix: String, isInBrackets: Bool) throws {
        let run = String(repeating: "*", count: 4_000)
        let tail = String(repeating: " a", count: 4_000)
        let markdown = isInBrackets ? "\(prefix)[\(run) a]\(tail) *" : prefix + run + tail
        #expect(try text(markdown) == markdown)
    }

    /// A failed link or image left its content to be read again, at every
    /// level: 24 levels were refused. Nested images use more stack per level
    /// than a test thread has, hence the main actor.
    @MainActor
    @Test(arguments: ["&", "x"], [("[", "", "a]("), ("[", "", "a][x]"), ("![", "a", "]")])
    func nestedFailedLinksAndImages_parseWithDefaultLimits(
        prefix: String,
        shape: (opening: String, middle: String, closing: String)
    ) throws {
        let markdown = prefix + String(repeating: shape.opening, count: 40) + shape.middle
            + String(repeating: shape.closing, count: 40)
        #expect(try text(markdown) == markdown)
    }

    /// Only what follows its "]" says that a link fails, and the text before it
    /// was parsed first, at every level.
    @MainActor
    @Test(arguments: ["&", "x"], ["](x", "][x]", "][]"])
    func failedLinksAroundLongText_parseWithDefaultLimits(prefix: String, closing: String) throws {
        let markdown = prefix + String(repeating: "[", count: 40) + String(repeating: "a ", count: 10_000)
            + String(repeating: closing, count: 40)
        #expect(try text(markdown) == markdown)
    }

    /// An inline link reaching past the "]" around it is discarded, and the
    /// next one once read the same destination and title again.
    @Test(
        arguments: ["[[](&]x", "[[](x]x", "[*[](&]x", "[*[](x]x"],
        [")", " \" " + String(repeating: "a ", count: 20_000) + "\")"]
    )
    func linksDiscardedByTheirBrackets_parseWithDefaultLimits(unit: String, ending: String) throws {
        let markdown = String(repeating: unit, count: 20_000) + ending
        #expect(try text(markdown) == markdown)
    }

    /// A code span with no closer read the rest of the text, once for each
    /// length of backtick run.
    @Test(arguments: ["&", "x"])
    func distinctBacktickRuns_parseWithDefaultLimits(prefix: String) throws {
        let openers = (1...200).map { String(repeating: "`", count: $0) + "a" }.joined()
        let markdown = prefix + openers + String(repeating: " a", count: 40_000)
        #expect(try text(markdown) == markdown)
    }

    /// A backtick run after a backslash counts whole in what a failed search
    /// keeps. In text the backslash escapes the run's first backtick.
    @Test(arguments: ["&", "x"])
    func distinctBacktickRunsAfterBackslashes_parseWithDefaultLimits(prefix: String) throws {
        let openers = (1...200).map { "\\" + String(repeating: "`", count: $0) + "a" }.joined()
        let tail = String(repeating: " a", count: 40_000)
        let shown = (1...200).map { String(repeating: "`", count: $0) + "a" }.joined()
        #expect(try text(prefix + openers + tail) == prefix + shown + tail)
    }

    /// Each "-", "*" or "_" once read the rest of its line looking for a
    /// thematic break. That scan charges no work, so only time shows it: about
    /// 18 s in debug for the shortest of these, under 1 s when linear.
    @Test(arguments: ["&", "x"], ["-", "_ ", "** "])
    func thematicBreakCharactersOnOneLine_parseInLinearTime(prefix: String, unit: String) throws {
        let markdown = prefix + String(repeating: unit, count: 32_000) + "a"
        let elapsed = try ContinuousClock().measure { _ = try document(markdown) }
        #expect(elapsed < .seconds(10))
    }

    /// What a discarded attempt had read is the same when the document reaches
    /// it again from outside.
    @Test(arguments: [
        ("[*a](*", "<p>[<em>a](</em></p>\n"),
        ("[`a](`", "<p>[<code>a](</code></p>\n"),
        ("[~~a](~~", "<p>[<del>a](</del></p>\n"),
        ("*[a*](u)", "<p>*<a href=\"u\">a*</a></p>\n"),
        ("[![a](/u)](", "<p>[<img alt=\"a\" src=\"/u\" />](</p>\n"),
        ("![[a](/u)](", "<p>![<a href=\"/u\">a</a>](</p>\n"),
        ("[**a** [b](/c)](", "<p>[<strong>a</strong> <a href=\"/c\">b</a>](</p>\n"),
        ("[[a][d]](\n\n[d]: /u", "<p>[<a href=\"/u\">a</a>](</p>\n"),
        ("[*[](x]y*)", "<p>[*[](x]y*)</p>\n"),
        ("[a *[b](c]d) e*](f", "<p>[a *[b](c]d) e*](f</p>\n"),
        ("[[d][]][]\n\n[d]: /u", "<p>[<a href=\"/u\">d</a>][]</p>\n"),
        ("[a \\[ b][]\n\n[a \\[ b]: /u", "<p><a href=\"/u\">a [ b</a></p>\n")
    ])
    func stretchReadAgain_keepsTheDocument(markdown: String, expected: String) async throws {
        #expect(try await HTMLRenderer().renderFragment(document(markdown)) == expected)
    }
}
