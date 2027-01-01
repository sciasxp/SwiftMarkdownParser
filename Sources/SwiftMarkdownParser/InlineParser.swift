/// Inline parser for converting tokens into inline AST nodes
///
/// This parser handles inline elements like emphasis, strong emphasis,
/// links, images, code spans, and other inline formatting.
import Foundation

/// An inline link or image before its destination and title are joined. One
/// inside the brackets of another link may end past them and be discarded, so
/// joining its tokens right away is quadratic.
private struct PendingLink: ASTNode {
    /// `nil` for a link.
    let altText: String?
    let children: [any ASTNode]
    let destination: Range<Int>
    let title: Range<Int>?
    let sourceLocation: SourceLocation?

    var nodeType: ASTNodeType { altText == nil ? .link : .image }
}

/// What closes a link text. A class, so the recursive frame that parses the
/// text holds only a reference to it.
private final class LinkEnd {
    /// The source offsets between the brackets.
    let label: Range<Int>
    /// The tokens of the destination and title of "(url "title")".
    var destination: Range<Int>?
    var title: Range<Int>?
    /// The definition a full "[ref]" names.
    var reference: LinkReference?
    var isCollapsed = false
    /// The token position after all of it.
    var position = 0

    init(label: Range<Int>) {
        self.label = label
    }
}

// MARK: - Inline Parser

/// Parser for inline markdown elements
final class InlineParser {

    private let sourceText: MarkdownSourceText
    private let tokenStream: TokenStream
    private let budget: ParsingBudget
    private let linkReferences: [String: LinkReference]
    private let maximumNestingDepth: Int
    private let hasAmpersand: Bool
    private var nestingDepth = 0

    // No stretch is read again from each marker that leads to it. The tables
    // below, by token position, keep what a first read found.

    /// Where the "]" closing each scanned "[" is; `nil` when its line has none.
    /// One scan answers for every "[" it passes.
    private var closingBrackets: [Int: Int?] = [:]
    /// The scanned "[" with another one before its "]".
    private var bracketsHoldingAnother: Set<Int> = []
    /// The construct parsed from each position. Without it a failed link or
    /// image makes its content be parsed again at every level around it, which
    /// is exponential. A parse deeper than `depth` does not reuse it, so the
    /// nesting limit holds.
    private var constructs: [Int: (node: any ASTNode, end: Int, depth: Int)] = [:]
    /// The emphasis content found from a position, keyed by `position * 2`
    /// (plus one for "_"): up to the delimiter at `closer`, or none without one.
    private var emphasisContents: [Int: (content: [any ASTNode], closer: Int?, depth: Int)] = [:]
    /// Where the run through each scanned "*" or "_" ends.
    private var delimiterRunEnds: [Int: Int] = [:]
    /// Where the inline destination through each scanned position stops.
    private var destinationEnds: [Int: Int] = [:]
    /// What follows a destination, by where it stops: the title's tokens and
    /// the position after ")", `nil` when no ")" closes the link.
    private var linkTails: [Int: (title: Range<Int>?, end: Int?)] = [:]
    /// The last backtick run of each length from `start` on, known once a code
    /// span from there found no closer.
    private var backtickRuns: (start: Int, last: [Int: Int])?
    /// Whether the result holds a `PendingLink` to resolve.
    private var hasPendingLinks = false

    /// Parses the inline content of one fragment of Markdown Source. The
    /// fragment gets its own line table and tokens, anchored at its start.
    static func parse(
        _ source: InlineSource,
        budget: ParsingBudget,
        linkReferences: [String: LinkReference],
        maximumNestingDepth: Int
    ) throws -> [any ASTNode] {
        let sourceText = MarkdownSourceText(source.text, startingAt: source.start, budget: budget)
        let tokenizer = MarkdownTokenizer(sourceText, budget: budget)
        let parser = InlineParser(
            sourceText: sourceText,
            tokenStream: TokenStream(tokenizer.tokenize(), budget: budget),
            budget: budget,
            linkReferences: linkReferences,
            maximumNestingDepth: maximumNestingDepth,
            hasAmpersand: source.text.contains("&")
        )
        return try parser.parseAll()
    }

