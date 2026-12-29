/// Tokenizer for breaking markdown text into structured tokens
/// 
/// This tokenizer performs lexical analysis on markdown text, converting
/// it into a stream of tokens that can be consumed by the parser.
import Foundation

// MARK: - Token Types

/// Represents a single token in the markdown text
struct Token: Sendable, Equatable {
    /// The type of the token
    let type: TokenType
    
    /// The raw content of the token
    let content: String
    
    /// Source location of the token
    let location: SourceLocation
    
    /// Length of the token in characters
    let length: Int
    
    init(type: TokenType, content: String, location: SourceLocation) {
        self.type = type
        self.content = content
        self.location = location.extending(over: content)
        self.length = content.count
    }
}

/// Types of tokens that can be found in markdown
enum TokenType: String, CaseIterable, Sendable, Equatable {
    // Text content
    case text
    case whitespace
    case newline
    
    // Headers
    case atxHeaderStart        // # ## ### etc.
    case setextHeaderUnderline // === or ---
    
    // Emphasis and strong
    case asterisk              // *
    case underscore            // _
    
    // Links and images
    case leftBracket          // [
    case rightBracket         // ]
    case leftParen            // (
    case rightParen           // )
    case exclamation          // !
    
    // Code
    case backtick             // `
    case tildeCodeFence       // ~
    case indentedCodeBlock    // 4+ spaces at line start
    
    // Lists
    case listMarker           // - + * or 1. 2) etc.
    
    // Block quotes
    case blockQuoteMarker     // >
    
    // Thematic breaks
    case thematicBreak        // --- *** ___
    
    // HTML
    case htmlTag              // <tag> </tag>
    case htmlComment          // <!-- -->
    
    // Tables (GFM)
    case pipe                 // |
    case tableAlignment       // :---: :--- ---:
    
    // Strikethrough (GFM)
    case tilde                // ~
    
    // Task lists (GFM)
    case taskListMarker       // [x] [ ]
    
    // URLs and emails (GFM)
    case autolink             // http://... or email@...
    
    // Escapes
    case backslash            // \
    case entity               // &amp; &#39; etc.
    
    // Line endings
    case hardBreak            // two spaces + newline
    case softBreak            // single newline
    
    // Math
    case dollarSign            // $

    // Special
    case eof                  // End of file
}

// MARK: - Tokenizer

/// Lexical analyzer for markdown text
final class MarkdownTokenizer {

    private let sourceText: MarkdownSourceText
    private let characters: [Character]
    private let budget: ParsingBudget
    private var position: Int = 0
    
    // State tracking for fenced code blocks
    private var inFencedCodeBlock: Bool = false
    private var fenceCharacter: Character? = nil
    private var fenceLength: Int = 0
    private var fenceStartColumn: Int = 0

    // State tracking for math blocks
    private var inMathBlock: Bool = false

    /// A run already scanned for an email address in vain: no later position
    /// in it can start one either. Without it, a long run of many tokens, such
    /// as "a&a&a&", is scanned once per token.
    private var runWithoutEmail: Range<Int> = 0..<0

    /// A stretch found to hold no thematic break: one of its characters and
    /// blanks, too few of them or ending at something else. Trying again from
    /// each of those characters is quadratic.
    private var runWithoutThematicBreak: Range<Int> = 0..<0

    /// The last ">", found once: a tag opens only before it. Scanning for ">"
    /// from each unterminated "<" is quadratic.
    private lazy var lastClosingAngle = characters.lastIndex(of: ">") ?? 0

    /// Initialize tokenizer with markdown source text
    init(_ sourceText: MarkdownSourceText, budget: ParsingBudget) {
        self.sourceText = sourceText
        self.characters = sourceText.characters
        self.budget = budget
    }
    
    /// The next token, or the end-of-file token once the input is consumed.
    func nextStreamToken() -> Token {
        while !isAtEnd {
            if let token = nextToken() {
                return token
            }
        }
        return Token(type: .eof, content: "", location: currentLocation)
    }

    /// Continues tokenizing at `location`, outside any fenced code or math
    /// block: the Block Phase decides where those blocks end.
    func restart(at location: SourceLocation) {
        rewind(to: location)
        inFencedCodeBlock = false
        fenceCharacter = nil
        fenceLength = 0
        fenceStartColumn = 0
        inMathBlock = false
    }

    /// Tokenize the entire input into a sequence of tokens
    func tokenize() -> [Token] {
        var tokens: [Token] = []
        
        while !isAtEnd {
            if let token = nextToken() {
                tokens.append(token)
            }
        }
        
        // Add EOF token
        tokens.append(Token(
            type: .eof,
            content: "",
            location: currentLocation
        ))
        
        return tokens
    }
    
    /// Get the next token from the input
    private func nextToken() -> Token? {
        // Skip to next meaningful character
        let startLocation = currentLocation
        
        guard !isAtEnd else { return nil }
        
        let char = currentChar

        // Handle newlines first
        if MarkdownSourceText.isLineEnding(char) {
            advance()
            return Token(
                type: .newline,
                content: String(char),
                location: startLocation
            )
        }
        
        // Check for fenced code block state first
        if inFencedCodeBlock {
            // Attempt to detect a closing fence (allowing up to 3 leading spaces)
            if let closingFence = checkClosingFenceAllowingIndentation() {
                inFencedCodeBlock = false
                fenceCharacter = nil
                fenceLength = 0
                fenceStartColumn = 0
                return closingFence
            }

            // Otherwise, treat everything as text inside the code block
            return tokenizeTextInCodeBlock()
        }

        // Check for math block state
        if inMathBlock {
            if let closingMath = checkClosingMathBlock() {
                inMathBlock = false
                return closingMath
            }
            return tokenizeTextInCodeBlock()  // Reuse existing method
        }

        if let autolink = tokenizeBareAutolinkIfPresent() {
            return autolink
        }

        // Check for line-start patterns (headers, lists, block quotes, etc.)
        if currentLocation.column == 1 || isAfterWhitespace() {
            if let lineStartToken = checkLineStartPatterns() {
                return lineStartToken
            }
        }
        
        // Handle whitespace
        if char.isWhitespace && !MarkdownSourceText.isLineEnding(char) {
            return tokenizeWhitespace()
        }
        
        // Handle special characters
        switch char {
        case "*":
            return tokenizeAsterisk()
        case "_":
            return tokenizeUnderscore()
        case "#":
            return tokenizeHash()
        case "`":
            return tokenizeBacktick()
        case "~":
            return tokenizeTilde()
        case "[":
            return tokenizeLeftBracket()
        case "]":
            return tokenizeRightBracket()
        case "(":
            advance()
            return Token(type: .leftParen, content: "(", location: startLocation)
        case ")":
            advance()
            return Token(type: .rightParen, content: ")", location: startLocation)
        case "!":
            return tokenizeExclamation()
        case ">":
            return tokenizeBlockQuote()
        case "|":
            advance()
            return Token(type: .pipe, content: "|", location: startLocation)
        case "\\":
            return tokenizeBackslash()
        case "$":
            return tokenizeDollarSign()
        case "&":
            return tokenizeEntity()
        case "<":
            // Bare autolinks are handled above. A non-tag '<' is literal text.
            return isHTMLTag() ? tokenizeHTMLTag() : tokenizeText()
        case "-":
            return tokenizeDashOrList()
        case "+":
            return tokenizePlusOrList()
        default:
            // Check for numbered list
            if char.isNumber {
                if let listToken = tokenizeNumberedList() {
                    return listToken
                }
            }
            
            // Default to text
            return tokenizeText()
        }
    }
    
    // MARK: - Character Navigation
    
    private var currentChar: Character {
        guard position < characters.count else { return "\0" }
        return characters[position]
    }
    
    private var isAtEnd: Bool {
        return budget.isExhausted || position >= characters.count
    }
    
    private func advance() {
        budget.consumeWork()
        guard position < characters.count else { return }
        position += 1
    }
    
    private var currentLocation: SourceLocation {
        sourceText.location(at: position)
    }