    private init(
        sourceText: MarkdownSourceText,
        tokenStream: TokenStream,
        budget: ParsingBudget,
        linkReferences: [String: LinkReference],
        maximumNestingDepth: Int,
        hasAmpersand: Bool
    ) {
        self.sourceText = sourceText
        self.tokenStream = tokenStream
        self.budget = budget
        self.linkReferences = linkReferences
        self.maximumNestingDepth = maximumNestingDepth
        self.hasAmpersand = hasAmpersand
    }

    private func parseAll() throws -> [any ASTNode] {
        var nodes: [any ASTNode] = []

        // Protection mechanisms
        var lastTokenPosition = -1
        var stuckPositionCount = 0
        let maxStuckPositions = 50 // Prevent infinite loops from position not advancing (increased threshold)

        while !tokenStream.isAtEnd {
            // Position-based protection (detect if parser is stuck)
            let currentPosition = tokenStream.currentPosition
            if currentPosition == lastTokenPosition {
                stuckPositionCount += 1
                if stuckPositionCount >= maxStuckPositions {
                    throw MarkdownParsingError.internalInvariant(
                        message: "Inline content parser made no progress at token \(currentPosition).",
                        location: tokenStream.current.location
                    )
                }
            } else {
                stuckPositionCount = 0
                lastTokenPosition = currentPosition
            }

            let parsedNodes = try parseInline()
            nodes.append(contentsOf: parsedNodes)
        }
        return hasPendingLinks ? nodes.map(resolved) : nodes
    }

    /// Parse a single inline element
    private func parseInline() throws -> [any ASTNode] {
        nestingDepth += 1
        defer { nestingDepth -= 1 }
        guard nestingDepth <= maximumNestingDepth else {
            throw MarkdownParsingError.resourceLimitExceeded(
                resource: .nestingDepth,
                limit: maximumNestingDepth,
                actual: nestingDepth
            )
        }

        let token = tokenStream.current
        let position = tokenStream.currentPosition
        if let known = constructs[position], nestingDepth <= known.depth {
            tokenStream.setPosition(known.end)
            return [known.node]
        }
        switch token.type {
        case .newline:
            return [parseLineBreak(isHard: false, startingAt: token.location)]
        case .whitespace where tokenStream.peek().type == .newline:
            // Spaces before a line ending are not content; two or more make
            // the break hard
            tokenStream.advance()
            let isHard = token.content.filter { $0 == " " }.count >= 2
            return [parseLineBreak(isHard: isHard, startingAt: token.location)]
        case .text, .whitespace:
            return [parseText()]
        case .asterisk:
            // Handle emphasis and strong emphasis with *
            return remember(try parseEmphasisOrStrong(delimiter: "*"), from: position)
        case .underscore:
            // Handle emphasis and strong emphasis with _
            return remember(try parseEmphasisOrStrong(delimiter: "_"), from: position)
        case .backtick:
            // Handle code spans
            return remember(try parseCodeSpan(), from: position)
        case .leftBracket:
            // Handle links
            return remember(try parseLinkOrImage(), from: position)
        case .exclamation:
            // Handle images
            return remember(try parseImage(), from: position)
        case .tilde:
            // Handle strikethrough
            return remember(try parseStrikethrough(), from: position)
        case .htmlTag:
            // Handle HTML tags - treat as text content when inside code spans or other contexts
            return [parseText()]
        case .autolink:
            // Handle autolinks
            if let autolink = parseAutolink() {
                return [autolink]
            } else {
                return [parseText()]
            }
        case .dollarSign:
            // Handle inline math
            return remember(try parseInlineMath(), from: position)
        case .backslash:
            // A backslash before a line ending is a hard break
            if token.content.count == 2, token.content.last.map(MarkdownSourceText.isLineEnding) == true {
                return [parseLineBreak(isHard: true, startingAt: token.location)]
            }
            // Handle escaped characters
            if let escaped = parseEscapedCharacter() {
                return [escaped]
            } else {
                return [parseText()]
            }
        default:
            // For other tokens, treat as text
            return [parseText()]
        }
    }