    /// Moves back to a location produced by `currentLocation`.
    private func rewind(to location: SourceLocation) {
        position = location.offset - sourceText.location(at: 0).offset
    }
    
    private func isAfterWhitespace() -> Bool {
        guard position > 0 else { return true }
        let prevChar = characters[position - 1]
        return prevChar.isWhitespace
    }
    
    // MARK: - Token Recognition Methods
    
    private func checkLineStartPatterns() -> Token? {
        
        // Check for ATX headers (# ## ###)
        if currentChar == "#" {
            return tokenizeATXHeader()
        }
        
        // Check for block quotes (>)
        if currentChar == ">" {
            return tokenizeBlockQuote()
        }
        
        // Check for list markers (- + * or 1. 2))
        if currentChar == "-" || currentChar == "+" || currentChar == "*" {
            if let listToken = tokenizeListMarker() {
                return listToken
            }
        }
        
        // Check for numbered lists
        if currentChar.isNumber {
            if let listToken = tokenizeNumberedList() {
                return listToken
            }
        }
        
        // Check for thematic breaks (--- *** ___)
        if let thematicBreak = tokenizeThematicBreak() {
            return thematicBreak
        }
        
        // Check for indented code blocks (4+ spaces)
        if currentChar == " " {
            if let codeBlock = tokenizeIndentedCodeBlock() {
                return codeBlock
            }
        }
        
        // Check for fenced code blocks (``` or ~~~)
        if currentChar == "`" || currentChar == "~" {
            if let fenceToken = tokenizeFencedCodeBlock() {
                return fenceToken
            }
        }

        // Check for math blocks ($$)
        if currentChar == "$" {
            if let mathToken = tokenizeMathBlock() {
                return mathToken
            }
        }

        return nil
    }
    