    /// Keeps the construct parsed from `position` for the next time it is
    /// reached. A `nil` one is none: its first token is text.
    private func remember(_ node: (any ASTNode)?, from position: Int) -> [any ASTNode] {
        let node = node ?? parseText()
        constructs[position] = (node, tokenStream.currentPosition, nestingDepth)
        return [node]
    }

    // MARK: - Text and Whitespace

    private func parseText() -> AST.TextNode {
        let token = tokenStream.consume()
        return AST.TextNode(content: text(of: token), sourceLocation: token.location)
    }

    /// The text `token` shows. References are decoded here, on consumption, so
    /// that code and math, which read `content`, keep the source.
    private func text(of token: Token) -> String {
        token.type == .entity || token.type == .autolink ? CharacterReference.decode(token.content) : token.content
    }

    /// Consumes the token ending a line (a line ending, or a backslash
    /// followed by one) and the indentation of the next line, which is not
    /// paragraph content.
    private func parseLineBreak(isHard: Bool, startingAt start: SourceLocation) -> any ASTNode {
        tokenStream.advance()
        let range = tokenStream.range(startingAt: start)
        skipLineIndentation()
        if isHard {
            return AST.LineBreakNode(isHard: true, sourceLocation: range)
        }
        return AST.SoftBreakNode(sourceLocation: range)
    }

    private func skipLineIndentation() {
        while tokenStream.check(.whitespace) || tokenStream.check(.indentedCodeBlock) {
            tokenStream.advance()
        }
    }

    // MARK: - Emphasis and Strong Emphasis

    private func parseEmphasisOrStrong(delimiter: String) throws -> (any ASTNode)? {
        let startLocation = tokenStream.current.location
        let delimiterChar = Character(delimiter)

        // Count consecutive delimiters
        let startPosition = tokenStream.currentPosition
        let delimiterCount = skipDelimiterRun(delimiterChar)

        // Need at least 1 delimiter
        guard delimiterCount > 0 else {
            tokenStream.setPosition(startPosition)
            return parseText()
        }

        // Look for closing delimiters
        if let content = try emphasisContent(closedBy: delimiterChar) {
            // Count closing delimiters
            let closingCount = skipDelimiterRun(delimiterChar)

            // Handle triple asterisks for bold+italic (***text***)
            if delimiterCount >= 3 && closingCount >= 3 {
                // Put back extra delimiters
                let extraDelimiters = closingCount - 3
                if extraDelimiters > 0 {
                    tokenStream.setPosition(tokenStream.currentPosition - 1)
                }

                // Create nested strong and emphasis nodes
                let emphasisNode = AST.EmphasisNode(
                    children: content,
                    sourceLocation: tokenStream.range(startingAt: startLocation)
                )

                return AST.StrongEmphasisNode(
                    children: [emphasisNode],
                    sourceLocation: tokenStream.range(startingAt: startLocation)
                )
            }

            // Strong emphasis (2 delimiters)
            if delimiterCount >= 2 && closingCount >= 2 {
                // Put back extra delimiters
                let extraDelimiters = closingCount - 2
                if extraDelimiters > 0 {
                    tokenStream.setPosition(tokenStream.currentPosition - 1)
                }

                return AST.StrongEmphasisNode(
                    children: content,
                    sourceLocation: tokenStream.range(startingAt: startLocation)
                )
            }

            // Emphasis (1 delimiter)
            if closingCount >= 1 {
                // Put back extra delimiters
                let extraDelimiters = closingCount - 1
                if extraDelimiters > 0 {
                    tokenStream.setPosition(tokenStream.currentPosition - 1)
                }

                return AST.EmphasisNode(
                    children: content,
                    sourceLocation: tokenStream.range(startingAt: startLocation)
                )
            }
        }

        // No closing delimiters found, treat as regular text
        tokenStream.setPosition(startPosition)
        return parseText()
    }

    /// Moves past the run of `delimiter` starting here and returns its length.
    /// Counting it again from each of its delimiters is quadratic.
    private func skipDelimiterRun(_ delimiter: Character) -> Int {
        let start = tokenStream.currentPosition
        if let end = delimiterRunEnds[start] {
            tokenStream.setPosition(end)
            return end - start
        }
        var count = 0
        while !tokenStream.isAtEnd &&
              (tokenStream.current.type == .asterisk || tokenStream.current.type == .underscore) &&
              tokenStream.current.content.first == delimiter {
            count += tokenStream.current.content.count
            tokenStream.advance()
        }
        for position in start..<tokenStream.currentPosition {
            delimiterRunEnds[position] = tokenStream.currentPosition
        }
        return count
    }

    /// The content from here to the delimiter closing it, leaving the stream on
    /// that delimiter; `nil` when the line has none. A position is walked once:
    /// every delimiter of a run starts at the same one, and a walk that found
    /// no closer answers for each position it passed.
    private func emphasisContent(closedBy delimiter: Character) throws -> [any ASTNode]? {
        let side = delimiter == "_" ? 1 : 0
        let start = tokenStream.currentPosition * 2 + side
        if let known = emphasisContents[start], nestingDepth <= known.depth {
            guard let closer = known.closer else { return nil }
            tokenStream.setPosition(closer)
            return known.content
        }

        var content: [any ASTNode] = []
        var passed: [Int] = []

        while !tokenStream.isAtEnd {
            // Stop at newlines - emphasis shouldn't span line boundaries
            if tokenStream.current.type == .newline ||
                (tokenStream.current.type == .whitespace && tokenStream.peek().type == .newline) {
                break
            }

            // Check for closing delimiters
            if (tokenStream.current.type == .asterisk || tokenStream.current.type == .underscore) &&
               tokenStream.current.content.first == delimiter {
                emphasisContents[start] = (content, tokenStream.currentPosition, nestingDepth)
                return content
            }

            let key = tokenStream.currentPosition * 2 + side
            if let known = emphasisContents[key], known.closer == nil, nestingDepth <= known.depth { break }
            passed.append(key)

            // Parse content
            let inlineNodes = try parseInline()
            for inline in inlineNodes {
                if let fragment = inline as? AST.FragmentNode {
                    content.append(contentsOf: fragment.children)
                } else {
                    content.append(inline)
                }
            }
        }

        for key in [start] + passed {
            emphasisContents[key] = ([], nil, nestingDepth)
        }
        return nil
    }

    // MARK: - Code Spans

    private func parseCodeSpan() throws -> AST.CodeSpanNode? {
        let startLocation = tokenStream.current.location
        let startPosition = tokenStream.currentPosition
        let openingToken = tokenStream.consume()
        let backtickCount = openingToken.content.count

        // A scan that reached the end saw every run after its opening one
        if let runs = backtickRuns, startPosition >= runs.start,
           runs.last[backtickCount, default: 0] <= startPosition {
            tokenStream.setPosition(startPosition)
            return nil
        }

        var content = ""
        var foundClosing = false
        var lastRuns: [Int: Int] = [:]

        while !tokenStream.isAtEnd {
            let token = tokenStream.current

            // A backslash is literal here: a backtick or a line ending in its
            // token counts as one outside it
            let escaped = token.type == .backslash ? token.content.dropFirst().first : nil

            if token.type == .backtick || escaped == "`" {
                let runStart = tokenStream.currentPosition
                tokenStream.advance()
                var run = token.content
                if escaped != nil {
                    content += "\\"
                    run = "`"
                    if tokenStream.check(.backtick) {
                        run += tokenStream.consume().content
                    }
                }
                if run.count == backtickCount {
                    foundClosing = true
                    break
                }
                lastRuns[run.count] = runStart
                content += run
                continue
            }

            // A line ending is a space; the next line's indentation is not content
            if token.type == .newline || escaped.map(MarkdownSourceText.isLineEnding) == true {
                content += escaped == nil ? " " : "\\ "
                tokenStream.advance()
                skipLineIndentation()
                continue
            }

            // Accept any token type inside code spans - they should all be treated as literal content
            content += token.content
            tokenStream.advance()
        }

        guard foundClosing else {
            // No closing backticks, backtrack and treat as regular text
            backtickRuns = (startPosition, lastRuns)
            tokenStream.setPosition(startPosition)
            return nil
        }

        // Trim one space from each end if present
        if content.hasPrefix(" ") && content.hasSuffix(" ") && content.count > 2 {
            content = String(content.dropFirst().dropLast())
        }

        return AST.CodeSpanNode(
            content: content,
            sourceLocation: tokenStream.range(startingAt: startLocation)
        )
    }