    private func tokenizeWhitespace() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        while !isAtEnd && currentChar.isWhitespace && !MarkdownSourceText.isLineEnding(currentChar) {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .whitespace, content: content, location: startLocation)
    }
    
    private func tokenizeText() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        while !isAtEnd && !isSpecialCharacter(currentChar) && !MarkdownSourceText.isLineEnding(currentChar) {
            content.append(currentChar)
            advance()
        }
        
        // If we didn't consume any characters, consume at least one to avoid infinite loop
        if content.isEmpty && !isAtEnd {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .text, content: content, location: startLocation)
    }
    
    private static let specialCharacters: Set<Character> = Set("*_#`~[]()!>|\\&<-+$")

    private func isSpecialCharacter(_ char: Character) -> Bool {
        return Self.specialCharacters.contains(char) || char.isWhitespace
    }
    
    private func tokenizeAsterisk() -> Token {
        let startLocation = currentLocation
        advance()
        return Token(type: .asterisk, content: "*", location: startLocation)
    }
    
    private func tokenizeUnderscore() -> Token {
        let startLocation = currentLocation
        advance()
        return Token(type: .underscore, content: "_", location: startLocation)
    }
    
    private func tokenizeHash() -> Token {
        let startLocation = currentLocation
        advance()
        return Token(type: .atxHeaderStart, content: "#", location: startLocation)
    }
    
    private func tokenizeATXHeader() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        while !isAtEnd && currentChar == "#" && content.count < 6 {
            content.append(currentChar)
            advance()
        }
        
        // Must be followed by space or end of line
        if !isAtEnd && !currentChar.isWhitespace {
            // Not a header, backtrack and return as text
            rewind(to: startLocation)
            return tokenizeText()
        }
        
        return Token(type: .atxHeaderStart, content: content, location: startLocation)
    }
    
    private func tokenizeBacktick() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        while !isAtEnd && currentChar == "`" {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .backtick, content: content, location: startLocation)
    }
    
    private func tokenizeTilde() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        while !isAtEnd && currentChar == "~" {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .tilde, content: content, location: startLocation)
    }
    
    private func tokenizeLeftBracket() -> Token {
        let startLocation = currentLocation
        
        // Check if this could be a task list marker
        if let taskListToken = tokenizeTaskListMarker() {
            return taskListToken
        }
        
        // Default to regular left bracket
        advance()
        return Token(type: .leftBracket, content: "[", location: startLocation)
    }
    
    /// Tokenize task list markers like [x], [ ], [X], etc.
    private func tokenizeTaskListMarker() -> Token? {
        let startLocation = currentLocation
        
        // Must start with [
        guard currentChar == "[" else { return nil }
        
        // Look ahead to see if this forms a valid task list marker
        guard position + 2 < characters.count else { return nil }
        
        let nextChar = characters[position + 1]
        let closingChar = characters[position + 2]
        
        // Must end with ]
        guard closingChar == "]" else { return nil }
        
        // Check if the middle character is valid for task list
        let validTaskChars: Set<Character> = ["x", "X", " ", "o", "O", "v", "V"]
        guard validTaskChars.contains(nextChar) else { return nil }
        
        // Additional validation: must be in a list context
        // Check if we're after a list marker and whitespace
        if !isInTaskListContext() {
            return nil
        }
        
        // Check if there's a space after the ] (required by GFM spec)
        if position + 3 < characters.count {
            let charAfterBracket = characters[position + 3]
            if !charAfterBracket.isWhitespace {
                return nil
            }
        }
        
        // Valid task list marker - consume all three characters
        let content = String(characters[position...position + 2])
        advance() // [
        advance() // x or space or other valid char
        advance() // ]
        
        return Token(type: .taskListMarker, content: content, location: startLocation)
    }
    
    /// Check if we're in a context where task list markers are valid
    private func isInTaskListContext() -> Bool {
        // Look backwards to see if we're after a list marker and whitespace
        var pos = position - 1
        
        // Must have at least one space before the [
        guard pos >= 0 && characters[pos] == " " else { return false }
        
        // Skip whitespace backwards (but we need at least one space)
        while pos >= 0 && characters[pos].isWhitespace && !MarkdownSourceText.isLineEnding(characters[pos]) {
            pos -= 1
        }
        
        // Should find a list marker
        guard pos >= 0 else { return false }
        
        let char = characters[pos]
        
        // Check for bullet list markers
        if char == "-" || char == "+" || char == "*" {
            // Must be at start of line or after whitespace
            if pos == 0 || characters[pos - 1].isWhitespace {
                return true
            }
        }
        
        // Check for numbered list markers (look for . or ))
        if char == "." || char == ")" {
            // Look backwards for digits
            var digitPos = pos - 1
            var hasDigits = false
            
            while digitPos >= 0 && characters[digitPos].isNumber {
                hasDigits = true
                digitPos -= 1
            }
            
            // Must have digits and be at start of line or after whitespace
            if hasDigits && (digitPos < 0 || characters[digitPos].isWhitespace) {
                return true
            }
        }
        
        return false
    }
    
    private func tokenizeRightBracket() -> Token {
        let startLocation = currentLocation
        advance()
        return Token(type: .rightBracket, content: "]", location: startLocation)
    }
    
    private func tokenizeExclamation() -> Token {
        let startLocation = currentLocation
        advance()
        return Token(type: .exclamation, content: "!", location: startLocation)
    }
    
    private func tokenizeBlockQuote() -> Token {
        let startLocation = currentLocation
        advance()
        return Token(type: .blockQuoteMarker, content: ">", location: startLocation)
    }
    
    private func tokenizeBackslash() -> Token {
        let startLocation = currentLocation
        var content = ""
        content.append(currentChar)
        advance()
        
        // Include the escaped character if present
        if !isAtEnd {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .backslash, content: content, location: startLocation)
    }
    
    /// An `.entity` token keeps the source of one valid reference; any other
    /// "&" is literal text of its own.
    private func tokenizeEntity() -> Token {
        let startLocation = currentLocation
        let reference = CharacterReference.match(in: characters, at: position)
        var content = ""

        for _ in 0..<(reference?.length ?? 1) {
            content.append(currentChar)
            advance()
        }

        return Token(type: reference == nil ? .text : .entity, content: content, location: startLocation)
    }
    
    private func isHTMLTag() -> Bool {
        guard currentChar == "<" else { return false }
        
        var pos = position + 1
        guard pos < characters.count else { return false }
        
        // Check for closing tag
        if characters[pos] == "/" {
            pos += 1
        }
        
        // Must start with letter
        guard pos < characters.count && characters[pos].isLetter else { return false }
        
        // A closing > must follow
        return pos < lastClosingAngle
    }
    
    private func tokenizeHTMLTag() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        while !isAtEnd && currentChar != ">" {
            content.append(currentChar)
            advance()
        }
        
        if currentChar == ">" {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .htmlTag, content: content, location: startLocation)
    }
    
    private func tokenizeAutolink() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        // Read until whitespace or special character
        while !isAtEnd && !currentChar.isWhitespace && !"[]()<>".contains(currentChar) {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .autolink, content: content, location: startLocation)
    }

    private func tokenizeBareAutolinkIfPresent() -> Token? {
        if (currentChar == "h" && (hasPrefix("http://") || hasPrefix("https://"))) ||
            (currentChar == "w" && hasPrefix("www.")) {
            return tokenizeAutolink()
        }

        guard currentChar.isLetter || currentChar.isNumber,
              !runWithoutEmail.contains(position) else { return nil }
        var scan = position
        var atPosition: Int?
        var dotAfterAt = false
        var finalCharacter: Character?

        while scan < characters.count {
            let character = characters[scan]
            guard !character.isWhitespace, !"[]()<>".contains(character) else { break }
            if character == "@", atPosition == nil {
                atPosition = scan
            } else if character == ".", atPosition != nil {
                dotAfterAt = true
            }
            finalCharacter = character
            scan += 1
        }
        guard let atPosition,
              atPosition > position,
              dotAfterAt,
              finalCharacter != "." else {
            runWithoutEmail = position..<scan
            return nil
        }
        return tokenizeAutolink()
    }

    private func hasPrefix(_ prefix: String) -> Bool {
        let prefixCharacters = Array(prefix)
        guard position + prefixCharacters.count <= characters.count else { return false }
        for (index, character) in prefixCharacters.enumerated()
        where characters[position + index] != character {
            return false
        }
        return true
    }
    
    private func tokenizeDashOrList() -> Token {
        
        // Check if this is a list marker
        if let listToken = tokenizeListMarker() {
            return listToken
        }
        
        // Check if this is a thematic break
        if let thematicBreak = tokenizeThematicBreak() {
            return thematicBreak
        }
        
        // Default to text
        return tokenizeText()
    }
    
    private func tokenizePlusOrList() -> Token {
        
        // Check if this is a list marker
        if let listToken = tokenizeListMarker() {
            return listToken
        }
        
        // Default to text
        return tokenizeText()
    }
    
    private func tokenizeListMarker() -> Token? {
        let startLocation = currentLocation
        let char = currentChar
        
        guard char == "-" || char == "+" || char == "*" else { return nil }
        
        advance()
        
        // Must be followed by whitespace
        if !isAtEnd && !currentChar.isWhitespace {
            // Not a list marker, backtrack
            rewind(to: startLocation)
            return nil
        }
        
        return Token(type: .listMarker, content: String(char), location: startLocation)
    }
    
    private func tokenizeNumberedList() -> Token? {
        let startLocation = currentLocation
        var content = ""
        
        // Only consider numbered lists if we're at the actual start of a line
        // or after specific indentation (not just any whitespace)
        if !isAtActualLineStart() {
            return nil
        }
        
        // Read digits
        while !isAtEnd && currentChar.isNumber && content.count < 9 {
            content.append(currentChar)
            advance()
        }
        
        // Must be followed by . or )
        guard !isAtEnd && (currentChar == "." || currentChar == ")") else {
            // Not a numbered list, backtrack
            rewind(to: startLocation)
            return nil
        }
        
        content.append(currentChar)
        advance()
        
        // Must be followed by whitespace
        if !isAtEnd && !currentChar.isWhitespace {
            // Not a list marker, backtrack
            rewind(to: startLocation)
            return nil
        }
        
        return Token(type: .listMarker, content: content, location: startLocation)
    }
    
    /// Check if we're at the actual start of a line (column 1) or after valid list indentation
    private func isAtActualLineStart() -> Bool {
        // If we're at column 1, this is definitely line start
        if currentLocation.column == 1 {
            return true
        }
        
        // For list markers, we need to be more careful about indentation
        // Check if all characters before this on the current line are whitespace
        // and we have a valid indentation amount (0-3 spaces for list markers)
        var spaceCount = 0
        var pos = position - 1
        
        while pos >= 0 && !MarkdownSourceText.isLineEnding(characters[pos]) {
            if characters[pos] == " " {
                spaceCount += 1
            } else if characters[pos] == "\t" {
                spaceCount += 4 // Treat tab as 4 spaces
            } else {
                // Non-whitespace character found before current position on this line
                return false
            }
            pos -= 1
        }
        
        // List markers can be indented by 0-3 spaces
        return spaceCount <= 3
    }
    
    private func tokenizeThematicBreak() -> Token? {
        let startLocation = currentLocation
        let char = currentChar
        
        guard char == "-" || char == "*" || char == "_",
              !runWithoutThematicBreak.contains(position) else { return nil }

        var count = 0
        var pos = position
        
        // Count consecutive characters, allowing spaces
        while pos < characters.count {
            let c = characters[pos]
            if c == char {
                count += 1
            } else if c == " " || c == "\t" {
                // Spaces are allowed
            } else if MarkdownSourceText.isLineEnding(c) {
                break
            } else {
                // Other characters break the pattern
                runWithoutThematicBreak = position..<pos
                return nil
            }
            pos += 1
        }

        // Must have at least 3 characters
        guard count >= 3 else {
            runWithoutThematicBreak = position..<pos
            return nil
        }
        
        // Consume the entire line
        var content = ""
        while !isAtEnd && !MarkdownSourceText.isLineEnding(currentChar) {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .thematicBreak, content: content, location: startLocation)
    }
    
    private func tokenizeIndentedCodeBlock() -> Token? {
        let startLocation = currentLocation
        var spaceCount = 0
        
        // Count leading spaces
        while !isAtEnd && currentChar == " " {
            spaceCount += 1
            advance()
        }
        
        // Must have at least 4 spaces
        guard spaceCount >= 4 else {
            // Backtrack
            rewind(to: startLocation)
            return nil
        }

        // A whitespace-only line is blank Markdown, not an indented code block.
        if isAtEnd || MarkdownSourceText.isLineEnding(currentChar) {
            return Token(
                type: .whitespace,
                content: String(repeating: " ", count: spaceCount),
                location: startLocation
            )
        }

        return Token(type: .indentedCodeBlock, content: String(repeating: " ", count: spaceCount), location: startLocation)
    }
    
    private func tokenizeFencedCodeBlock() -> Token? {
        let startLocation = currentLocation
        let fenceChar = currentChar
        var content = ""
        
        // Count fence characters
        while !isAtEnd && currentChar == fenceChar {
            content.append(currentChar)
            advance()
        }
        
        // Must have at least 3 characters
        guard content.count >= 3 else {
            // Backtrack
            rewind(to: startLocation)
            return nil
        }
        
        // Set fenced code block state
        inFencedCodeBlock = true
        fenceCharacter = fenceChar
        fenceLength = content.count
        fenceStartColumn = startLocation.column
        
        let tokenType: TokenType = fenceChar == "`" ? .backtick : .tildeCodeFence
        return Token(type: tokenType, content: content, location: startLocation)
    }
    
    private func checkClosingFence() -> Token? {
        let startLocation = currentLocation
        let char = currentChar
        
        guard char == fenceCharacter else { return nil }
        
        var content = ""
        var count = 0
        
        // Count fence characters
        while !isAtEnd && currentChar == char {
            content.append(currentChar)
            count += 1
            advance()
        }
        
        // Must have at least the same length as opening fence
        guard count >= fenceLength else {
            // Backtrack - this is not a closing fence
            rewind(to: startLocation)
            return nil
        }
        
        // Check that this is followed by end of line or whitespace only
        // This ensures we don't close on fence characters that are part of content
        var tempPos = position
        
        while tempPos < characters.count && !MarkdownSourceText.isLineEnding(characters[tempPos]) {
            if !characters[tempPos].isWhitespace {
                // There's non-whitespace content after the fence, so this is not a closing fence
                rewind(to: startLocation)
                return nil
            }
            tempPos += 1
        }
        
        let tokenType: TokenType = char == "`" ? .backtick : .tildeCodeFence
        return Token(type: tokenType, content: content, location: startLocation)
    }
    
    private func tokenizeTextInCodeBlock() -> Token {
        let startLocation = currentLocation
        var content = ""
        
        // The main `nextToken` loop has already checked for a valid closing fence.
        // Therefore, any character that is not a newline should be consumed as
        // part of the code block's content. This includes ` and ~ characters
        // that do not form a valid closing fence.
        while !isAtEnd && !MarkdownSourceText.isLineEnding(currentChar) {
            content.append(currentChar)
            advance()
        }
        
        return Token(type: .text, content: content, location: startLocation)
    }
    
    private func tokenizeDollarSign() -> Token {
        let startLocation = currentLocation
        advance()
        return Token(type: .dollarSign, content: "$", location: startLocation)
    }

    private func tokenizeMathBlock() -> Token? {
        let startLocation = currentLocation

        // Count $ characters
        var count = 0
        var pos = position
        while pos < characters.count && characters[pos] == "$" {
            count += 1
            pos += 1
        }

        // Must be exactly 2 for a math block
        guard count == 2 else { return nil }

        // Consume both $ characters
        advance()
        advance()

        inMathBlock = true
        return Token(type: .dollarSign, content: "$$", location: startLocation)
    }

    private func checkClosingMathBlock() -> Token? {
        let startLocation = currentLocation

        guard currentChar == "$" else { return nil }

        // Check for $$
        var count = 0
        var pos = position
        while pos < characters.count && characters[pos] == "$" {
            count += 1
            pos += 1
        }

        guard count >= 2 else {
            return nil
        }

        // Check that $$ is followed by only whitespace or end of line
        var tempPos = position + 2
        while tempPos < characters.count && !MarkdownSourceText.isLineEnding(characters[tempPos]) {
            if !characters[tempPos].isWhitespace {
                return nil
            }
            tempPos += 1
        }

        // Consume both $ characters
        advance()
        advance()

        return Token(type: .dollarSign, content: "$$", location: startLocation)
    }

    /// Attempt to detect a closing code fence that may be indented by up to three leading spaces.
    /// This ensures that we can preserve whitespace inside code blocks while still correctly
    /// terminating the fenced block when the specification allows indentation.
    private func checkClosingFenceAllowingIndentation() -> Token? {
        // Ensure we have a fence character recorded; otherwise there is nothing to close.
        guard let fenceChar = fenceCharacter else { return nil }

        // Capture the current parser state *before* we attempt any operation that may mutate it.
        let originalPosition = position

        // Fast-path: if the current character matches the opening fence character and we're at
        // the beginning of the line, defer to the standard closing-fence logic.
        if currentChar == fenceChar && isAtLineStart() {
            if let fence = checkClosingFence() {
                return fence
            }
            // `checkClosingFence()` rewinds on failure, so our saved state is still valid.
        }

        // Only attempt an indented-fence check if we're at (or only preceded by whitespace on) the
        // start of a line.
        guard isAtLineStart() else { return nil }

        // Skip up to three leading spaces or tabs.
        var spacesSkipped = 0
        while spacesSkipped < 3 && !isAtEnd {
            if currentChar == " " || currentChar == "\t" {
                advance()
                spacesSkipped += 1
            } else {
                break
            }
        }

        // After skipping indentation, the next character must match the *opening* fence character.
        if currentChar == fenceChar {
            if let fence = checkClosingFence() {
                return fence
            }
        }

        // Not a valid closing fence – restore parser state and signal failure.
        position = originalPosition
        return nil
    }

    private func isAtLineStart() -> Bool {
        // Check if we're at the actual start of a line (column 1)
        // or if we're after whitespace at the start of a line
        if currentLocation.column == 1 {
            return true
        }
        
        // Check if all characters before this on the current line are whitespace
        var pos = position - 1
        while pos >= 0 && !MarkdownSourceText.isLineEnding(characters[pos]) {
            if !characters[pos].isWhitespace {
                return false
            }
            pos -= 1
        }
        return true
    }
}