    // MARK: - Inline Math

    private func parseInlineMath() throws -> AST.InlineMathNode? {
        let startPosition = tokenStream.currentPosition
        let startLocation = tokenStream.current.location

        // Must be a single $, not $$
        guard tokenStream.current.content == "$" else {
            return nil
        }

        // Consume opening $
        tokenStream.advance()

        // Reject if next token is whitespace (space after opening $ = not math)
        if tokenStream.current.type == .whitespace {
            tokenStream.setPosition(startPosition)
            return nil
        }

        var content = ""
        var foundClosing = false

        while !tokenStream.isAtEnd {
            let token = tokenStream.current

            // Inline math cannot span lines
            if token.type == .newline {
                break
            }

            // Check for closing $
            if token.type == .dollarSign && token.content == "$" {
                tokenStream.advance()
                foundClosing = true
                break
            }

            content += token.content
            tokenStream.advance()
        }

        guard foundClosing else {
            tokenStream.setPosition(startPosition)
            return nil
        }

        // Reject if content is empty
        guard !content.isEmpty else {
            tokenStream.setPosition(startPosition)
            return nil
        }

        // Reject if content ends with space
        if content.hasSuffix(" ") {
            tokenStream.setPosition(startPosition)
            return nil
        }

        return AST.InlineMathNode(
            content: content,
            sourceLocation: tokenStream.range(startingAt: startLocation)
        )
    }

    // MARK: - Links and Images

    private func parseLinkOrImage(startingAt explicitStart: SourceLocation? = nil) throws -> (any ASTNode)? {
        let startLocation = explicitStart ?? tokenStream.current.location
        let linkStartPosition = tokenStream.currentPosition

        // Check if this is an image (preceded by !)
        let isImage = tokenStream.currentPosition > 0 &&
                     tokenStream.peek(-1).type == .exclamation

        guard tokenStream.match(.leftBracket) else { return parseText() }

        let afterBracketPosition = tokenStream.currentPosition
        let labelStart = tokenStream.currentLocation.offset

        // If no matching ] found, or what follows it makes no link, restore
        // and treat [ as text
        guard let rbPos = closingBracket(of: linkStartPosition),
              let linkEnd = parseLinkEnd(opened: linkStartPosition, closed: rbPos, labelStart: labelStart) else {
            tokenStream.setPosition(linkStartPosition)
            return parseText()
        }

        // Restore to after [ and parse link text with bounded loop
        tokenStream.setPosition(afterBracketPosition)

        var linkText: [any ASTNode] = []

        while !tokenStream.isAtEnd && tokenStream.currentPosition < rbPos {
            let posBeforeInline = tokenStream.currentPosition
            let inlineNodes = try parseInline()

            // If parseInline() consumed past the ] boundary, backtrack and consume as text
            if tokenStream.currentPosition > rbPos {
                tokenStream.setPosition(posBeforeInline)
                linkText.append(parseText())
                continue
            }

            for inline in inlineNodes {
                if let fragment = inline as? AST.FragmentNode {
                    linkText.append(contentsOf: fragment.children)
                } else {
                    linkText.append(inline)
                }
            }
        }

        tokenStream.seek(to: linkEnd.position)
        if let node = linkNode(linkText, endingWith: linkEnd, isImage: isImage, startLocation: startLocation) {
            return node
        }
        tokenStream.setPosition(linkStartPosition)
        return parseText()
    }