// MARK: - Token Stream

/// A stream of tokens that can be consumed by the parser. A stream built on a
/// tokenizer reads tokens on demand, so the Block Phase can restart
/// tokenizing where a block it delimits by lines ends.
final class TokenStream {
    private var tokens: [Token]
    private let tokenizer: MarkdownTokenizer?
    private let budget: ParsingBudget
    private var position: Int = 0
    
    init(_ tokens: [Token], budget: ParsingBudget) {
        self.tokens = tokens
        self.tokenizer = nil
        self.budget = budget
    }

    init(tokenizer: MarkdownTokenizer, budget: ParsingBudget) {
        self.tokens = []
        self.tokenizer = tokenizer
        self.budget = budget
    }

    /// The token at `index`, reading tokens up to it; `nil` past the end.
    private func token(at index: Int) -> Token? {
        while index >= tokens.count, let tokenizer, tokens.last?.type != .eof {
            tokens.append(tokenizer.nextStreamToken())
        }
        return index < tokens.count ? tokens[index] : nil
    }

    /// Drops the tokens from the current one on and tokenizes again from its
    /// location, outside any fenced code or math block.
    func restartTokenizing() {
        guard let tokenizer, let token = token(at: position), token.type != .eof else { return }
        tokens.removeSubrange(position...)
        tokenizer.restart(at: token.location)
    }
    