    /// The link or image that `linkText` and `end` make, or the text that
    /// brackets naming no definition keep; `nil` when "[text][]" names none.
    private func linkNode(
        _ linkText: [any ASTNode],
        endingWith end: LinkEnd,
        isImage: Bool,
        startLocation: SourceLocation
    ) -> (any ASTNode)? {
        let range = tokenStream.range(startingAt: startLocation)
        /// The text of the link text: an image's alternative, or what brackets
        /// making no link keep.
        func plainText() -> String {
            linkText.compactMap { ($0 as? AST.TextNode)?.content }.joined()
        }

        if let destination = end.destination {
            hasPendingLinks = true
            return PendingLink(
                altText: isImage ? plainText() : nil,
                children: linkText,
                destination: destination,
                title: end.title,
                sourceLocation: range
            )
        }

        // "[ref]" and "[ref][]" match on the source text between the brackets,
        // not on the decoded text. It is sliced from the source: reading the
        // label's tokens again would charge it twice. Without definitions there
        // is nothing to match
        var reference = end.reference
        if reference == nil && !linkReferences.isEmpty {
            let origin = sourceText.location(at: 0).offset
            let sourceLabel = sourceText.string(in: (end.label.lowerBound - origin)..<(end.label.upperBound - origin))
            reference = linkReferences[LinkReferenceDefinitionParser.normalizeLabel(sourceLabel)]
        }

        guard let reference else {
            // Not a valid link, treat as text - reconstruct the original bracket content
            return end.isCollapsed ? nil : AST.TextNode(content: "[\(plainText())]", sourceLocation: range)
        }
        if isImage {
            return AST.ImageNode(
                url: reference.url,
                altText: plainText(),
                title: reference.title,
                sourceLocation: range
            )
        }
        return AST.LinkNode(
            url: reference.url,
            title: reference.title,
            children: linkText,
            sourceLocation: range
        )
    }

    /// The position of the "]" closing the "[" at `opening`, just consumed, or
    /// `nil` when its line has none.
    private func closingBracket(of opening: Int) -> Int? {
        if let known = closingBrackets[opening] { return known }
        var open = [opening]
        while !tokenStream.isAtEnd {
            let token = tokenStream.current
            if token.type == .newline || token.type == .eof {
                break
            }
            if token.type == .leftBracket {
                bracketsHoldingAnother.insert(open[open.count - 1])
                open.append(tokenStream.currentPosition)
            } else if token.type == .rightBracket {
                closingBrackets[open.removeLast()] = tokenStream.currentPosition
                if open.isEmpty { return tokenStream.currentPosition }
            }
            tokenStream.advance()
        }
        for unclosed in open {
            closingBrackets.updateValue(nil, forKey: unclosed)
        }
        return nil
    }

    private func parseImage() throws -> (any ASTNode)? {
        let startPosition = tokenStream.currentPosition
        let startLocation = tokenStream.current.location
        // A `!` that does not open an image stays literal text
        guard tokenStream.check(.exclamation), tokenStream.peek().type == .leftBracket else { return parseText() }
        tokenStream.advance()
        guard let image = try parseLinkOrImage(startingAt: startLocation),
              image is AST.ImageNode || (image as? PendingLink)?.altText != nil else {
            tokenStream.setPosition(startPosition)
            return parseText()
        }
        return image
    }