    /// Current token
    var current: Token {
        budget.consumeWork()
        guard let token = token(at: position) else {
            return Token(type: .eof, content: "", location: SourceLocation(line: 0, column: 0, offset: 0))
        }
        return token
    }
    
    /// Peek at the next token
    func peek(_ offset: Int = 1) -> Token {
        budget.consumeWork()
        let pos = position + offset
        guard pos >= 0, let token = token(at: pos) else {
            return Token(type: .eof, content: "", location: SourceLocation(line: 0, column: 0, offset: 0))
        }
        return token
    }
    
    /// Advance to the next token
    func advance() {
        budget.consumeWork()
        if token(at: position) != nil {
            position += 1
        }
    }
    
    /// Check if we're at the end
    var isAtEnd: Bool {
        return budget.isExhausted || token(at: position) == nil || current.type == .eof
    }
    
    /// Consume and return the current token
    func consume() -> Token {
        let token = current
        advance()
        return token
    }

    /// The content of the tokens at `positions`, joined. Charges one unit per
    /// token: with the one spent moving past it, what consuming it costs.
    func content(in positions: Range<Int>) -> String {
        budget.consumeWork(positions.count)
        return positions.reduce(into: "") { $0 += tokens[$1].content }
    }
    
    /// Check if current token matches the given type
    func check(_ type: TokenType) -> Bool {
        return current.type == type
    }
    
    /// Consume token if it matches the given type
    func match(_ types: TokenType...) -> Bool {
        for type in types {
            if check(type) {
                advance()
                return true
            }
        }
        return false
    }
    
    /// Current position in the token stream (for backtracking)
    var currentPosition: Int {
        return position
    }
    
    /// Set position in the token stream (for backtracking)
    func setPosition(_ pos: Int) {
        budget.consumeWork()
        position = max(0, min(pos, tokens.count))
    }

    /// Moves to a position already read past. Unlike `setPosition` it charges
    /// no work: it reads nothing.
    func seek(to position: Int) {
        self.position = position
    }

    /// Location of the current token, or of the last token once past the
    /// end. Range bookkeeping, like `range(startingAt:)`, so it charges no work.
    var currentLocation: SourceLocation {
        guard let token = token(at: position) ?? tokens.last else {
            return SourceLocation(line: 1, column: 1, offset: 0)
        }
        return token.location
    }

    func range(startingAt start: SourceLocation) -> SourceLocation {
        guard position > 0, position - 1 < tokens.count else { return start }
        return start.spanning(to: tokens[position - 1].location)
    }
}