    /// Reads the "]" at `closing` and what follows it, before the link text: an
    /// inline link "(…)" or a reference "[ref]" that fails is known here, and
    /// then no link text is parsed for it, which every "[" around it would
    /// parse again. `nil` for one that fails.
    private func parseLinkEnd(opened opening: Int, closed closing: Int, labelStart: Int) -> LinkEnd? {
        tokenStream.seek(to: closing)
        let end = LinkEnd(label: labelStart..<tokenStream.currentLocation.offset)
        tokenStream.advance() // the "]"

        if tokenStream.match(.leftParen) {
            // Inline link: [text](url "title")
            while tokenStream.check(.whitespace) {
                tokenStream.advance()
            }
            end.destination = skipDestination()
            let tail = parseLinkTail()
            guard tail.end != nil else { return nil }
            end.title = tail.title
        } else if tokenStream.check(.leftBracket) {
            // Reference link: [text][ref] or [text][]
            guard let label = parseReferenceLabel() else { return nil }
            end.isCollapsed = label.isEmpty
            end.reference = linkReferences[LinkReferenceDefinitionParser.normalizeLabel(label)]
            // "[]" takes the text as its label, which no definition spells
            // with a "[" in it
            let namesItsText = label.isEmpty && !bracketsHoldingAnother.contains(opening)
            guard namesItsText || end.reference != nil else { return nil }
        }
        end.position = tokenStream.currentPosition
        return end
    }

    /// Moves past the destination starting here and returns its tokens.
    /// Destinations sharing a tail read it once.
    private func skipDestination() -> Range<Int> {
        let start = tokenStream.currentPosition
        while destinationEnds[tokenStream.currentPosition] == nil &&
              !tokenStream.isAtEnd &&
              !tokenStream.check(.rightParen) &&
              !tokenStream.check(.whitespace) &&
              tokenStream.current.content != "\"" {
            tokenStream.advance()
        }
        let scanned = tokenStream.currentPosition
        let end = destinationEnds[scanned] ?? scanned
        for position in start..<scanned {
            destinationEnds[position] = end
        }
        if end != scanned {
            tokenStream.setPosition(end)
        }
        return start..<end
    }

    /// Reads what follows a destination: an optional title and ")". Returns the
    /// title's tokens and the position after ")", `nil` without one.
    private func parseLinkTail() -> (title: Range<Int>?, end: Int?) {
        let start = tokenStream.currentPosition
        if let known = linkTails[start] {
            if let end = known.end {
                tokenStream.setPosition(end)
            }
            return known
        }

        // Skip whitespace
        while tokenStream.check(.whitespace) {
            tokenStream.advance()
        }

        // Parse optional title
        var title: Range<Int>?
        if tokenStream.current.content == "\"" {
            tokenStream.advance() // consume opening quote
            let titleStart = tokenStream.currentPosition

            while !tokenStream.isAtEnd && tokenStream.current.content != "\"" {
                tokenStream.advance()
            }

            if tokenStream.current.content == "\"" {
                title = titleStart..<tokenStream.currentPosition
                tokenStream.advance() // consume closing quote
            }
        }

        // Skip whitespace
        while tokenStream.check(.whitespace) {
            tokenStream.advance()
        }

        let tail = (title: title, end: tokenStream.match(.rightParen) ? tokenStream.currentPosition : nil)
        linkTails[start] = tail
        return tail
    }

    /// `node` with each `PendingLink` in it made a link or an image.
    private func resolved(_ node: any ASTNode) -> any ASTNode {
        switch node {
        case let pending as PendingLink:
            let url = CharacterReference.decode(tokenStream.content(in: pending.destination))
            let title = pending.title.map { CharacterReference.decode(tokenStream.content(in: $0)) }
            if let altText = pending.altText {
                return AST.ImageNode(url: url, altText: altText, title: title, sourceLocation: pending.sourceLocation)
            }
            let children = pending.children.map(resolved)
            return AST.LinkNode(url: url, title: title, children: children, sourceLocation: pending.sourceLocation)
        case let link as AST.LinkNode:
            let children = link.children.map(resolved)
            let location = link.sourceLocation
            return AST.LinkNode(url: link.url, title: link.title, children: children, sourceLocation: location)
        case let emphasis as AST.EmphasisNode:
            let children = emphasis.children.map(resolved)
            return AST.EmphasisNode(children: children, sourceLocation: emphasis.sourceLocation)
        case let strong as AST.StrongEmphasisNode:
            let children = strong.children.map(resolved)
            return AST.StrongEmphasisNode(children: children, sourceLocation: strong.sourceLocation)
        default:
            return node
        }
    }

    /// Reads the "[ref]" or "[]" after a link text; `nil` when no "]" closes it.
    private func parseReferenceLabel() -> String? {
        guard tokenStream.match(.leftBracket) else { return nil }

        var label = ""
        while !tokenStream.isAtEnd && !tokenStream.check(.rightBracket) {
            label += tokenStream.consume().content
        }

        return tokenStream.match(.rightBracket) ? label : nil
    }

    // MARK: - Other Inline Elements

    private func parseEscapedCharacter() -> (any ASTNode)? {
        let token = tokenStream.consume()

        // Remove the backslash and return the escaped character
        // A backslash with nothing after it is literal
        let escapedContent = token.content.count > 1 ? String(token.content.dropFirst()) : "\\"
        return AST.TextNode(content: escapedContent, sourceLocation: token.location)
    }

    private func parseAutolink() -> AST.AutolinkNode? {
        let token = tokenStream.consume()
        // The source decides the kind of link; a decoded "@" does not
        let source = token.content.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        let displayText = CharacterReference.decode(source)
        let url: String
        if source.contains("@") && !source.contains("://") {
            url = "mailto:" + displayText
        } else if source.hasPrefix("www.") {
            url = "https://" + displayText
        } else {
            url = displayText
        }

        return AST.AutolinkNode(url: url, text: displayText, sourceLocation: token.location)
    }

    private func parseStrikethrough() throws -> (any ASTNode)? {
        let startPosition = tokenStream.currentPosition
        let startLocation = tokenStream.current.location

        // Check if we have opening ~~
        guard tokenStream.check(.tilde) else { return nil }
        let openingTilde = tokenStream.current
        guard openingTilde.content == "~~" else {
            // Single tilde, not strikethrough
            return nil
        }

        // Consume the opening ~~
        tokenStream.advance()

        var content: [any ASTNode] = []
        var foundClosing = false
        // Code spans and math are plain tokens in here, but stay literal
        var literalEnd = 0

        // Look for closing ~~
        while !tokenStream.isAtEnd {
            if tokenStream.check(.tilde) {
                let closingTilde = tokenStream.current
                if closingTilde.content == "~~" {
                    // Found closing ~~
                    tokenStream.advance()
                    foundClosing = true
                    break
                }
            }

            // Add content inside strikethrough
            if hasAmpersand && tokenStream.currentPosition >= literalEnd {
                literalEnd = try endOfLiteralSpan()
            }
            let isLiteral = tokenStream.currentPosition < literalEnd
            let token = tokenStream.consume()
            content.append(AST.TextNode(
                content: isLiteral ? token.content : text(of: token),
                sourceLocation: token.location
            ))
        }

        if foundClosing {
            return AST.StrikethroughNode(
                content: content,
                sourceLocation: tokenStream.range(startingAt: startLocation)
            )
        } else {
            // No closing delimiter found, backtrack and treat as text
            tokenStream.setPosition(startPosition)
            return nil
        }
    }

    /// The position after the code span or inline math that starts at the
    /// current token, without consuming it; 0 when none starts there.
    private func endOfLiteralSpan() throws -> Int {
        let start = tokenStream.currentPosition
        defer { tokenStream.setPosition(start) }
        if tokenStream.check(.backtick), try parseCodeSpan() != nil { return tokenStream.currentPosition }
        if tokenStream.check(.dollarSign), try parseInlineMath() != nil { return tokenStream.currentPosition }
        return 0
    }
}
